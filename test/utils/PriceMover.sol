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

/// @notice An unprivileged trader that moves a pool's spot to an exact tick and pays for it with its own
/// tokens. Where nothing is in range the move is free.
contract PriceMover is IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    IPoolManager public immutable manager;

    constructor(IPoolManager manager_) {
        manager = manager_;
    }

    /// @return amount0 the swap's delta for this contract: negative is paid
    /// @return amount1 likewise
    function moveTo(PoolKey memory key, int24 tick) public returns (int256 amount0, int256 amount1) {
        (amount0, amount1) = abi.decode(manager.unlock(abi.encode(key, tick)), (int256, int256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(manager), "PriceMover: not the PoolManager");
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
