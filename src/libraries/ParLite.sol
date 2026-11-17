// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {NotImplemented} from "../NotImplemented.sol";
import {OraclePrice} from "./OraclePrice.sol";

/// @notice What the curator is paid and how much capacity a record earns. Part of the mandate, and copied
/// whole into each epoch when it opens, so a mandate change never reprices a live epoch.
struct PayTerms {
    uint16 perfFeeBps;
    /// Deposit ceiling on NAV for a curator with no record, in currency1 units.
    uint128 aumCapBase;
    /// Added to the ceiling per settled epoch with alpha >= 0.
    uint128 aumCapStep;
}

/// @notice The benchmark: what the vault held when the epoch opened, and the supply those tokens backed.
/// @dev Kept as amounts plus supply, not per-share fixed point, so scaling to the closing supply is one
/// mulDiv with no accumulated rounding. In-kind deposits and withdrawals leave it untouched.
struct HodlBasket {
    uint256 amount0;
    uint256 amount1;
    uint256 shares;
}

/// @notice The running epoch. The first deposit opens epoch 0 and every settlement opens the next, so an
/// epoch exists exactly when `Charter.totalShares() > 0` (dead shares keep supply above zero for good).
/// @dev `endsAt`, `curator` and `pay` are copied from the mandate at open. The record, the fee and the
/// fee rate belong to the epoch, whatever the mandate says by the time it settles.
struct EpochState {
    uint48 startedAt;
    uint48 endsAt;
    /// Counted against `Mandate.rebalanceBudget`.
    uint16 rebalances;
    address curator;
    PayTerms pay;
    HodlBasket hodl;
    /// Swap fees the position has collected since open, raw token units.
    uint256 fees0;
    uint256 fees1;
}

/// @notice One settled epoch of one curator. All values in currency1 units at the closing oracle price.
struct EpochRecord {
    uint256 fees;
    uint256 navEnd;
    uint256 hodlEnd;
    /// navEnd - hodlEnd.
    int256 alpha;
    /// Bps below the curator's high-water mark at close. End-of-epoch, not intra-epoch.
    uint16 drawdown;
    uint256 feePaid;
}

/// @notice A curator's history and the two numbers derived from it. Written only by `TrackRecordLib`.
struct TrackRecord {
    /// NAV per share, WAD, currency1. Starts at NAV per share when the curator's first epoch opens, so a
    /// new curator is never paid for gains made before them; moves only on an epoch that paid a fee.
    uint256 highWaterMark;
    /// The one number `aumCap` needs from `epochs`.
    uint32 nonNegativeEpochs;
    EpochRecord[] epochs;
}

/// @notice What the hook observes when an epoch closes.
struct EpochClose {
    /// `Valuation.nav` after the position's fees were collected.
    uint256 nav;
    uint256 supply;
    OraclePrice price;
    /// The epoch curator's `TrackRecord.highWaterMark`.
    uint256 highWaterMark;
}

struct Settlement {
    EpochRecord record;
    /// Minted to the epoch's curator. Dilutes so that the minted shares are worth `record.feePaid`.
    uint256 feeShares;
    /// The curator's mark after this epoch.
    uint256 highWaterMark;
}

/// @notice Par-lite: pay the curator only for NAV per share above both their high-water mark and what
/// holding the opening basket would be worth.
library ParLite {
    uint256 internal constant WAD = 1e18;

    /// @dev The fee rate is `epoch.pay.perfFeeBps`, never the live mandate's.
    function settle(EpochState memory epoch, EpochClose memory close) internal pure returns (Settlement memory) {
        // TODO: hodlEnd = Valuation.quote(hodl.amount0, hodl.amount1, close.price) * close.supply / hodl.shares
        // TODO: alpha = int(close.nav) - int(hodlEnd)
        // TODO: navPerShare = nav * WAD / supply; hodlPerShare = hodlEnd * WAD / supply
        // TODO: hurdle = max(close.highWaterMark, hodlPerShare)
        // TODO: feePerShare = navPerShare > hurdle ? (navPerShare - hurdle) * epoch.pay.perfFeeBps / 10_000 : 0
        // TODO: feePaid = feePerShare * supply / WAD; feeShares = supply * feePerShare / (navPerShare - feePerShare)
        // TODO: highWaterMark = feeShares > 0 ? navPerShare - feePerShare : close.highWaterMark
        //       Gains the LPs were never charged for are not a level the curator must re-earn.
        // TODO: drawdown = navPerShare < close.highWaterMark ? (hwm - navPerShare) * 10_000 / hwm : 0
        // TODO: fees = Valuation.quote(epoch.fees0, epoch.fees1, close.price)
        revert NotImplemented();
    }

    /// @notice Deposit ceiling on NAV. Rises one step per epoch with alpha >= 0; a negative epoch adds nothing.
    function aumCap(PayTerms memory pay, uint32 nonNegativeEpochs) internal pure returns (uint256) {
        return uint256(pay.aumCapBase) + uint256(pay.aumCapStep) * nonNegativeEpochs;
    }
}

/// @notice The only writer of a `TrackRecord`: its records, its high-water mark and its count of
/// non-negative epochs change here and nowhere else.
library TrackRecordLib {
    /// @dev Called as each epoch opens. Only one epoch runs at a time and each is appended when it settles,
    /// so an empty record means this is the curator's first epoch.
    function open(TrackRecord storage r, uint256 navPerShare) internal {
        if (r.epochs.length == 0) r.highWaterMark = navPerShare;
    }

    function append(TrackRecord storage r, Settlement memory s) internal returns (uint256 index) {
        r.epochs.push(s.record);
        r.highWaterMark = s.highWaterMark;
        if (s.record.alpha >= 0) r.nonNegativeEpochs++;
        return r.epochs.length - 1;
    }
}
