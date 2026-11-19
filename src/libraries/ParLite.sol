// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {SafeCast} from "@uniswap/v4-core/src/libraries/SafeCast.sol";

import {OraclePrice} from "./OraclePrice.sol";
import {Valuation} from "./Valuation.sol";

/// @notice What the curator is paid and how much capacity a record earns. Part of the mandate, and copied
/// whole into each epoch when it opens, so a mandate change never reprices a live epoch.
struct PayTerms {
    uint16 perfFeeBps;
    /// Deposit ceiling on NAV for a curator with no record, in currency1 units.
    uint128 aumCapBase;
    /// Added to the ceiling per settled epoch in which NAV over HODL did not fall.
    uint128 aumCapStep;
}

/// @notice The benchmark: what the vault held when the curator's tenure began, and the supply those tokens
/// backed. One share's part of it is `amount / shares`, whatever the supply is now.
/// @dev Kept as amounts plus supply, not per-share fixed point, so scaling to the closing supply is one
/// mulDiv with no accumulated rounding. In-kind deposits and withdrawals move holdings and supply in
/// proportion, so they leave it valid. Fee shares dilute it, as they dilute LPs: the fee is a cost the
/// benchmark does not pay.
struct HodlBasket {
    uint256 amount0;
    uint256 amount1;
    uint256 shares;
}

/// @notice The running curator's benchmark and how far ahead of it they have been paid. Starts when an epoch
/// opens under a curator other than the last epoch's (the first epoch included), and lasts until the
/// curator changes. Written only by `TrackRecordLib`.
/// @dev "Ratio" throughout is NAV per share over the basket's value per share at the same oracle price, WAD.
struct Tenure {
    HodlBasket basket;
    /// The ratio the curator must beat to be paid. WAD at the start; moves only on a paid epoch, to the
    /// post-fee ratio, and never falls.
    uint256 relativeHighWaterMark;
    /// The ratio when the running epoch opened, after the previous epoch's fee.
    uint256 ratioAtOpen;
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
    /// Swap fees the position has collected since open, raw token units.
    uint256 fees0;
    uint256 fees1;
}

/// @notice One settled epoch of one curator. Values in currency1 units at the closing oracle price.
struct EpochRecord {
    /// This epoch's swap fees.
    uint256 fees;
    uint256 navEnd;
    /// The tenure's basket for every share outstanding at close.
    uint256 hodlEnd;
    /// navEnd - hodlEnd: cumulative over the tenure, not this epoch's alone.
    int256 alpha;
    /// This epoch's change in the ratio, before its fee, WAD.
    int256 ratioChange;
    /// Bps of the ratio below the relative high-water mark at close. End-of-epoch, not intra-epoch.
    uint16 drawdown;
    uint256 feePaid;
}

/// @notice A curator's history across every tenure, and the one number `aumCap` needs from it. Written
/// only by `TrackRecordLib`.
struct TrackRecord {
    /// Epochs whose `ratioChange >= 0`.
    uint32 nonNegativeEpochs;
    EpochRecord[] epochs;
}

/// @notice What the hook observes when an epoch closes.
struct EpochClose {
    /// `Valuation.nav` after the position's fees were collected.
    uint256 nav;
    uint256 supply;
    OraclePrice price;
}

struct Settlement {
    EpochRecord record;
    /// Minted to the epoch's curator. Dilutes so that the minted shares are worth at most `record.feePaid`.
    uint256 feeShares;
    /// The tenure's mark after this epoch.
    uint256 relativeHighWaterMark;
    /// The ratio after the fee: the next epoch's `ratioAtOpen` if the curator stays.
    uint256 ratio;
}

