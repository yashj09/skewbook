// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "forge-std/interfaces/IERC20.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

import {ICharter, SwapLeg} from "../../../src/interfaces/ICharter.sol";

/// @notice DEMO ONLY. `script/demo/DemoDesk.sol` for a sandbox a factory builds: the curator of one sandbox
/// vault and the trader that pushes its spot. Only `operator` (the visitor who created the sandbox) can call it.
/// @dev The one difference from DemoDesk: `wirer` (the factory) may also make the single `setCharter` call,
/// because the factory deploys Charter and the visitor should not need a second transaction to wire it.
contract SandboxDesk is IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    error NotOperator();
    error CharterAlreadySet();

    IPoolManager public immutable manager;
    address public immutable operator;
    /// @dev May call `setCharter`, and nothing else.
    address public immutable wirer;
    /// @dev Set once after Charter is deployed: Charter's constructor names this desk as curator, so the desk
    /// has to exist first.
    ICharter public charter;

    modifier onlyOperator() {
        if (msg.sender != operator) revert NotOperator();
        _;
    }

    constructor(IPoolManager manager_, address operator_, address wirer_) {
        manager = manager_;
        operator = operator_;
        wirer = wirer_;
    }

    function setCharter(ICharter charter_) external {
        if (msg.sender != operator && msg.sender != wirer) revert NotOperator();
        if (address(charter) != address(0)) revert CharterAlreadySet();
        charter = charter_;
    }

    /// @notice Curator call, forwarded as is.
    function rebalance(int24 tickLower, int24 tickUpper, SwapLeg calldata swap) external onlyOperator {
        charter.rebalance(tickLower, tickUpper, swap);
    }

    /// @notice Swap `key`'s spot to exactly `tick`, paying with the desk's own tokens.
    function moveTo(PoolKey calldata key, int24 tick) public onlyOperator returns (int256 amount0, int256 amount1) {
        (amount0, amount1) = abi.decode(manager.unlock(abi.encode(key, tick)), (int256, int256));
    }

    /// @notice Push `key`'s spot to `tick`, then rebalance, in one transaction: the same-block sandwich.
    function moveThenRebalance(
        PoolKey calldata key,
        int24 tick,
        int24 tickLower,
        int24 tickUpper,
        SwapLeg calldata swap
    ) external onlyOperator {
        moveTo(key, tick);
        charter.rebalance(tickLower, tickUpper, swap);
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(manager), "SandboxDesk: not the PoolManager");
        (PoolKey memory key, int24 tick) = abi.decode(data, (PoolKey, int24));
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        uint160 limit = TickMath.getSqrtPriceAtTick(tick);
        if (limit == sqrtPriceX96) return abi.encode(int256(0), int256(0));
        BalanceDelta delta = manager.swap(
            key, SwapParams({zeroForOne: limit < sqrtPriceX96, amountSpecified: -1e30, sqrtPriceLimitX96: limit}), ""
        );
        _settle(key.currency0, delta.amount0());
        _settle(key.currency1, delta.amount1());
        return abi.encode(int256(delta.amount0()), int256(delta.amount1()));
    }

    function _settle(Currency currency, int128 amount) private {
        if (amount < 0) {
            manager.sync(currency);
            IERC20(Currency.unwrap(currency)).transfer(address(manager), uint128(-amount));
            manager.settle();
        } else if (amount > 0) {
            manager.take(currency, address(this), uint128(amount));
        }
    }
}
