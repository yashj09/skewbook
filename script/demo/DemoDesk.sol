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

import {ICharter, SwapLeg} from "../../src/interfaces/ICharter.sol";

/// @notice DEMO ONLY. The curator of the Unichain Sepolia demo vault, and the trader that pushes its spot.
/// Only `operator` (the deployer EOA) can call it.
/// @dev It exists because a live chain gives an EOA no way to put a swap and a rebalance in the same block on
/// purpose: `moveThenRebalance` does both in one transaction, which is the sandwich `intraBlockDelta` refuses.
/// Being the curator is what lets it call `rebalance`; holding demo tokens is what lets it push spot. Any
/// address with tokens could make the pushes. `moveTo` is `test/utils/PriceMover.sol` behind an operator check.
contract DemoDesk is IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    error NotOperator();
    error CharterAlreadySet();

    IPoolManager public immutable manager;
    address public immutable operator;
    /// @dev Set once after Charter is deployed: Charter's constructor names this desk as curator, so the desk
    /// has to exist first.
    ICharter public charter;

    modifier onlyOperator() {
        if (msg.sender != operator) revert NotOperator();
        _;
    }

    constructor(IPoolManager manager_, address operator_) {
        manager = manager_;
        operator = operator_;
    }

    function setCharter(ICharter charter_) external onlyOperator {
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
        require(msg.sender == address(manager), "DemoDesk: not the PoolManager");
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
