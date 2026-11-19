// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {OraclePrice, OraclePriceLib} from "../../src/libraries/OraclePrice.sol";
import {
    EpochClose,
    EpochRecord,
    EpochState,
    HodlBasket,
    ParLite,
    PayTerms,
    Settlement,
    Tenure,
    TrackRecord,
    TrackRecordLib,
    Tranche
} from "../../src/libraries/ParLite.sol";
import {Holdings} from "../../src/libraries/ShareMath.sol";
import {Valuation} from "../../src/libraries/Valuation.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

/// @notice Par-lite pay rules, the tenure, the track record and the escrow, with no pool. Unless a test says
/// otherwise the tenure's basket is 100/100 over 200 shares and the fee is 10%. At parity that basket is
/// worth 1 per share, so the ratio reads as NAV per share.
contract ParLiteUnitTest is Test {
    using TrackRecordLib for TrackRecord;
    using TrackRecordLib for Tenure;

    uint256 internal constant WAD = 1e18;
    uint256 internal constant SUPPLY = 200e18;
    uint16 internal constant FEE_BPS = 1_000;

    MockOracle internal feed;
    OraclePrice internal parity;
    OraclePrice internal fourToOne;

    TrackRecord internal record;
    Tenure internal tenure;
    Tranche[] internal escrow;
    /// The supply in the record tests, which moves by each epoch's fee shares and burns.
    uint256 internal supply;
    /// The record tests' running epoch and the vesting term it opens with.
    uint32 internal index;
    uint8 internal vest;
    /// When the record tests settle, against an epoch that ends at 1 day with a 1-hour grace. 0 is on time.
    uint48 internal settledAt;

    function setUp() public {
        feed = new MockOracle(uint160(1 << 96));
        parity = OraclePriceLib.read(feed, 1 hours);
        fourToOne = _priceAt(uint160(2 << 96));
    }

    function _priceAt(uint160 sqrtPriceX96) internal returns (OraclePrice) {
        feed.setSqrtPriceX96(sqrtPriceX96);
        return OraclePriceLib.read(feed, 1 hours);
    }

    function _epoch(uint16 perfFeeBps) internal pure returns (EpochState memory) {
        return _epochAt(0, perfFeeBps, 7);
    }

    function _epochAt(uint32 i, uint16 perfFeeBps, uint8 vestEpochs) internal pure returns (EpochState memory) {
        return EpochState({
            index: i,
            startedAt: 0,
            endsAt: 1 days,
            rebalances: 0,
            curator: address(0xC0),
            pay: PayTerms({
                perfFeeBps: perfFeeBps,
                aumCapBase: 1_000e18,
                aumCapStep: 500e18,
                vestEpochs: vestEpochs,
                settlementGrace: 1 hours
            }),
            fees0: 0,
            fees1: 0
        });
    }

    /// No escrow: the settle tests pin the fee rule alone.
    function _none() internal pure returns (Tranche[] memory) {
        return new Tranche[](0);
    }

    function _basket() internal pure returns (HodlBasket memory) {
        return HodlBasket({amount0: 100e18, amount1: 100e18, shares: SUPPLY});
    }

    function _tenure(uint256 mark) internal pure returns (Tenure memory) {
        return Tenure({basket: _basket(), relativeHighWaterMark: mark, ratioAtOpen: WAD});
    }

    function _settle(OraclePrice price, uint256 nav, uint256 mark) internal pure returns (Settlement memory) {
        return ParLite.settle(
            _epoch(FEE_BPS), _tenure(mark), _none(), EpochClose({nav: nav, supply: SUPPLY, price: price, at: 0})
        );
    }

    // ---------------------------------------------------------------- settle

    function test_settle_paysOnNavAboveHodlNotOnNavGrowth() public view {
        Settlement memory s = _settle(fourToOne, 520e18, WAD);
        assertEq(s.record.hodlEnd, 500e18, "the basket is worth 2.5 per share at 4:1");
        assertEq(s.record.alpha, 20e18);
        assertEq(s.record.ratioChange, 0.04e18, "NAV per share 2.6 over HODL per share 2.5");
        assertEq(s.record.feePaid, 2e18, "10% of the 0.10 per share above HODL, whatever NAV per share started at");
        assertEq(s.relativeHighWaterMark, 1.036e18, "the mark moves to the post-fee ratio: 1.04 - 10% of 0.04");
        assertEq(s.ratio, s.relativeHighWaterMark, "which is where the vault sits after the mint");
    }

    function test_settle_relativeMarkBindsAboveHodl() public view {
        Settlement memory s = _settle(parity, 260e18, 1.2e18);
        assertEq(s.record.feePaid, 2e18, "10% of the 0.10 per share above the 1.2 mark, not of the 0.30 above HODL");
        assertEq(s.relativeHighWaterMark, 1.29e18);
    }

    function test_settle_atTheMarkPaysNothing() public view {
        Settlement memory s = _settle(parity, 200e18, WAD);
        assertEq(s.record.alpha, 0);
        assertEq(s.record.ratioChange, 0);
        assertEq(s.record.feePaid, 0);
        assertEq(s.feeShares, 0);
        assertEq(s.relativeHighWaterMark, WAD);
    }

    /// @dev The case a share-price high-water mark gets wrong: the basket was worth 2.5 a share when the
    /// tenure began at 4:1, the market fell to parity, and the vault lost less than holding would have.
    function test_settle_fallingMarketBeatingHodlIsPaid() public view {
        uint256 navPerShareAtStart = Valuation.quote(100e18, 100e18, fourToOne) * WAD / SUPPLY;
        Settlement memory s = _settle(parity, 210e18, WAD);

        assertLt(210e18 * WAD / SUPPLY, navPerShareAtStart, "NAV per share 1.05 is far below the 2.5 it started at");
        assertEq(s.record.hodlEnd, 200e18, "but holding the basket would be worth only 1.0 per share");
        assertEq(s.record.alpha, 10e18);
        assertEq(s.record.feePaid, 1e18, "10% of the 0.05 per share the vault beat HODL by");
        assertGt(s.feeShares, 0);
        assertEq(s.relativeHighWaterMark, 1.045e18);
    }

    function test_settle_drawdownIsBpsOfTheRatioBelowTheMark() public view {
        assertEq(_settle(parity, 200e18, 1.25e18).record.drawdown, 2_000, "a ratio of 1.0 is 20% below 1.25");
        assertEq(_settle(parity, 300e18, 1.25e18).record.drawdown, 0, "none above the mark");
        assertEq(_settle(fourToOne, 400e18, WAD).record.drawdown, 2_000, "400 against a 500 basket is 20% below parity");
    }

    function test_settle_valuesEpochFeesAtTheClosingPrice() public view {
        EpochState memory epoch = _epoch(FEE_BPS);
        epoch.fees0 = 3e18;
        epoch.fees1 = 5e18;
        Settlement memory s = ParLite.settle(
            epoch, _tenure(WAD), _none(), EpochClose({nav: 500e18, supply: SUPPLY, price: fourToOne, at: 0})
        );
        assertEq(s.record.fees, 17e18, "3 * 4 + 5");
        assertEq(s.record.navEnd, 500e18);
    }

    function test_settle_paysAtTheEpochsOwnRate() public view {
        EpochClose memory close = EpochClose({nav: 220e18, supply: SUPPLY, price: parity, at: 0});
        assertEq(ParLite.settle(_epoch(1_000), _tenure(WAD), _none(), close).record.feePaid, 2e18, "10% of the gain");
        assertEq(
            ParLite.settle(_epoch(5_000), _tenure(WAD), _none(), close).record.feePaid, 10e18, "50% of the same gain"
        );
        assertEq(ParLite.settle(_epoch(0), _tenure(WAD), _none(), close).record.feePaid, 0, "a zero rate pays nothing");
        assertEq(
            ParLite.settle(_epoch(0), _tenure(WAD), _none(), close).relativeHighWaterMark, WAD, "and leaves the mark"
        );
    }

    /// @dev The epoch ends at 1 day with a 1-hour grace. At the grace's last second the fee is paid; a second
    /// later it is not, and the mark stays, so the gain is paid at the next on-time settlement if it lasts.
    function test_settle_paysUpToTheLastSecondOfTheGraceAndNotAfter() public view {
        EpochState memory epoch = _epoch(FEE_BPS);
        uint48 lastOnTime = epoch.endsAt + epoch.pay.settlementGrace;

        Settlement memory onTime = ParLite.settle(
            epoch, _tenure(WAD), _none(), EpochClose({nav: 220e18, supply: SUPPLY, price: parity, at: lastOnTime})
        );
        assertFalse(onTime.late);
        assertEq(onTime.record.feePaid, 2e18, "10% of the gain, on time");

        Settlement memory late = ParLite.settle(
            epoch, _tenure(WAD), _none(), EpochClose({nav: 220e18, supply: SUPPLY, price: parity, at: lastOnTime + 1})
        );
        assertTrue(late.late);
        assertEq(late.record.ratioChange, onTime.record.ratioChange, "the record is the same fact");
        assertEq(late.record.feePaid, 0, "but a late settlement pays nothing");
        assertEq(late.feeShares, 0, "and mints nothing");
        assertEq(late.escrow.length, 0, "or escrows anything");
        assertEq(late.relativeHighWaterMark, WAD, "and leaves the mark below the gain");
        assertEq(late.ratio, 1.1e18, "the next epoch opens on the unpaid ratio");
    }

    function test_settle_hodlScalesToTheClosingSupply() public view {
        Settlement memory s = ParLite.settle(
            _epoch(FEE_BPS), _tenure(WAD), _none(), EpochClose({nav: 400e18, supply: 2 * SUPPLY, price: parity, at: 0})
        );
        assertEq(s.record.hodlEnd, 400e18, "in-kind deposits doubled supply, so the benchmark doubles");
        assertEq(s.record.alpha, 0);
        assertEq(s.record.ratioChange, 0, "and the ratio is unchanged");
    }

    function test_settle_fullFeeOverAZeroMarkMintsNothing() public view {
        Settlement memory s = ParLite.settle(
            _epoch(10_000), _tenure(0), _none(), EpochClose({nav: 1e18, supply: SUPPLY, price: parity, at: 0})
        );
        assertEq(s.feeShares, 0, "no finite share count is worth the whole vault");
        assertEq(s.record.feePaid, 0, "so nothing is paid");
        assertEq(s.relativeHighWaterMark, 0, "and the mark stays");
    }

    function test_settle_worthlessBasketPaysNothing() public view {
        Tenure memory t = _tenure(WAD);
        t.basket = HodlBasket({amount0: 0, amount1: 0, shares: SUPPLY});
        Settlement memory s =
            ParLite.settle(_epoch(FEE_BPS), t, _none(), EpochClose({nav: 1e18, supply: SUPPLY, price: parity, at: 0}));
        assertEq(s.ratio, 0, "no ratio over a basket worth nothing");
        assertEq(s.record.feePaid, 0, "so nothing is paid");
    }

    function testFuzz_settle_nothingPaidWhileTrailingHodl(uint256 nav, uint256 mark, uint160 sqrtPriceX96) public {
        OraclePrice price = _boundedPrice(sqrtPriceX96);
        uint256 hodlEnd = Valuation.quote(100e18, 100e18, price);
        nav = bound(nav, 0, hodlEnd);
        // A tenure starts its mark at parity and the mark never falls (testFuzz_record_*).
        mark = bound(mark, WAD, 1e30);

        Settlement memory s = _settle(price, nav, mark);

        assertLe(s.record.alpha, 0);
        assertLe(s.ratio, WAD, "at or below HODL the ratio is at most parity");
        assertEq(s.record.feePaid, 0, "no fee at or below HODL, whatever the mark");
        assertEq(s.feeShares, 0, "no fee shares");
        assertEq(s.relativeHighWaterMark, mark, "the mark stays");
    }

    function testFuzz_settle_noFeeAtOrBelowTheMark(uint256 nav, uint256 mark, uint160 sqrtPriceX96, uint256 closeSupply)
        public
    {
        OraclePrice price = _boundedPrice(sqrtPriceX96);
        closeSupply = bound(closeSupply, 1e3, 1e30);
        mark = bound(mark, WAD, 100 * WAD);
        uint256 hodlEnd = FullMath.mulDivRoundingUp(Valuation.quote(100e18, 100e18, price), closeSupply, SUPPLY);
        nav = bound(nav, 0, FullMath.mulDiv(mark, hodlEnd, WAD));

        Settlement memory s = ParLite.settle(
            _epoch(10_000), _tenure(mark), _none(), EpochClose({nav: nav, supply: closeSupply, price: price, at: 0})
        );

        assertLe(s.ratio, mark, "NAV at most the mark times HODL is a ratio at most the mark");
        assertEq(s.record.feePaid, 0, "so nothing is paid, even at a 100% rate");
        assertEq(s.feeShares, 0);
        assertEq(s.relativeHighWaterMark, mark, "and the mark stays");
    }

    function testFuzz_settle_feeOnlyAboveTheMark(uint256 nav, uint256 mark, uint160 sqrtPriceX96) public {
        OraclePrice price = _boundedPrice(sqrtPriceX96);
        nav = bound(nav, 0, 1e30);
        mark = bound(mark, WAD, 100 * WAD);

        Settlement memory s = _settle(price, nav, mark);

        uint256 hodlValue = Valuation.quote(100e18, 100e18, price);
        assertEq(s.record.hodlEnd, hodlValue, "at the basket's own supply HODL is the basket");
        uint256 r = nav * WAD / hodlValue;
        if (s.feeShares == 0) {
            assertEq(s.record.feePaid, 0, "nothing paid without shares minted");
            assertEq(s.relativeHighWaterMark, mark, "and the mark stays");
        } else {
            assertGt(r, mark, "paid only above the mark");
            assertGt(nav, hodlValue, "and so above HODL");
            assertLe(s.record.feePaid * 10_000 * WAD, (r - mark) * FEE_BPS * hodlValue, "on the excess only");
            assertLe(s.record.feePaid * 10_000, uint256(s.record.alpha) * FEE_BPS, "never more than the rate on alpha");
            assertGe(s.relativeHighWaterMark, mark, "a paid epoch never lowers the mark");
            assertLe(s.relativeHighWaterMark, r, "and raises it to no more than the pre-fee ratio");

            // The minted shares are worth no more than the fee, and what is left per share is still at
            // least the old mark times HODL per share: the curator took only from the excess.
            uint256 minted = SUPPLY + s.feeShares;
            assertLe(s.feeShares * nav / minted, s.record.feePaid, "fee shares are worth no more than the fee");
            assertGe(nav * WAD * SUPPLY, mark * hodlValue * minted, "LPs keep at least the old mark");
        }
    }

    /// @dev Open a tenure on any holdings at any price, change nothing, close at the same price: alpha and
    /// the ratio change are exactly zero and nobody is paid.
    function testFuzz_settle_untouchedBasketScoresZero(
        uint96 idle0,
        uint96 idle1,
        uint96 liquidity,
        int24 tickLower,
        int24 width,
        int24 priceTick,
        uint256 shares
    ) public {
        tickLower = int24(bound(tickLower, -100_000, 100_000)) / 60 * 60;
        width = int24(bound(width, 1, 500)) * 60;
        shares = bound(shares, 1_001, type(uint128).max);
        OraclePrice price = _priceAt(TickMath.getSqrtPriceAtTick(int24(bound(priceTick, -200_000, 200_000))));
        Holdings memory h = Holdings({
            idle0: idle0, idle1: idle1, liquidity: liquidity, tickLower: tickLower, tickUpper: tickLower + width
        });

        (uint256 amount0, uint256 amount1) = Valuation.amountsAt(h, price);
        tenure.begin(escrow, HodlBasket({amount0: amount0, amount1: amount1, shares: shares}));

        Settlement memory s = ParLite.settle(
            _epoch(FEE_BPS),
            tenure,
            escrow,
            EpochClose({nav: Valuation.nav(h, price), supply: shares, price: price, at: 0})
        );

        assertEq(s.record.alpha, 0, "an untouched basket neither beats nor trails itself");
        assertEq(s.record.navEnd, s.record.hodlEnd);
        assertEq(s.feeShares, 0, "and earns nothing");
        if (Valuation.quote(amount0, amount1, price) == 0) {
            // Worth nothing at the oracle (an empty vault, or dust that rounds to 0): the ratio is 0 by
            // definition, as `test_settle_worthlessBasketPaysNothing` pins, so it cannot hold at parity.
            assertEq(s.ratio, 0, "a worthless basket has no ratio");
            return;
        }
        assertEq(s.record.ratioChange, 0, "nor moves the ratio");
        assertEq(s.record.drawdown, 0);
    }

    function _boundedPrice(uint160 sqrtPriceX96) internal returns (OraclePrice) {
        return _priceAt(
            uint160(bound(sqrtPriceX96, TickMath.getSqrtPriceAtTick(-50_000), TickMath.getSqrtPriceAtTick(50_000)))
        );
    }

    // ---------------------------------------------------------------- the tenure, the record and the escrow

    function _beginTenure() internal {
        supply = SUPPLY;
        vest = 7;
        tenure.begin(escrow, _basket());
    }

    /// @dev Settles the record tests' running epoch at `price` with NAV set so the ratio on today's supply,
    /// escrow included, is exactly `r`.
    function _close(OraclePrice price, uint256 r) internal returns (Settlement memory s) {
        s = _closeAt(price, FullMath.mulDivRoundingUp(r, _hodl(price, supply), WAD));
        assertEq(s.record.navEnd * WAD / s.record.hodlEnd, r, "the helper hit the ratio it was asked for");
    }

    /// @dev Settles with NAV at `gross` times the basket for the LPs' own 200 shares: the ratio the vault
    /// would show had no fee ever been minted. No LP joins or leaves in these tests, so the vault gives a
    /// gain back exactly when `gross` falls.
    function _closeGross(OraclePrice price, uint256 gross) internal returns (Settlement memory) {
        return _closeAt(price, FullMath.mulDivRoundingUp(gross, _hodl(price, SUPPLY), WAD));
    }

    /// @dev Settles, appends, applies the mint or burn to the supply and moves to the next epoch.
    function _closeAt(OraclePrice price, uint256 nav) internal returns (Settlement memory s) {
        s = ParLite.settle(
            _epochAt(index, FEE_BPS, vest),
            tenure,
            escrow,
            EpochClose({nav: nav, supply: supply, price: price, at: settledAt})
        );
        record.append(tenure, escrow, s);
        supply = supply + s.feeShares - s.burned;
        index++;
    }

    function _hodl(OraclePrice price, uint256 shares) internal view returns (uint256) {
        HodlBasket memory b = tenure.basket;
        return FullMath.mulDivRoundingUp(Valuation.quote(b.amount0, b.amount1, price), shares, b.shares);
    }

    function _escrowed() internal view returns (uint256 total) {
        for (uint256 i; i < escrow.length; i++) {
            total += escrow[i].shares;
        }
    }

    function test_tenure_beginsAtParity() public {
        _beginTenure();
        assertEq(tenure.relativeHighWaterMark, WAD, "a tenure starts its mark at parity");
        assertEq(tenure.ratioAtOpen, WAD, "and its first epoch opens there");
        assertEq(abi.encode(tenure.basket), abi.encode(_basket()), "on the basket the vault holds");
    }

    function test_tenure_curatorChangeResetsBasketAndMark() public {
        _beginTenure();
        _close(parity, 1.1e18);
        assertGt(tenure.relativeHighWaterMark, WAD, "the outgoing curator was paid and raised the mark");
        _close(parity, 0.8e18);
        assertLt(tenure.ratioAtOpen, WAD, "then fell behind the basket");

        HodlBasket memory today = HodlBasket({amount0: 3e18, amount1: 7e18, shares: supply});
        tenure.begin(escrow, today);

        assertEq(abi.encode(tenure.basket), abi.encode(today), "the new tenure benchmarks today's holdings");
        assertEq(tenure.relativeHighWaterMark, WAD, "from parity: no inherited mark");
        assertEq(tenure.ratioAtOpen, WAD, "and no inherited loss");
        assertEq(record.epochs.length, 2, "the outgoing curator's record stays");
    }

    /// @dev The mark rises on a paid epoch and falls only on a clawback, to the ratio the burn left. Any
    /// other epoch leaves it where it was.
    function test_record_markMovesOnAPaidEpochAndOnAClawbackOnly() public {
        _beginTenure();

        Settlement memory first = _close(parity, 1.1e18);
        assertEq(first.record.feePaid, 2e18, "10% of 0.10 over parity, on 200 shares");
        assertEq(tenure.relativeHighWaterMark, 1.09e18, "a paid epoch moves the mark to the post-fee ratio");
        assertEq(tenure.ratioAtOpen, 1.09e18, "where the next epoch opens");

        Settlement memory flat = _close(parity, 1.09e18);
        assertEq(flat.record.feePaid + flat.burned, 0, "sitting at the mark neither pays nor claws back");
        assertEq(tenure.relativeHighWaterMark, 1.09e18, "and the mark stays");

        Settlement memory dip = _close(parity, 1.06e18);
        assertGt(dip.record.alpha, 0, "1.06 still beats HODL");
        assertEq(dip.record.feePaid, 0, "but is below the mark: no fee");
        assertGt(dip.burned, 0, "and gives back part of the gain the fee paid for, which burns that part");
        assertGt(dip.ratio, 1.06e18, "the burn lifts the LPs' ratio");
        assertEq(tenure.relativeHighWaterMark, dip.ratio, "and the mark falls to where the burn left it");

        Settlement memory same = _close(parity, dip.ratio);
        assertEq(same.record.feePaid + same.burned, 0, "an unchanged vault then neither pays nor burns");

        _close(parity, 0.75e18);
        assertEq(escrow.length, 0, "a loss below the whole span burns the rest");
        assertGe(tenure.relativeHighWaterMark, WAD, "and the mark never falls below parity");
        assertEq(record.epochs.length, 5, "every epoch is on the record");
    }

    /// @dev Fault 2 of the per-epoch scheme: re-basing the basket each epoch forgave a loss the moment the
    /// next epoch opened. Here the loss is a lower ratio, and the next epoch starts from it.
    function test_record_lossAgainstHodlCarriesForward() public {
        _beginTenure();

        Settlement memory loss = _close(fourToOne, 0.9e18);
        assertEq(loss.record.ratioChange, -0.1e18, "the vault falls 10% behind the basket");
        assertEq(loss.record.feePaid, 0);

        Settlement memory recovery = _close(parity, 1.0e18);
        assertEq(recovery.record.ratioChange, 0.1e18, "the next epoch gains 0.10 on the basket");
        assertEq(recovery.record.alpha, 0, "which only gets back to HODL");
        assertEq(recovery.record.feePaid, 0, "so the curator is paid nothing for it");

        Settlement memory gain = _close(fourToOne, 1.05e18);
        assertEq(gain.record.feePaid, 2.5e18, "paid only on the 0.05 above parity: 10% of 0.05 x 500");
    }

    function test_record_aumCapGrowsOnlyWhenTheRatioRises() public {
        PayTerms memory pay = _epoch(FEE_BPS).pay;
        _beginTenure();
        assertEq(ParLite.aumCap(pay, record.positiveEpochs), 1_000e18, "a curator with no record starts at base");

        _close(parity, WAD);
        assertEq(record.epochs[0].ratioChange, 0, "a vault left alone holds its ratio exactly");
        assertEq(ParLite.aumCap(pay, record.positiveEpochs), 1_000e18, "and an unchanged ratio earns no step");

        _close(fourToOne, 0.96e18);
        assertEq(ParLite.aumCap(pay, record.positiveEpochs), 1_000e18, "a falling ratio earns none either");

        _close(parity, 0.98e18);
        assertEq(ParLite.aumCap(pay, record.positiveEpochs), 1_500e18, "a rising one earns a step, paid or not");

        EpochRecord memory losing = record.epochs[1];
        assertEq(losing.ratioChange, -0.04e18, "the losing epoch stays on the record");
        assertEq(losing.alpha, -20e18);
    }

    // ---------------------------------------------------------------- clawback

    function test_clawback_feeOnAGainFullyGivenBackIsFullyBurned() public {
        _beginTenure();
        Settlement memory peak = _closeGross(parity, 1.1e18);
        assertEq(peak.record.feePaid, 2e18, "10% of a 0.10 gain on 200 shares");
        assertEq(escrow.length, 1, "held in escrow");
        assertEq(escrow[0].shares, peak.feeShares);
        assertEq(peak.released.length, 0, "not paid out");

        Settlement memory back = _closeGross(parity, WAD);
        assertEq(back.burned, peak.feeShares, "the vault is back where it started: the whole fee is burned");
        assertEq(escrow.length, 0);
        assertEq(back.released.length, 0, "and nothing reaches the curator");
        assertEq(supply, SUPPLY, "the burned shares leave the supply");
        assertEq(back.ratio, WAD, "so the LPs end exactly at HODL, as if no fee had been charged");
        assertGe(tenure.relativeHighWaterMark, WAD);
        assertApproxEqAbs(tenure.relativeHighWaterMark, WAD, 2, "and the mark is back at parity");
    }

    function test_clawback_partOfAGainGivenBackBurnsThatPart() public {
        _beginTenure();
        Settlement memory peak = _closeGross(parity, 1.1e18);
        Tranche memory paid = escrow[0];

        Settlement memory dip = _closeGross(parity, 1.05e18);
        uint256 r = dip.record.navEnd * WAD / dip.record.hodlEnd;
        assertEq(
            dip.burned,
            FullMath.mulDivRoundingUp(paid.shares, paid.m1 - r, paid.m1 - paid.m0),
            "(m1 - r) / (m1 - m0) of the tranche is burned"
        );
        // Levels carry 18 decimals, so the fraction is exact to about 1e-16, rounded against the curator.
        assertApproxEqRel(dip.burned, peak.feeShares / 2, 1e3, "half the gain given back is half the fee");
        assertGe(dip.burned, peak.feeShares / 2);
        assertEq(escrow[0].shares, peak.feeShares - dip.burned, "the rest stays in escrow");
        assertEq(tenure.relativeHighWaterMark, dip.ratio, "the mark falls to the ratio the burn left");
        assertEq(escrow[0].m1, dip.ratio, "and the tranche now pays only up to there");

        Settlement memory same = _closeGross(parity, 1.05e18);
        assertEq(same.burned, 0, "an unchanged vault burns nothing more");
        assertEq(same.feeShares, 0, "and pays nothing for the lift the burn gave the LPs");

        Settlement memory deeper = _closeGross(parity, 1.02e18);
        assertApproxEqRel(
            dip.burned + deeper.burned, peak.feeShares * 8 / 10, 1e3, "a deeper fall burns only the difference"
        );
    }

    function test_clawback_heldThroughItsTermIsReleasedWhole() public {
        _beginTenure();
        vest = 3;
        Settlement memory peak = _closeGross(parity, 1.1e18);
        assertEq(escrow[0].epoch, 0, "the tranche records the epoch that paid it");
        assertEq(escrow[0].vestsAt, 3, "and vests at the settlement three epochs later");

        for (uint256 k = 1; k < 3; k++) {
            Settlement memory held = _closeGross(parity, 1.1e18);
            assertEq(held.released.length, 0, "not before its term");
            assertEq(held.burned, 0, "and an unchanged vault claws nothing back");
        }
        Settlement memory vested = _closeGross(parity, 1.1e18);
        assertEq(vested.released.length, 1, "released at the settlement of epoch 3");
        assertEq(vested.released[0].shares, peak.feeShares, "whole");
        assertEq(vested.released[0].curator, address(0xC0), "to the curator who earned it");
        assertEq(escrow.length, 0);
        assertEq(supply, SUPPLY + peak.feeShares, "a release mints and burns nothing");

        uint256 mark = tenure.relativeHighWaterMark;
        Settlement memory fall = _closeGross(parity, WAD);
        assertEq(fall.burned, 0, "a released fee is out of the clawback's reach");
        assertEq(tenure.relativeHighWaterMark, mark, "and the mark stays at the top of the gain it paid for");
    }

    function test_clawback_theSettlementThatReleasesATrancheClawsBackFirst() public {
        _beginTenure();
        vest = 1;
        Settlement memory peak = _closeGross(parity, 1.1e18);
        Settlement memory dip = _closeGross(parity, 1.05e18);
        assertGt(dip.burned, 0, "the fall at the vesting settlement is clawed back");
        assertEq(dip.released.length, 1, "before the rest is released");
        assertEq(dip.released[0].shares + dip.burned, peak.feeShares);
    }

    function test_clawback_aLateSettlementClawsBackButReleasesNothing() public {
        _beginTenure();
        vest = 1;
        Settlement memory peak = _closeGross(parity, 1.1e18);

        settledAt = 1 days + 1 hours + 1;
        Settlement memory dip = _closeGross(parity, 1.05e18);
        assertTrue(dip.late);
        assertGt(dip.burned, 0, "the fall is clawed back, late or not");
        assertEq(dip.released.length, 0, "but nothing vests at a late settlement");
        assertEq(escrow.length, 1, "the due tranche stays");
        assertEq(escrow[0].shares + dip.burned, peak.feeShares, "less what was burned");

        Settlement memory flatLate = _closeGross(parity, 1.05e18);
        assertEq(flatLate.released.length, 0, "however many late settlements pass");
        assertEq(record.positiveEpochs, 1, "and no late epoch counts toward the cap");

        settledAt = 0;
        Settlement memory onTime = _closeGross(parity, 1.05e18);
        assertEq(onTime.released.length, 1, "the next on-time settlement releases it");
        assertEq(onTime.released[0].shares, peak.feeShares - dip.burned, "whatever is left of it");
        assertEq(escrow.length, 0);
    }

    /// @dev A dust fee's span can round to a point: the post-fee ratio (m1, rounded down) meets the old mark
    /// restated on the new supply (m0, rounded up). Found by the invariant suite with 3 shares on a supply of
    /// about 2e20. A clawback that reaches the point burns the tranche whole, as one reaching any m0 does.
    function test_clawback_burnsADustTrancheWhoseSpanRoundedToAPoint() public view {
        uint256 point = 1.004480458583228803e18;
        Tranche[] memory escrow_ = new Tranche[](1);
        escrow_[0] = Tranche({curator: address(0xC0), epoch: 5, vestsAt: 7, shares: 3, m0: point, m1: point});
        Tenure memory t = Tenure({basket: _basket(), relativeHighWaterMark: point, ratioAtOpen: point});

        // NAV for a closing ratio below the point, at parity on the basket's 200 shares.
        Settlement memory s = ParLite.settle(
            _epochAt(7, FEE_BPS, 2), t, escrow_, EpochClose({nav: 200.8e18, supply: SUPPLY, price: parity, at: 0})
        );
        assertLt(s.ratio, point, "the vault closed below the dust span");
        assertEq(s.burned, 3, "so the dust fee burns whole");
        assertEq(s.released.length, 0, "and none of it vests");
    }

    /// @dev `settle` restates, burns and re-strikes its own copy. A caller's escrow is the same after a
    /// clawback, a payment and a release as before.
    function test_settle_leavesTheEscrowItIsGivenUntouched() public {
        _beginTenure();
        _closeGross(parity, 1.1e18);
        _closeGross(parity, 1.2e18);
        Tranche[] memory given = escrow;
        bytes memory before = abi.encode(given);

        EpochState memory epoch = _epochAt(index, FEE_BPS, vest);
        Settlement memory clawback =
            ParLite.settle(epoch, tenure, given, EpochClose({nav: 210e18, supply: supply, price: parity, at: 0}));
        assertGt(clawback.burned, 0, "a clawback burned and restated");
        assertEq(abi.encode(given), before, "and left the caller's tranches alone");

        Settlement memory paid =
            ParLite.settle(epoch, tenure, given, EpochClose({nav: 300e18, supply: supply, price: parity, at: 0}));
        assertGt(paid.feeShares, 0, "a payment restated every level");
        assertEq(abi.encode(given), before, "and left them alone too");

        epoch.index = 100;
        Settlement memory released =
            ParLite.settle(epoch, tenure, given, EpochClose({nav: 250e18, supply: supply, price: parity, at: 0}));
        assertEq(released.released.length, 2, "a release split them off");
        assertEq(abi.encode(given), before, "and still left them alone");
    }

    function test_clawback_aTrancheNeverVestsBeforeAnOlderOne() public {
        _beginTenure();
        vest = 5;
        _closeGross(parity, 1.1e18);
        vest = 1;
        _closeGross(parity, 1.2e18);
        assertEq(escrow.length, 2);
        assertEq(escrow[0].vestsAt, 5);
        assertEq(escrow[1].vestsAt, 5, "a shorter term set later waits for the older tranche");
        assertEq(escrow[1].m0, escrow[0].m1, "and the two spans meet at the mark between them");
    }

    /// @dev Never paid twice: a gain half given back and then regained leaves the curator holding what one
    /// fee on it was.
    function test_clawback_aGainGivenBackAndRegainedIsPaidOnce() public {
        _beginTenure();
        Settlement memory peak = _closeGross(parity, 1.1e18);
        _closeGross(parity, 1.05e18);
        Settlement memory regain = _closeGross(parity, 1.1e18);

        assertGt(regain.feeShares, 0, "the regained half is paid");
        assertLt(regain.feeShares, peak.feeShares, "and only that half");
        assertLe(_escrowed(), peak.feeShares, "the curator holds one fee on the gain, not more");
        assertApproxEqRel(_escrowed(), peak.feeShares, 1e3, "and, to rounding against them, not less");
        assertApproxEqAbs(tenure.relativeHighWaterMark, peak.relativeHighWaterMark, 4, "and the mark is back");
    }

    /// @dev Not re-earned: a gain whose fee was clawed back in full is paid in full when the vault makes it
    /// again, with nothing to climb back first.
    function test_clawback_aGainWhoseFeeWasFullyClawedBackIsPaidAgainInFull() public {
        _beginTenure();
        Settlement memory peak = _closeGross(parity, 1.1e18);
        _closeGross(parity, WAD);
        Settlement memory regain = _closeGross(parity, 1.1e18);

        assertApproxEqAbs(regain.record.feePaid, peak.record.feePaid, 1e3, "the whole gain is paid again");
        assertApproxEqAbs(regain.feeShares, peak.feeShares, 1e3);
        assertEq(escrow.length, 1, "one fee held for one gain");
    }

    function test_clawback_aLossBelowParityStaysToBeReEarned() public {
        _beginTenure();
        _closeGross(parity, 1.1e18);
        Settlement memory loss = _closeGross(parity, 0.9e18);
        assertEq(escrow.length, 0, "the fee is burned");
        assertLt(loss.ratio, WAD, "and the vault is still behind HODL after the burn");
        assertGe(tenure.relativeHighWaterMark, WAD, "the mark stops at parity");

        Settlement memory up = _closeGross(parity, 0.95e18);
        assertGt(up.record.ratioChange, 0);
        assertEq(up.feeShares, 0, "a recovery that is still behind HODL pays nothing");
    }

    function test_handOver_carriesTheEscrowIntoTheNewTenure() public {
        _beginTenure();
        Settlement memory peak = _closeGross(parity, 1.1e18);
        Tranche memory before = escrow[0];

        tenure.begin(escrow, HodlBasket({amount0: 3e18, amount1: 7e18, shares: supply}));

        assertEq(escrow.length, 1, "a curator change keeps the escrow");
        assertEq(escrow[0].shares, before.shares, "and neither burns nor releases any of it");
        assertEq(escrow[0].vestsAt, before.vestsAt, "nor moves its term");
        assertEq(escrow[0].curator, before.curator, "it is still the outgoing curator's");
        assertEq(escrow[0].m1, WAD, "the hand-over is parity on the new tenure's scale");
        assertEq(escrow[0].m0, FullMath.mulDivRoundingUp(before.m0, WAD, peak.ratio), "and the span keeps its shape");
    }

    /// @dev Any path of ratios, prices, vesting terms and LPs joining or leaving in kind. Each fee is paid on
    /// a span of gross gain: the ratio the vault would show had no fee been minted, which mints and burns
    /// of fee shares leave alone. A new fee's span never starts below a span the curator still holds or
    /// was released pay for. After a clawback that stopped inside a tranche, the mark is the ratio the burn
    /// left (or parity), so nothing given back has to be re-earned. Shares are conserved throughout.
    function testFuzz_clawback_noGainIsPaidTwice(
        uint16[12] memory moves,
        int16[12] memory joins,
        int24[12] memory ticks,
        uint8[12] memory terms,
        uint16 feeBps
    ) public {
        feeBps = uint16(bound(feeBps, 1, 10_000));
        _beginTenure();
        Path memory path = Path({scale: 1e27, releasedTop: 0, minted: 0, burned: 0, released: 0});
        for (uint256 k; k < moves.length; k++) {
            vest = uint8(bound(terms[k], 1, ParLite.MAX_VEST_EPOCHS));
            OraclePrice price = _priceAt(TickMath.getSqrtPriceAtTick(int24(bound(ticks[k], -50_000, 50_000))));
            // An LP joins or leaves in kind: the supply moves, the ratio does not, escrow is untouched.
            supply = _max(supply * uint256(bound(int256(joins[k]), 50, 200)) / 100, _escrowed() + 1e18);
            _step(path, price, bound(moves[k], 5_000, 20_000) * 1e14, feeBps);
        }
    }

    /// The fuzz's model: gross ratio is the ratio over `scale` (1e27), and `scale` moves only on a mint or
    /// burn of fee shares, by the supply before over the supply after.
    struct Path {
        uint256 scale;
        /// The highest gross level any released fee paid up to.
        uint256 releasedTop;
        uint256 minted;
        uint256 burned;
        uint256 released;
    }

    function _step(Path memory path, OraclePrice price, uint256 r, uint16 feeBps) internal {
        uint256 markBefore = tenure.relativeHighWaterMark;
        uint256 floorBefore = escrow.length > 0 ? escrow[0].m0 : type(uint256).max;
        uint256 heldTop = path.releasedTop;
        for (uint256 i; i < escrow.length; i++) {
            heldTop = _max(heldTop, FullMath.mulDiv(escrow[i].m1, 1e27, path.scale));
        }
        uint256 supplyBefore = supply;

        uint256 nav = FullMath.mulDivRoundingUp(r, _hodl(price, supply), WAD);
        Settlement memory s = ParLite.settle(
            _epochAt(index, feeBps, vest), tenure, escrow, EpochClose({nav: nav, supply: supply, price: price, at: 0})
        );
        record.append(tenure, escrow, s);
        supply = supply + s.feeShares - s.burned;
        index++;
        if (supply != supplyBefore) path.scale = FullMath.mulDiv(path.scale, supplyBefore, supply);

        if (s.feeShares > 0) {
            assertGt(r, markBefore, "a fee only on a new high");
            assertEq(s.burned, 0, "never a burn and a mint at once");
            uint256 from = FullMath.mulDiv(escrow[escrow.length - 1].m0, 1e27, path.scale);
            assertGe(from + from / 1e12, heldTop, "a new fee starts above every gain still paid for");
            path.minted += s.feeShares;
        }
        if (s.burned > 0) {
            assertLt(r, markBefore, "a clawback only below the mark");
            path.burned += s.burned;
            if (r >= floorBefore) {
                assertEq(tenure.relativeHighWaterMark, _max(s.ratio, WAD), "nothing given back to re-earn");
            }
        }
        for (uint256 i; i < s.released.length; i++) {
            path.releasedTop = _max(path.releasedTop, FullMath.mulDiv(s.released[i].m1, 1e27, path.scale));
            path.released += s.released[i].shares;
        }

        assertGe(tenure.relativeHighWaterMark, WAD, "the mark never falls below parity");
        assertLe(escrow.length, ParLite.MAX_VEST_EPOCHS, "the escrow stays bounded");
        for (uint256 i; i < escrow.length; i++) {
            assertLe(escrow[i].m1, tenure.relativeHighWaterMark, "no tranche pays above the mark");
            assertGe(escrow[i].vestsAt, index, "a tranche past its term is released");
            if (i > 0) assertGe(escrow[i].vestsAt, escrow[i - 1].vestsAt, "tranches vest in order");
        }
        assertEq(path.minted, path.burned + path.released + _escrowed(), "every fee share is held, burned or released");
    }

    function _max(uint256 a, uint256 b) internal pure returns (uint256) {
        return a > b ? a : b;
    }
}
