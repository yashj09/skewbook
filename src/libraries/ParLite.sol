// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {SafeCast} from "@uniswap/v4-core/src/libraries/SafeCast.sol";

import {OraclePrice} from "./OraclePrice.sol";
import {Valuation} from "./Valuation.sol";

/// @notice What the curator is paid, how long it is held back and how much capacity a record earns. Part
/// of the mandate, and copied whole into each epoch when it opens, so a mandate change never reprices a
/// live epoch.
struct PayTerms {
    uint16 perfFeeBps;
    /// Deposit ceiling on NAV for a curator with no record, in currency1 units.
    uint128 aumCapBase;
    /// Added to the ceiling per on-time settled epoch in which NAV over HODL rose.
    uint128 aumCapStep;
    /// Settlements a fee is held in escrow, exposed to clawback, before it is released to the curator.
    /// 1 to `ParLite.MAX_VEST_EPOCHS`.
    uint8 vestEpochs;
    /// Seconds after `endsAt` within which a settlement is on time. A later one still claws back, but pays
    /// no fee and releases no tranche. 1 to `ParLite.MAX_SETTLEMENT_GRACE`.
    uint32 settlementGrace;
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
    /// The ratio the curator must beat to be paid: the top of the gain the curator holds pay for, on today's
    /// supply. WAD at the start. Rises on a paid epoch to the post-fee ratio. Falls only on a clawback, to
    /// where the clawback stopped, and never below parity.
    uint256 relativeHighWaterMark;
    /// The ratio when the running epoch opened, after the previous epoch's fee or clawback.
    uint256 ratioAtOpen;
}