/// @notice Par-lite: pay the curator only for new highs of NAV per share relative to a HODL basket fixed
/// when their tenure began. A loss against the basket carries forward and must be re-earned first.
library ParLite {
    uint256 internal constant WAD = 1e18;

    /// @dev The fee rate is `epoch.pay.perfFeeBps`, never the live mandate's. NAV and the basket both go
    /// through `Valuation.quote` and both round down, so a basket nobody touched scores alpha == 0 and an
    /// unchanged ratio exactly. Every other rounding goes against the curator: HODL at the closing supply
    /// up, the ratio down, the fee and its shares down.
    function settle(EpochState memory epoch, Tenure memory tenure, EpochClose memory close)
        internal
        pure
        returns (Settlement memory s)
    {
        HodlBasket memory basket = tenure.basket;
        uint256 basketValue = Valuation.quote(basket.amount0, basket.amount1, close.price);
        uint256 hodlEnd = FullMath.mulDivRoundingUp(basketValue, close.supply, basket.shares);
        s.record.navEnd = close.nav;
        s.record.hodlEnd = hodlEnd;
        s.record.alpha = SafeCast.toInt256(close.nav) - SafeCast.toInt256(hodlEnd);
        s.record.fees = Valuation.quote(epoch.fees0, epoch.fees1, close.price);

        uint256 mark = tenure.relativeHighWaterMark;
        uint256 r = ratio(close.nav, hodlEnd);
        s.record.ratioChange = SafeCast.toInt256(r) - SafeCast.toInt256(tenure.ratioAtOpen);
        s.relativeHighWaterMark = mark;
        s.ratio = r;
        if (r < mark) s.record.drawdown = uint16((mark - r) * 10_000 / mark);
        if (r <= mark) return s;

        // perfFeeBps of (r - mark) x HODL per share, over the closing supply.
        uint256 feePaid = FullMath.mulDiv((r - mark) * epoch.pay.perfFeeBps, hodlEnd, 10_000 * WAD);
        // feePaid == nav only at a 100% fee over a zero mark, where no share count is worth the whole vault
        // to the curator: nothing is minted rather than dividing by zero. Shares are sized off NAV itself,
        // so they are worth at most `feePaid`.
        if (feePaid > 0 && feePaid < close.nav) {
            s.feeShares = FullMath.mulDiv(feePaid, close.supply, close.nav - feePaid);
        }
        if (s.feeShares > 0) {
            s.record.feePaid = feePaid;
            // Measured after the mint, so an unchanged vault next epoch sits exactly at the mark. The max
            // keeps the mark from slipping by the rounding of a 100% fee.
            s.ratio =
                ratio(close.nav, FullMath.mulDivRoundingUp(basketValue, close.supply + s.feeShares, basket.shares));
            s.relativeHighWaterMark = Math.max(s.ratio, mark);
        }
    }

    /// @notice NAV over HODL, WAD, both for the same supply at the same price. 0 for a worthless basket,
    /// which therefore never pays.
    function ratio(uint256 nav, uint256 hodl) internal pure returns (uint256) {
        return hodl == 0 ? 0 : FullMath.mulDiv(nav, WAD, hodl);
    }

    /// @notice Deposit ceiling on NAV. Rises one step per epoch whose ratio did not fall; a falling one adds
    /// nothing.
    function aumCap(PayTerms memory pay, uint32 nonNegativeEpochs) internal pure returns (uint256) {
        return uint256(pay.aumCapBase) + uint256(pay.aumCapStep) * nonNegativeEpochs;
    }
}

/// @notice The only writer of a `TrackRecord` and of the `Tenure`: records, the non-negative count, the
/// basket, the relative mark and the opening ratio change here and nowhere else.
library TrackRecordLib {
    /// @dev Called as an epoch opens under a new curator. The basket is what the vault holds at that
    /// moment, so NAV per share equals HODL per share and the tenure starts at parity.
    function begin(Tenure storage t, HodlBasket memory basket) internal {
        t.basket = basket;
        t.relativeHighWaterMark = ParLite.WAD;
        t.ratioAtOpen = ParLite.WAD;
    }

    function append(TrackRecord storage r, Tenure storage t, Settlement memory s) internal returns (uint256 index) {
        r.epochs.push(s.record);
        if (s.record.ratioChange >= 0) r.nonNegativeEpochs++;
        t.relativeHighWaterMark = s.relativeHighWaterMark;
        t.ratioAtOpen = s.ratio;
        return r.epochs.length - 1;
    }
}
