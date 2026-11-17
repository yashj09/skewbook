// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";

import {NotImplemented} from "../NotImplemented.sol";
import {OraclePrice} from "./OraclePrice.sol";
import {PayTerms} from "./ParLite.sol";

/// @notice The one external pool the rebalance swap leg may trade on. Same pair as the Charter pool.
/// @dev Part of the mandate so LPs opt into the venue and the curator cannot route through a pool of
/// their choosing. `tickSpacing == 0` means the mandate is swapless.
struct SwapVenue {
    uint24 fee;
    int24 tickSpacing;
    IHooks hooks;
}

/// @notice The terms LPs opted into. Replaced only whole: by the owner after the timelock, or by the
/// guardian when `MandateLib.tightens(current, next)`. Whether the curator is paused is not a term: see
/// `Charter.curatorPaused`.
struct Mandate {
    address curator;
    /// Copied into each epoch at open; a change applies from the next epoch.
    PayTerms pay;
    /// Seconds. Also the window of `rebalanceBudget`. Copied into each epoch at open as its `endsAt`.
    uint32 epochLength;
    /// Rebalances per epoch. At least 1; pausing is `Charter.pauseCurator`, not a zero budget.
    uint16 rebalanceBudget;
    /// Seconds between rebalances.
    uint32 cooldown;
    /// Ticks. Bounds |spot - oracle| and |spot - truncated|.
    uint24 maxDeviation;
    /// Ticks. Bounds |spot - blockOpen|.
    uint24 intraBlockDelta;
    /// Ticks. tickUpper - tickLower must lie in [minWidth, maxWidth].
    int24 minWidth;
    int24 maxWidth;
    /// Swap leg: value out may fall short of value in, both at the oracle, by at most this.
    uint16 maxLossBps;
    /// Seconds. Oracle reads older than this revert everything except `withdraw`.
    uint32 oracleMaxAge;
    SwapVenue venue;
}

/// @notice What `checkRebalance` judges. Gathered once by the hook, before it touches the pool.
struct RebalanceSnapshot {
    uint48 timestamp;
    uint48 lastRebalanceAt;
    uint16 rebalancesThisEpoch;
    int24 spotTick;
    int24 oracleTick;
    int24 truncatedTick;
    int24 blockOpenTick;
    int24 tickLower;
    int24 tickUpper;
    int24 tickSpacing;
}

/// @notice Every mandate rule as a pure function. The hook gathers observations and applies effects;
/// whether an action is allowed is decided here and nowhere else.
library MandateLib {
    error InvalidMandate();
    error Cooldown(uint48 readyAt);
    error Budget(uint16 used, uint16 budget);
    error OracleDeviation(int24 spotTick, int24 referenceTick, uint24 maxDeviation);
    error IntraBlockMove(int24 spotTick, int24 blockOpenTick, uint24 intraBlockDelta);
    error Width(int24 width, int24 minWidth, int24 maxWidth);
    error MisalignedRange(int24 tickLower, int24 tickUpper);
    error SwapLegNotAllowed();
    error MaxLoss(uint256 valueIn, uint256 valueOut, uint16 maxLossBps);

    /// @notice Reverts `InvalidMandate` unless `m` is internally consistent for a pool with `tickSpacing`.
    /// @dev Runs on every write of a mandate, the guardian's included: `tightens` alone accepts a zero
    /// budget, epoch length or oracle age and crossed widths, any of which would brick deposits,
    /// settlement or rebalancing.
    function validate(Mandate memory m, int24 tickSpacing) internal pure {
        // TODO: curator != 0; pay.perfFeeBps <= 10_000; epochLength > 0; rebalanceBudget >= 1; oracleMaxAge > 0
        // TODO: 0 < minWidth <= maxWidth, both multiples of tickSpacing; maxLossBps <= 10_000
        // TODO: venue.tickSpacing == 0 (swapless) or a legal v4 fee/spacing pair
        revert NotImplemented();
    }

    /// @notice True when `next` gives the curator no power `current` did not, field by field.
    /// @dev The guardian's whole authority. A field added to `Mandate` must be added here, or the
    /// guardian can change it freely: compare all fields explicitly, no default branch.
    function tightens(Mandate memory current, Mandate memory next) internal pure returns (bool) {
        // TODO: equal: curator, epochLength, venue
        // TODO: next <= current: pay.perfFeeBps, pay.aumCapBase, pay.aumCapStep, rebalanceBudget, maxDeviation,
        //       intraBlockDelta, maxWidth, maxLossBps, oracleMaxAge
        // TODO: next >= current: cooldown, minWidth
        revert NotImplemented();
    }

    /// @notice The pre-trade gate. Reverts with the first rule broken, in this order: `Cooldown`, `Budget`,
    /// `OracleDeviation` (external feed, then truncated tick), `IntraBlockMove`, `Width`, `MisalignedRange`.
    function checkRebalance(Mandate memory m, RebalanceSnapshot memory s) internal pure {
        // TODO: s.timestamp >= s.lastRebalanceAt + m.cooldown (skip when lastRebalanceAt == 0)
        // TODO: s.rebalancesThisEpoch < m.rebalanceBudget
        // TODO: |spotTick - oracleTick| <= maxDeviation, then |spotTick - truncatedTick| <= maxDeviation
        // TODO: |spotTick - blockOpenTick| <= intraBlockDelta
        // TODO: minWidth <= tickUpper - tickLower <= maxWidth; both ticks multiples of tickSpacing
        // Stretch (skew cap on idle inventory) would be a post-trade check next to checkSwapLeg.
        revert NotImplemented();
    }

    /// @notice The post-trade gate on the external swap. Reverts `MaxLoss` when the value received,
    /// at the oracle, is more than `maxLossBps` below the value paid.
    /// @param amountIn what the vault paid, in the input currency
    /// @param amountOut what the vault received, in the output currency
    function checkSwapLeg(Mandate memory m, OraclePrice price, bool zeroForOne, uint256 amountIn, uint256 amountOut)
        internal
        pure
    {
        // TODO: revert SwapLegNotAllowed when m.venue.tickSpacing == 0
        // TODO: valueIn/valueOut = Valuation.quote of each leg at `price`
        // TODO: revert MaxLoss unless valueOut * 10_000 >= valueIn * (10_000 - m.maxLossBps)
        revert NotImplemented();
    }
}
