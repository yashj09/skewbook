// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

import {ICharter} from "../../../src/interfaces/ICharter.sol";

/// @notice DEMO ONLY. Permissionless helpers for any Charter vault whose two tokens are solmate `MockERC20`s
/// that anyone can mint. The probe mints what it spends, so a caller needs no tokens and no approvals.
/// @dev The swap is `test/utils/PriceMover.sol`'s, paid by minting to the PoolManager instead of from a
/// balance. Nothing here is privileged: any address holding the tokens could send the same swaps and deposit.
contract OpenProbe is IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    uint256 public constant FAUCET_CAP = 10_000e18;

    IPoolManager public immutable manager;

    constructor(IPoolManager manager_) {
        manager = manager_;
    }

    /// @notice Mint `amount` of both demo tokens to `to`. More than `FAUCET_CAP` mints `FAUCET_CAP`.
    function faucet(MockERC20 t0, MockERC20 t1, address to, uint256 amount) external {
        if (amount > FAUCET_CAP) amount = FAUCET_CAP;
        t0.mint(to, amount);
        t1.mint(to, amount);
    }

    /// @notice The price-push attack in one transaction: move `c`'s spot to `tick`, deposit up to `a0` and `a1`
    /// for the caller, move spot back to where it started.
    /// @dev With `tick` past the mandate's feed gate the deposit reverts `MandateLib.OracleDeviation` and takes
    /// the push with it, so a refused attack leaves the pool as it was for everyone else.
    function pushThenDeposit(ICharter c, int24 tick, uint256 a0, uint256 a1)
        external
        returns (uint256 shares, uint256 amount0, uint256 amount1)
    {
        PoolKey memory key = c.poolKey();
        MockERC20 t0 = MockERC20(Currency.unwrap(key.currency0));
        MockERC20 t1 = MockERC20(Currency.unwrap(key.currency1));
        (uint160 start, int24 startTick,,) = manager.getSlot0(key.toId());

        _moveTo(key, TickMath.getSqrtPriceAtTick(tick));
        t0.mint(address(this), a0);
        t1.mint(address(this), a1);
        t0.approve(address(c), a0);
        t1.approve(address(c), a1);
        (shares, amount0, amount1) = c.deposit(a0, a1, 0, msg.sender);
        _restore(key, start, startTick);
    }

    /// @notice Swap `c`'s spot to `tick` and back `rounds` times, paying the pool's swap fee each way. Spot
    /// ends where it started.
    /// @dev The vault books the fees its position earned at its next deposit, withdrawal, rebalance or
    /// settlement.
    function churn(ICharter c, int24 tick, uint8 rounds) external {
        PoolKey memory key = c.poolKey();
        (uint160 start, int24 startTick,,) = manager.getSlot0(key.toId());
        uint160 away = TickMath.getSqrtPriceAtTick(tick);
        for (uint256 i; i < rounds; i++) {
            _moveTo(key, away);
            _moveTo(key, start);
        }
        _restore(key, start, startTick);
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(manager), "OpenProbe: not the PoolManager");
        (PoolKey memory key, uint160 limit) = abi.decode(data, (PoolKey, uint160));
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        if (limit == sqrtPriceX96) return "";
        BalanceDelta delta = manager.swap(
            key, SwapParams({zeroForOne: limit < sqrtPriceX96, amountSpecified: -1e30, sqrtPriceLimitX96: limit}), ""
        );
        _settle(key.currency0, delta.amount0());
        _settle(key.currency1, delta.amount1());
        return "";
    }

    function _moveTo(PoolKey memory key, uint160 sqrtPriceX96) private {
        manager.unlock(abi.encode(key, sqrtPriceX96));
    }

    /// @dev Back to the exact price and tick. Stopped exactly on a tick it steps to, the pool reports that tick
    /// after a swap upwards and the one below after a swap downwards, so the last leg has to arrive from the
    /// side the starting state was left on.
    function _restore(PoolKey memory key, uint160 start, int24 startTick) private {
        (uint160 sqrtPriceX96, int24 tick,,) = manager.getSlot0(key.toId());
        if (sqrtPriceX96 == start && tick == startTick) return;
        _moveTo(key, startTick == TickMath.getTickAtSqrtPrice(start) ? start - 1 : start + 1);
        _moveTo(key, start);
    }

    /// @dev What the swap costs is minted straight to the PoolManager; what it pays out stays here.
    function _settle(Currency currency, int128 amount) private {
        if (amount < 0) {
            manager.sync(currency);
            MockERC20(Currency.unwrap(currency)).mint(address(manager), uint128(-amount));
            manager.settle();
        } else if (amount > 0) {
            manager.take(currency, address(this), uint128(amount));
        }
    }
}
