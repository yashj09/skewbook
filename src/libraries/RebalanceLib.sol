// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Position} from "@uniswap/v4-core/src/libraries/Position.sol";
import {SafeCast} from "@uniswap/v4-core/src/libraries/SafeCast.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";

import {Mandate, MandateLib, RebalanceSnapshot} from "./MandateLib.sol";
import {OraclePrice} from "./OraclePrice.sol";
import {EpochState} from "./ParLite.sol";
import {TickTrail, Trail} from "./TickTrail.sol";

/// @notice The vault's one position. Its liquidity is read from the PoolManager, never stored.
struct Range {
    int24 tickLower;
    int24 tickUpper;
}

/// @notice A rebalance as the curator asked for it, with the oracle price Charter read once for it.
struct Rebalance {
    int24 tickLower;
    int24 tickUpper;
    bool zeroForOne;
    /// 0 for a swapless re-range.
    uint128 amountIn;
    OraclePrice price;
}

/// @notice The rebalance: its pre-trade snapshot and its unlock body, and the one call site of
/// `modifyLiquidity`.
/// @dev Linked, not inlined, to keep Charter under EIP-170. Charter reaches every function by DELEGATECALL,
/// so this code runs as Charter: Charter's storage, its claims, its PoolManager deltas and its position key.
/// It is not a second contract with authority of its own; nothing here is callable to effect except through
/// Charter's role checks and lock.
library RebalanceLib {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;

    /// @notice Gather what `MandateLib.checkRebalance` judges, all read once before the pool is touched, and
    /// run it.
    function check(
        IPoolManager manager,
        PoolId poolId,
        Mandate storage m,
        EpochState storage epoch,
        Trail storage trail,
        uint48 lastRebalanceAt,
        int24 tickSpacing,
        Rebalance memory r
    ) public view {
        (, int24 spot,,) = manager.getSlot0(poolId);
        Trail memory t = trail;
        RebalanceSnapshot memory s;
        s.timestamp = uint48(block.timestamp);
        s.epochEndsAt = epoch.endsAt;
        s.lastRebalanceAt = lastRebalanceAt;
        s.rebalancesThisEpoch = epoch.rebalances;
        s.spotTick = spot;
        s.oracleTick = r.price.tick();
        s.truncatedTick = t.truncatedTick;
        s.blockOpenTick = TickTrail.blockOpenTick(t, spot, uint48(block.number));
        s.tickLower = r.tickLower;
        s.tickUpper = r.tickUpper;
        s.tickSpacing = tickSpacing;
        s.swapAmountIn = r.amountIn;
        MandateLib.checkRebalance(m, s);
    }

    /// @notice One unlock's worth: remove everything, trade, add as much as the claims and the freed credits
    /// allow on the new range at spot, and net the rest into claims.
    /// @dev Spot is where `check` read it: removing liquidity does not move price, and Charter's `beforeSwap`
    /// refuses a swap while Charter's lock is held.
    function run(
        IPoolManager manager,
        PoolKey memory key,
        Range storage range,
        EpochState storage epoch,
        Mandate storage m,
        Rebalance memory r
    ) public returns (uint128 liquidity) {
        uint128 old = positionLiquidity(manager, key.toId(), range);
        if (old > 0) _modify(manager, key, range, epoch, -int256(uint256(old)));
        if (r.amountIn > 0) _swapLeg(manager, key, m, r);
        range.tickLower = r.tickLower;
        range.tickUpper = r.tickUpper;
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        liquidity = LiquidityAmounts.getLiquidityForAmounts(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(r.tickLower),
            TickMath.getSqrtPriceAtTick(r.tickUpper),
            _available(manager, key.currency0),
            _available(manager, key.currency1)
        );
        if (liquidity > 0) _modify(manager, key, range, epoch, int256(uint256(liquidity)));
        settleClaims(manager, key.currency0);
        settleClaims(manager, key.currency1);
    }

    /// @notice The only call site of `modifyLiquidity`. Books the fees the call collected into
    /// `epoch.fees0/1` and returns the rest, so no caller can forget the fee accounting.
    function modify(
        IPoolManager manager,
        PoolKey memory key,
        Range storage range,
        EpochState storage epoch,
        int256 liquidityDelta
    ) public returns (BalanceDelta principal) {
        return _modify(manager, key, range, epoch, liquidityDelta);
    }

    /// @notice Nets Charter's open delta in `currency` against its idle claims: a credit is minted, a debt
    /// burned. Every op ends here, so only the user's own `settle` and `take` ever move an ERC-20.
    function settleClaims(IPoolManager manager, Currency currency) public {
        int256 delta = manager.currencyDelta(address(this), currency);
        if (delta > 0) manager.mint(address(this), currency.toId(), uint256(delta));
        else if (delta < 0) manager.burn(address(this), currency.toId(), uint256(-delta));
    }

    function positionLiquidity(IPoolManager manager, PoolId poolId, Range storage range)
        internal
        view
        returns (uint128)
    {
        return manager.getPositionLiquidity(
            poolId, Position.calculatePositionKey(address(this), range.tickLower, range.tickUpper, bytes32(0))
        );
    }

    function _modify(
        IPoolManager manager,
        PoolKey memory key,
        Range storage range,
        EpochState storage epoch,
        int256 liquidityDelta
    ) private returns (BalanceDelta) {
        (BalanceDelta callerDelta, BalanceDelta feesAccrued) = manager.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: range.tickLower, tickUpper: range.tickUpper, liquidityDelta: liquidityDelta, salt: bytes32(0)
            }),
            ""
        );
        epoch.fees0 += uint128(feesAccrued.amount0());
        epoch.fees1 += uint128(feesAccrued.amount1());
        return callerDelta - feesAccrued;
    }

    /// @dev Exact input on the mandate's venue, never Charter's own pool (Charter refuses a venue naming its
    /// hook). No price limit: the bound is value out against value in at the oracle. The amounts are the
    /// swap's caller delta, after any venue hook's own delta, and a sign the leg cannot have reverts.
    function _swapLeg(IPoolManager manager, PoolKey memory key, Mandate storage m, Rebalance memory r) private {
        Mandate memory mandate = m;
        BalanceDelta delta = manager.swap(
            PoolKey({
                currency0: key.currency0,
                currency1: key.currency1,
                fee: mandate.venue.fee,
                tickSpacing: mandate.venue.tickSpacing,
                hooks: mandate.venue.hooks
            }),
            SwapParams({
                zeroForOne: r.zeroForOne,
                amountSpecified: -int256(uint256(r.amountIn)),
                sqrtPriceLimitX96: r.zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        (int128 paid, int128 received) =
            r.zeroForOne ? (-delta.amount0(), delta.amount1()) : (-delta.amount1(), delta.amount0());
        MandateLib.checkSwapLeg(mandate, r.price, r.zeroForOne, SafeCast.toUint128(paid), SafeCast.toUint128(received));
    }

    /// @dev Idle claims plus this unlock's open delta. Checked subtraction: a trade larger than the vault
    /// holds reverts here rather than at the final burn.
    function _available(IPoolManager manager, Currency currency) private view returns (uint256) {
        int256 delta = manager.currencyDelta(address(this), currency);
        uint256 claims = manager.balanceOf(address(this), currency.toId());
        return delta < 0 ? claims - uint256(-delta) : claims + uint256(delta);
    }
}