/// @notice The running epoch. The first deposit opens epoch 0 and every settlement opens the next, so an
/// epoch exists exactly when `Charter.totalShares() > 0` (dead shares keep supply above zero for good).
/// @dev `endsAt`, `curator` and `pay` are copied from the mandate at open. The record, the fee and the
/// fee rate belong to the epoch, whatever the mandate says by the time it settles.
struct EpochState {
    /// 0 for the epoch the first deposit opens, then one more per settlement.
    uint32 index;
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

/// @notice One settlement's fee, minted to Charter and held there for the curator until it vests. Until
/// then a fall of the ratio below `m1` burns the part of it the vault gave back.
/// @dev `m0` and `m1` are ratios on today's supply, like the tenure's mark. Every burn or mint of fee shares
/// restates them on the new supply, and a curator change restates them into the new tenure, so they are
/// always in the units of the ratio they are judged against. Live tranches are ordered by age, which is
/// also the order of their spans: each starts where the mark stood when it was paid.
struct Tranche {
    /// Who the shares are released to. A curator change does not change it.
    address curator;
    /// The epoch whose settlement paid it.
    uint32 epoch;
    /// The epoch at whose settlement it is released, after that settlement's clawback. Never earlier than
    /// an older tranche's.
    uint32 vestsAt;
    /// Escrowed shares not yet burned or released.
    uint256 shares;
    /// The mark before the payment. A ratio at or below it burns the whole tranche.
    uint256 m0;
    /// The mark after the payment: the ratio the fee paid up to. A partial clawback lowers it to where the
    /// clawback stopped.
    uint256 m1;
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
    /// This epoch's change in the ratio, before its fee or clawback, WAD.
    int256 ratioChange;
    /// Bps of the ratio below the relative high-water mark at close. End-of-epoch, not intra-epoch.
    uint16 drawdown;
    /// The fee this settlement put in escrow. A later clawback can burn some or all of it.
    uint256 feePaid;
}

/// @notice A curator's history across every tenure, and the one number `aumCap` needs from it. Written
/// only by `TrackRecordLib`.
struct TrackRecord {
    /// Epochs settled on time whose `ratioChange > 0`. A vault left alone scores exactly 0, so holding
    /// still earns no capacity.
    uint32 positiveEpochs;
    EpochRecord[] epochs;
}

/// @notice What the hook observes when an epoch closes.
struct EpochClose {
    /// `Valuation.nav` after the position's fees were collected.
    uint256 nav;
    /// Every share outstanding, escrowed fee shares included.
    uint256 supply;
    OraclePrice price;
    /// When the settlement runs. Later than `endsAt + pay.settlementGrace` is late.
    uint48 at;
}

struct Settlement {
    EpochRecord record;
    /// Minted into escrow as `escrow`'s last tranche. Dilutes so that the minted shares are worth at most
    /// `record.feePaid`.
    uint256 feeShares;
    /// Escrowed shares the clawback burns. Never in the same settlement as `feeShares`.
    uint256 burned;
    /// The tenure's mark after this epoch.
    uint256 relativeHighWaterMark;
    /// The ratio after the fee or the burn: the next epoch's `ratioAtOpen` if the curator stays.
    uint256 ratio;
    /// The live tranches after this settlement, oldest first.
    Tranche[] escrow;
    /// The tranches this settlement vested, each to be released whole to its curator. Empty when late.
    Tranche[] released;
    /// Settled after `endsAt + pay.settlementGrace`: no fee, no release, no AUM-cap step.
    bool late;
}

/// @notice Par-lite: pay the curator only for new highs of NAV per share relative to a HODL basket fixed
/// when their tenure began, and hold each fee in escrow for a few settlements so that a gain the vault
/// gives back takes its fee with it. A loss against the basket carries forward and must be re-earned first.
library ParLite {
    uint256 internal constant WAD = 1e18;
    /// The longest a fee waits in escrow, and so the most tranches ever live: a tranche is released at most
    /// this many on-time settlements after it is paid, an on-time settlement adds at most one, and a late
    /// one adds none.
    uint8 internal constant MAX_VEST_EPOCHS = 12;
    /// The longest `PayTerms.settlementGrace`. The grace is the window in which whoever settles picks the
    /// closing oracle price, so it stays short.
    uint32 internal constant MAX_SETTLEMENT_GRACE = 1 days;

    /// @notice Score the epoch, claw back escrowed fees the vault gave back, release the tranches that vest
    /// and escrow a fee on any new high, in that order. A late settlement (after `endsAt +
    /// pay.settlementGrace`) claws back as usual but pays no fee and releases nothing: the mark stays where
    /// it was, so a gain that lasts is paid at the next on-time settlement, and the tranches due wait for it.
    /// Waiting past the grace can only cost the curator, so nobody gains by delaying to pick the price.
    /// @dev The fee rate, vesting term and grace are `epoch.pay`'s, never the live mandate's. A clawback needs
    /// the ratio below the mark and a fee needs it above, so one settlement burns or mints, never both. NAV and
    /// the basket both go through `Valuation.quote` and both round down, so a basket nobody touched scores
    /// alpha == 0 and an unchanged ratio exactly. Every other rounding goes against the curator: HODL at
    /// the closing supply up, the ratio down, the fee and its shares down, burns and restated levels up.
    /// @param escrow the live tranches, oldest first. Not modified; `s.escrow` is the escrow after.
    function settle(EpochState memory epoch, Tenure memory tenure, Tranche[] memory escrow, EpochClose memory close)
        internal
        pure
        returns (Settlement memory s)
    {
        Tranche[] memory live = _copy(escrow);
        HodlBasket memory basket = tenure.basket;
        uint256 basketValue = Valuation.quote(basket.amount0, basket.amount1, close.price);
        uint256 hodlEnd = FullMath.mulDivRoundingUp(basketValue, close.supply, basket.shares);
        s.record.navEnd = close.nav;
        s.record.hodlEnd = hodlEnd;
        s.record.alpha = SafeCast.toInt256(close.nav) - SafeCast.toInt256(hodlEnd);
        s.record.fees = Valuation.quote(epoch.fees0, epoch.fees1, close.price);
        s.late = close.at > uint256(epoch.endsAt) + epoch.pay.settlementGrace;

        uint256 mark = tenure.relativeHighWaterMark;
        uint256 r = ratio(close.nav, hodlEnd);
        s.record.ratioChange = SafeCast.toInt256(r) - SafeCast.toInt256(tenure.ratioAtOpen);
        s.relativeHighWaterMark = mark;
        s.ratio = r;
        Tranche memory paid;
        if (r < mark) {
            s.record.drawdown = uint16((mark - r) * 10_000 / mark);
            _clawBack(s, live, r, close, basketValue, basket.shares);
        } else if (r > mark && !s.late) {
            paid = _pay(s, epoch, live, close, r, mark, basketValue, basket.shares);
        }
        (s.escrow, s.released) = _vest(live, epoch.index, !s.late, paid);
    }

    /// @dev A copy of every tranche, so `settle` can restate and burn its own and leave the caller's alone.
    function _copy(Tranche[] memory escrow) private pure returns (Tranche[] memory copy) {
        copy = new Tranche[](escrow.length);
        for (uint256 i; i < escrow.length; i++) {
            Tranche memory t = escrow[i];
            copy[i] =
                Tranche({curator: t.curator, epoch: t.epoch, vestsAt: t.vestsAt, shares: t.shares, m0: t.m0, m1: t.m1});
        }
    }

    /// @notice NAV over HODL, WAD, both for the same supply at the same price. 0 for a worthless basket,
    /// which therefore never pays.
    function ratio(uint256 nav, uint256 hodl) internal pure returns (uint256) {
        return hodl == 0 ? 0 : FullMath.mulDiv(nav, WAD, hodl);
    }

    /// @notice Deposit ceiling on NAV. Rises one step per on-time epoch whose ratio rose; a flat, falling or
    /// late one adds nothing.
    function aumCap(PayTerms memory pay, uint32 positiveEpochs) internal pure returns (uint256) {
        return uint256(pay.aumCapBase) + uint256(pay.aumCapStep) * positiveEpochs;
    }

    /// @notice Restate live escrow into a tenure that starts at parity where the last one closed at
    /// `ratioAtHandOver`, so the hand-over is the same point on both scales. Capped at parity, the new
    /// curator's mark, so no tranche sits above it.
    function handOver(Tranche[] memory escrow, uint256 ratioAtHandOver) internal pure {
        for (uint256 i; i < escrow.length; i++) {
            escrow[i].m0 = _handOver(escrow[i].m0, ratioAtHandOver);
            escrow[i].m1 = _handOver(escrow[i].m1, ratioAtHandOver);
        }
    }

    function _handOver(uint256 level, uint256 ratioAtHandOver) private pure returns (uint256) {
        return ratioAtHandOver == 0 ? WAD : Math.min(FullMath.mulDivRoundingUp(level, WAD, ratioAtHandOver), WAD);
    }

    /// @dev Burns, from every tranche paid above the ratio, the part the vault gave back: (m1 - r) / (m1 - m0)
    /// of it, rounded up, and all of it once r is at or below m0. It stops at the oldest tranche's m0, which
    /// is the top of every fee already released. A partial burn re-strikes m1 where it stopped, so a deeper
    /// fall later burns only the difference, and a recovery pays a new fee only above it.
    function _clawBack(
        Settlement memory s,
        Tranche[] memory escrow,
        uint256 r,
        EpochClose memory close,
        uint256 basketValue,
        uint256 basketShares
    ) private pure {
        if (escrow.length == 0) return;
        uint256 stop = Math.max(r, escrow[0].m0);
        uint256[] memory cuts = new uint256[](escrow.length);
        for (uint256 i; i < escrow.length; i++) {
            cuts[i] = _cut(escrow[i], stop);
            s.burned += cuts[i];
        }
        if (s.burned == 0) return;
        uint256 supply = close.supply - s.burned;
        s.ratio = ratio(close.nav, FullMath.mulDivRoundingUp(basketValue, supply, basketShares));
        // Where the clawback stopped, on the supply after the burn. Stopped at the ratio, that is the ratio
        // the burn left, exactly, so an unchanged vault next epoch neither burns nor pays.
        uint256 top = stop == r ? s.ratio : FullMath.mulDivRoundingUp(stop, close.supply, supply);
        for (uint256 i; i < escrow.length; i++) {
            Tranche memory t = escrow[i];
            t.shares -= cuts[i];
            t.m0 = FullMath.mulDivRoundingUp(t.m0, close.supply, supply);
            t.m1 = cuts[i] > 0 ? top : Math.min(FullMath.mulDivRoundingUp(t.m1, close.supply, supply), top);
        }
        // The mark falls to there: never below the ratio the burn left, so the curator is not paid on their
        // own refund, and never below parity, so nothing is paid behind HODL.
        s.relativeHighWaterMark = Math.max(Math.max(top, s.ratio), WAD);
    }

    /// @dev The shares of `t` a clawback that reached `stop` burns: all of them at or below m0, else
    /// (m1 - stop) / (m1 - m0) of them rounded up, and none if m1 is at or below `stop`. The m0 test comes
    /// first: a dust fee's span can round to a point (m0 >= m1), and a clawback that reaches it burns it.
    function _cut(Tranche memory t, uint256 stop) private pure returns (uint256) {
        if (t.m0 >= stop) return t.shares;
        if (t.m1 <= stop) return 0;
        return FullMath.mulDivRoundingUp(t.shares, t.m1 - stop, t.m1 - t.m0);
    }

    /// @dev The fee on a new high, as shares minted into a new tranche spanning the old mark to the new one.
    /// `paid.shares == 0` when nothing is minted.
    function _pay(
        Settlement memory s,
        EpochState memory epoch,
        Tranche[] memory escrow,
        EpochClose memory close,
        uint256 r,
        uint256 mark,
        uint256 basketValue,
        uint256 basketShares
    ) private pure returns (Tranche memory paid) {
        // perfFeeBps of (r - mark) x HODL per share, over the closing supply.
        uint256 feePaid = FullMath.mulDiv((r - mark) * epoch.pay.perfFeeBps, s.record.hodlEnd, 10_000 * WAD);
        // feePaid == nav only at a 100% fee over a zero mark, where no share count is worth the whole vault to
        // the curator: nothing is minted rather than dividing by zero. Shares are sized off NAV itself, so
        // they are worth at most `feePaid`.
        if (feePaid > 0 && feePaid < close.nav) {
            s.feeShares = FullMath.mulDiv(feePaid, close.supply, close.nav - feePaid);
        }
        if (s.feeShares == 0) return paid;
        s.record.feePaid = feePaid;
        uint256 supply = close.supply + s.feeShares;
        _restate(escrow, close.supply, supply);
        // Measured after the mint, so an unchanged vault next epoch sits exactly at the mark. The max keeps
        // the mark from slipping by the rounding of a 100% fee.
        s.ratio = ratio(close.nav, FullMath.mulDivRoundingUp(basketValue, supply, basketShares));
        s.relativeHighWaterMark = Math.max(s.ratio, mark);
        paid.curator = epoch.curator;
        paid.epoch = epoch.index;
        paid.vestsAt = epoch.index + epoch.pay.vestEpochs;
        paid.shares = s.feeShares;
        paid.m0 = FullMath.mulDivRoundingUp(mark, close.supply, supply);
        // The post-fee ratio, which is the new mark but for the rounding the max above guards.
        paid.m1 = s.ratio;
    }

    /// @dev A mint or burn of fee shares moves every ratio by `from / to` at an unchanged NAV. Levels round
    /// up, against the curator.
    function _restate(Tranche[] memory escrow, uint256 from, uint256 to) private pure {
        for (uint256 i; i < escrow.length; i++) {
            escrow[i].m0 = FullMath.mulDivRoundingUp(escrow[i].m0, from, to);
            escrow[i].m1 = FullMath.mulDivRoundingUp(escrow[i].m1, from, to);
        }
    }

    /// @dev Splits off the tranches due at the settlement of epoch `index` (none unless `release`), drops the
    /// ones burned to nothing, and appends `paid` if it holds shares. A tranche never vests before an older
    /// one, so what has been released is always the bottom of the span the curator holds pay for.
    function _vest(Tranche[] memory escrow, uint32 index, bool release, Tranche memory paid)
        private
        pure
        returns (Tranche[] memory live, Tranche[] memory released)
    {
        uint256 nLive = paid.shares > 0 ? 1 : 0;
        uint256 nReleased;
        for (uint256 i; i < escrow.length; i++) {
            if (escrow[i].shares == 0) continue;
            if (release && escrow[i].vestsAt <= index) nReleased++;
            else nLive++;
        }
        live = new Tranche[](nLive);
        released = new Tranche[](nReleased);
        nLive = 0;
        nReleased = 0;
        for (uint256 i; i < escrow.length; i++) {
            if (escrow[i].shares == 0) continue;
            if (release && escrow[i].vestsAt <= index) released[nReleased++] = escrow[i];
            else live[nLive++] = escrow[i];
        }
        if (paid.shares == 0) return (live, released);
        if (nLive > 0) paid.vestsAt = uint32(Math.max(paid.vestsAt, live[nLive - 1].vestsAt));
        live[nLive] = paid;
    }
}

/// @notice The only writer of a `TrackRecord`, of the `Tenure` and of the stored escrow: records, the
/// positive count, the basket, the relative mark, the opening ratio and the tranches change here and
/// nowhere else.
library TrackRecordLib {
    /// @dev Called as an epoch opens under a new curator. The basket is what the vault holds at that
    /// moment, so NAV per share equals HODL per share and the tenure starts at parity. The outgoing
    /// curator's escrow keeps its schedule and its exposure to clawback, restated into the new tenure.
    function begin(Tenure storage t, Tranche[] storage escrow, HodlBasket memory basket) internal {
        Tranche[] memory live = escrow;
        ParLite.handOver(live, t.ratioAtOpen);
        _store(escrow, live);
        t.basket = basket;
        t.relativeHighWaterMark = ParLite.WAD;
        t.ratioAtOpen = ParLite.WAD;
    }

    function append(TrackRecord storage r, Tenure storage t, Tranche[] storage escrow, Settlement memory s)
        internal
        returns (uint256 index)
    {
        r.epochs.push(s.record);
        if (s.record.ratioChange > 0 && !s.late) r.positiveEpochs++;
        t.relativeHighWaterMark = s.relativeHighWaterMark;
        t.ratioAtOpen = s.ratio;
        _store(escrow, s.escrow);
        return r.epochs.length - 1;
    }

    /// @dev Overwrites in place, so a tranche that stays costs no fresh slots.
    function _store(Tranche[] storage to, Tranche[] memory from) private {
        for (uint256 i; i < from.length; i++) {
            if (i < to.length) to[i] = from[i];
            else to.push(from[i]);
        }
        while (to.length > from.length) to.pop();
    }
}
