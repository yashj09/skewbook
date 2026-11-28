// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {OraclePrice} from "./OraclePrice.sol";
import {EpochClose, EpochState, ParLite, PayTerms, Settlement, Tenure, Tranche} from "./ParLite.sol";
import {Holdings} from "./ShareMath.sol";
import {Valuation} from "./Valuation.sol";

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
    /// Ticks. Bounds |spot - oracle| on every deposit and rebalance, and |spot - truncated| on a rebalance
    /// with liquidity at spot.
    uint24 maxDeviation;
    /// Ticks. Bounds |spot - blockOpen| on a rebalance with liquidity at spot.
    uint24 intraBlockDelta;
    /// Ticks. tickUpper - tickLower must lie in [minWidth, maxWidth].
    int24 minWidth;
    int24 maxWidth;
    /// Swap leg: value out may fall short of value in, both at the oracle, by at most this.
    uint16 maxLossBps;
    /// Post-rebalance idle inventory: |v0 - v1| at the oracle may not exceed this fraction of NAV; 0 disables.
    uint16 maxSkewBps;
    /// Seconds. Oracle reads older than this revert everything except `withdraw`.
    uint32 oracleMaxAge;
    SwapVenue venue;
}

/// @notice What `checkRebalance` judges. Gathered once by the hook, before it touches the pool.
struct RebalanceSnapshot {
    uint48 timestamp;
    /// The running epoch's end; 0 before the first deposit opens one.
    uint48 epochEndsAt;
    uint48 lastRebalanceAt;
    uint16 rebalancesThisEpoch;
    int24 spotTick;
    int24 oracleTick;
    int24 truncatedTick;
    int24 blockOpenTick;
    int24 tickLower;
    int24 tickUpper;
    int24 tickSpacing;
    /// The swap leg's input; 0 for a swapless re-range.
    uint128 swapAmountIn;
    /// The pool's in-range liquidity at spot. 0 when no position covers spot (all idle, or out of range).
    uint128 activeLiquidity;
}

/// @notice Every mandate rule as a pure function. The hook gathers observations and applies effects;
/// whether an action is allowed is decided here and nowhere else.
library MandateLib {
    using Hooks for IHooks;
    using LPFeeLibrary for uint24;

    error InvalidMandate();
    error EpochOverdue(uint48 endsAt);
    error Cooldown(uint48 readyAt);
    error Budget(uint16 used, uint16 budget);
    error OracleDeviation(int24 spotTick, int24 referenceTick, uint24 maxDeviation);
    error IntraBlockMove(int24 spotTick, int24 blockOpenTick, uint24 intraBlockDelta);
    error Width(int24 width, int24 minWidth, int24 maxWidth);
    error MisalignedRange(int24 tickLower, int24 tickUpper);
    error SwapLegNotAllowed();
    error MaxLoss(uint256 valueIn, uint256 valueOut, uint16 maxLossBps);
    error SkewExceeded(uint256 value0, uint256 value1, uint16 maxSkewBps);

    /// @notice Reverts `InvalidMandate` unless `m` is internally consistent for a pool with `tickSpacing`.
    /// @dev Runs on every write of a mandate: the constructor's, the owner's and the guardian's. A zero
    /// budget, epoch length or oracle age, or crossed widths, would brick rebalancing, deposits or
    /// settlement. A vesting term of 1 to `ParLite.MAX_VEST_EPOCHS` keeps the escrow, and so the work in
    /// every settlement, bounded. A settlement grace of 1 second to `ParLite.MAX_SETTLEMENT_GRACE` keeps the
    /// window in which a settler picks the closing price short. A spacing below 1 is refused before the
    /// width checks divide by it.
    function validate(Mandate memory m, int24 tickSpacing) public pure {
        bool valid = tickSpacing > 0 && m.curator != address(0) && m.pay.perfFeeBps <= 10_000 && m.pay.vestEpochs >= 1
            && m.pay.vestEpochs <= ParLite.MAX_VEST_EPOCHS && m.pay.settlementGrace > 0
            && m.pay.settlementGrace <= ParLite.MAX_SETTLEMENT_GRACE && m.epochLength > 0 && m.rebalanceBudget >= 1
            && m.oracleMaxAge > 0 && m.minWidth > 0 && m.minWidth <= m.maxWidth && m.minWidth % tickSpacing == 0
            && m.maxWidth % tickSpacing == 0 && m.maxLossBps <= 10_000 && m.maxSkewBps <= 10_000
            && (m.venue.tickSpacing == 0 || _isLegalPool(m.venue));
        if (!valid) revert InvalidMandate();
    }

    /// @dev The checks `PoolManager.initialize` makes on a key's fee, spacing and hooks, so a venue that
    /// could never exist is refused when the mandate is written, not at the first swap.
    function _isLegalPool(SwapVenue memory v) private pure returns (bool) {
        return v.tickSpacing >= TickMath.MIN_TICK_SPACING && v.tickSpacing <= TickMath.MAX_TICK_SPACING
            && (v.fee.isDynamicFee() || v.fee.isValid()) && v.hooks.isValidHookAddress(v.fee);
    }

    /// @notice Write `m` into `to`, field by field.
    /// @dev Linked, and field by field through a storage pointer, so the copy is emitted once and outside
    /// Charter. A field added to `Mandate` must be added here (test/Roles.t.sol
    /// `test_mandateWrites_keepEveryField` catches a miss).
    function store(Mandate storage to, Mandate memory m) public {
        to.curator = m.curator;
        to.pay = m.pay;
        to.epochLength = m.epochLength;
        to.rebalanceBudget = m.rebalanceBudget;
        to.cooldown = m.cooldown;
        to.maxDeviation = m.maxDeviation;
        to.intraBlockDelta = m.intraBlockDelta;
        to.minWidth = m.minWidth;
        to.maxWidth = m.maxWidth;
        to.maxLossBps = m.maxLossBps;
        to.maxSkewBps = m.maxSkewBps;
        to.oracleMaxAge = m.oracleMaxAge;
        to.venue = m.venue;
    }

    /// @notice True when `next` gives the curator no power `current` did not, field by field.
    /// @dev The guardian's whole authority. A field added to `Mandate` must be added here, or the
    /// guardian can change it freely: compare all fields explicitly, no default branch.
    /// The venue may only stay as it is or become swapless: any other venue is a different counterparty.
    /// A longer `vestEpochs` holds the curator's pay at risk for longer, so it is the stricter one. A shorter
    /// `settlementGrace` leaves the curator less room to pick the closing price, so it is the stricter one.
    /// `maxSkewBps == 0` disables the idle skew cap, so enabling a cap from 0 tightens and returning to 0
    /// loosens.
    /// `oracleMaxAge` is fixed: deposits and settlement read the feed too, so a shorter age than the feed's
    /// heartbeat would let the guardian stop them, not just the curator.
    function tightens(Mandate memory current, Mandate memory next) public pure returns (bool) {
        return next.curator == current.curator && next.epochLength == current.epochLength
            && (next.venue.tickSpacing == 0 || _sameVenue(current.venue, next.venue))
            && next.pay.perfFeeBps <= current.pay.perfFeeBps && next.pay.aumCapBase <= current.pay.aumCapBase
            && next.pay.aumCapStep <= current.pay.aumCapStep && next.pay.vestEpochs >= current.pay.vestEpochs
            && next.pay.settlementGrace <= current.pay.settlementGrace
            && next.rebalanceBudget <= current.rebalanceBudget && next.cooldown >= current.cooldown
            && next.maxDeviation <= current.maxDeviation && next.intraBlockDelta <= current.intraBlockDelta
            && next.minWidth >= current.minWidth && next.maxWidth <= current.maxWidth
            && next.maxLossBps <= current.maxLossBps
            && (current.maxSkewBps == 0 || (next.maxSkewBps != 0 && next.maxSkewBps <= current.maxSkewBps))
            && next.oracleMaxAge == current.oracleMaxAge;
    }

    function _sameVenue(SwapVenue memory a, SwapVenue memory b) private pure returns (bool) {
        return a.fee == b.fee && a.tickSpacing == b.tickSpacing && address(a.hooks) == address(b.hooks);
    }

    /// @notice The pre-trade gate. Reverts with the first rule broken, in this order: `EpochOverdue`,
    /// `Cooldown`, `Budget`, `OracleDeviation` (external feed, then truncated tick), `IntraBlockMove`, `Width`,
    /// `MisalignedRange`, `SwapLegNotAllowed`. The first rebalance (`lastRebalanceAt == 0`) has no cooldown.
    /// @dev A rebalance after `endsAt` would spend a closed epoch's budget and move the NAV it is scored on;
    /// `settleEpoch` opens the next one first. With no epoch yet (`epochEndsAt == 0`) there is nothing to move.
    /// With no liquidity at spot a swap costs nothing and says nothing about price, so the trail does not
    /// follow it (`Charter.beforeSwap`) and only the feed binds: anyone can move spot for free, and the
    /// curator must be able to move it back inside the feed gate and rebalance in the same transaction.
    function checkRebalance(Mandate memory m, RebalanceSnapshot memory s) public pure {
        if (s.timestamp >= s.epochEndsAt) revert EpochOverdue(s.epochEndsAt);
        if (s.lastRebalanceAt != 0) {
            uint48 readyAt = s.lastRebalanceAt + m.cooldown;
            if (s.timestamp < readyAt) revert Cooldown(readyAt);
        }
        if (s.rebalancesThisEpoch >= m.rebalanceBudget) revert Budget(s.rebalancesThisEpoch, m.rebalanceBudget);
        checkSpot(m.maxDeviation, s.spotTick, s.oracleTick);
        if (s.activeLiquidity > 0) {
            checkSpot(m.maxDeviation, s.spotTick, s.truncatedTick);
            if (_distance(s.spotTick, s.blockOpenTick) > m.intraBlockDelta) {
                revert IntraBlockMove(s.spotTick, s.blockOpenTick, m.intraBlockDelta);
            }
        }
        int24 width = s.tickUpper - s.tickLower;
        if (width < m.minWidth || width > m.maxWidth) revert Width(width, m.minWidth, m.maxWidth);
        if (s.tickLower % s.tickSpacing != 0 || s.tickUpper % s.tickSpacing != 0) {
            revert MisalignedRange(s.tickLower, s.tickUpper);
        }
        // Before the trade: a swapless venue's key names a pool that can never exist.
        if (s.swapAmountIn > 0 && m.venue.tickSpacing == 0) revert SwapLegNotAllowed();
    }

    /// @notice Reverts `OracleDeviation` unless `spotTick` is within `maxDeviation` ticks of `referenceTick`.
    /// @dev The one statement of the price gate, for every deposit and every rebalance.
    function checkSpot(uint24 maxDeviation, int24 spotTick, int24 referenceTick) internal pure {
        if (_distance(spotTick, referenceTick) > maxDeviation) {
            revert OracleDeviation(spotTick, referenceTick, maxDeviation);
        }
    }

    function _distance(int24 a, int24 b) private pure returns (uint256) {
        int256 d = int256(a) - b;
        return uint256(d < 0 ? -d : d);
    }

    /// @notice The post-trade gate on the external swap. Reverts `MaxLoss` when the value received,
    /// at the oracle, is more than `maxLossBps` below the value paid.
    /// @param amountIn what the vault paid, in the input currency
    /// @param amountOut what the vault received, in the output currency
    function checkSwapLeg(Mandate memory m, OraclePrice price, bool zeroForOne, uint256 amountIn, uint256 amountOut)
        public
        pure
    {
        if (m.venue.tickSpacing == 0) revert SwapLegNotAllowed();
        (uint256 valueIn, uint256 valueOut) = zeroForOne
            ? (Valuation.quote(amountIn, 0, price), amountOut)
            : (amountIn, Valuation.quote(amountOut, 0, price));
        // Rounding the floor up makes the bound strict to the wei, and mulDiv keeps it overflow-free.
        if (valueOut < FullMath.mulDivRoundingUp(valueIn, 10_000 - m.maxLossBps, 10_000)) {
            revert MaxLoss(valueIn, valueOut, m.maxLossBps);
        }
    }

    /// @notice The post-trade gate on idle inventory. Reverts `SkewExceeded` when |value0 - value1| of idle
    /// claims at the oracle exceeds `maxSkewBps` of vault NAV; 0 disables it.
    /// @dev Measured against total NAV rather than idle value alone because `LiquidityAmounts` leaves
    /// rounding dust on whichever side did not bind, which would otherwise show 100% idle skew.
    function checkSkew(uint16 maxSkewBps, Holdings memory h, OraclePrice price) public pure {
        if (maxSkewBps == 0) return;
        uint256 v0 = Valuation.quote(h.idle0, 0, price);
        uint256 v1 = h.idle1;
        uint256 nav = Valuation.nav(h, price);
        uint256 diff = v0 > v1 ? v0 - v1 : v1 - v0;
        if (diff > FullMath.mulDiv(nav, maxSkewBps, 10_000)) {
            revert SkewExceeded(v0, v1, maxSkewBps);
        }
    }

    /// @notice `ParLite.settle`, linked: what the epoch's pay terms owe, claw back and release.
    /// @dev The logic is ParLite's and stays there. This entry point only moves its body out of Charter
    /// (EIP-170), as `store` does for the mandate copy: Charter reaches it by DELEGATECALL, so it adds no
    /// trust boundary.
    function settle(EpochState memory epoch, Tenure memory tenure, Tranche[] memory escrow, EpochClose memory close)
        public
        pure
        returns (Settlement memory)
    {
        return ParLite.settle(epoch, tenure, escrow, close);
    }
}
