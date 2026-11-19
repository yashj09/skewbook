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
    TrackRecordLib
} from "../../src/libraries/ParLite.sol";
import {Holdings} from "../../src/libraries/ShareMath.sol";
import {Valuation} from "../../src/libraries/Valuation.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

/// @notice Par-lite pay rules, the tenure and the track record, with no pool. Unless a test says otherwise
/// the tenure's basket is 100/100 over 200 shares and the fee is 10%. At parity that basket is worth 1 per
/// share, so the ratio reads as NAV per share.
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
    /// The supply in the record tests, which grows by each epoch's fee shares.
    uint256 internal supply;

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
        return EpochState({
            startedAt: 0,
            endsAt: 1 days,
            rebalances: 0,
            curator: address(0xC0),
            pay: PayTerms({perfFeeBps: perfFeeBps, aumCapBase: 1_000e18, aumCapStep: 500e18}),
            fees0: 0,
            fees1: 0
        });
    }

    function _basket() internal pure returns (HodlBasket memory) {
        return HodlBasket({amount0: 100e18, amount1: 100e18, shares: SUPPLY});
    }

    function _tenure(uint256 mark) internal pure returns (Tenure memory) {
        return Tenure({basket: _basket(), relativeHighWaterMark: mark, ratioAtOpen: WAD});
    }

    function _settle(OraclePrice price, uint256 nav, uint256 mark) internal pure returns (Settlement memory) {
        return ParLite.settle(_epoch(FEE_BPS), _tenure(mark), EpochClose({nav: nav, supply: SUPPLY, price: price}));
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
        Settlement memory s =
            ParLite.settle(epoch, _tenure(WAD), EpochClose({nav: 500e18, supply: SUPPLY, price: fourToOne}));
        assertEq(s.record.fees, 17e18, "3 * 4 + 5");
        assertEq(s.record.navEnd, 500e18);
    }

    function test_settle_paysAtTheEpochsOwnRate() public view {
        EpochClose memory close = EpochClose({nav: 220e18, supply: SUPPLY, price: parity});
        assertEq(ParLite.settle(_epoch(1_000), _tenure(WAD), close).record.feePaid, 2e18, "10% of the gain");
        assertEq(ParLite.settle(_epoch(5_000), _tenure(WAD), close).record.feePaid, 10e18, "50% of the same gain");
        assertEq(ParLite.settle(_epoch(0), _tenure(WAD), close).record.feePaid, 0, "a zero rate pays nothing");
        assertEq(ParLite.settle(_epoch(0), _tenure(WAD), close).relativeHighWaterMark, WAD, "and leaves the mark");
    }

    function test_settle_hodlScalesToTheClosingSupply() public view {
        Settlement memory s =
            ParLite.settle(_epoch(FEE_BPS), _tenure(WAD), EpochClose({nav: 400e18, supply: 2 * SUPPLY, price: parity}));
        assertEq(s.record.hodlEnd, 400e18, "in-kind deposits doubled supply, so the benchmark doubles");
        assertEq(s.record.alpha, 0);
        assertEq(s.record.ratioChange, 0, "and the ratio is unchanged");
    }

    function test_settle_fullFeeOverAZeroMarkMintsNothing() public view {
        Settlement memory s =
            ParLite.settle(_epoch(10_000), _tenure(0), EpochClose({nav: 1e18, supply: SUPPLY, price: parity}));
        assertEq(s.feeShares, 0, "no finite share count is worth the whole vault");
        assertEq(s.record.feePaid, 0, "so nothing is paid");
        assertEq(s.relativeHighWaterMark, 0, "and the mark stays");
    }

    function test_settle_worthlessBasketPaysNothing() public view {
        Tenure memory t = _tenure(WAD);
        t.basket = HodlBasket({amount0: 0, amount1: 0, shares: SUPPLY});
        Settlement memory s = ParLite.settle(_epoch(FEE_BPS), t, EpochClose({nav: 1e18, supply: SUPPLY, price: parity}));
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

        Settlement memory s =
            ParLite.settle(_epoch(10_000), _tenure(mark), EpochClose({nav: nav, supply: closeSupply, price: price}));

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
        tenure.begin(HodlBasket({amount0: amount0, amount1: amount1, shares: shares}));

        Settlement memory s = ParLite.settle(
            _epoch(FEE_BPS), tenure, EpochClose({nav: Valuation.nav(h, price), supply: shares, price: price})
        );

        assertEq(s.record.alpha, 0, "an untouched basket neither beats nor trails itself");
        assertEq(s.record.navEnd, s.record.hodlEnd);
        assertEq(s.record.ratioChange, 0, "nor moves the ratio");
        assertEq(s.feeShares, 0, "and earns nothing");
        assertEq(s.record.drawdown, 0);
    }

    function _boundedPrice(uint160 sqrtPriceX96) internal returns (OraclePrice) {
        return _priceAt(
            uint160(bound(sqrtPriceX96, TickMath.getSqrtPriceAtTick(-50_000), TickMath.getSqrtPriceAtTick(50_000)))
        );
    }

    // ---------------------------------------------------------------- the tenure and the record

    /// @dev Settles one epoch of the record tests' tenure at `price`, with NAV set so the ratio is exactly
    /// `r`, then appends it and adds its fee shares to the supply.
    function _close(OraclePrice price, uint256 r) internal returns (Settlement memory s) {
        HodlBasket memory b = tenure.basket;
        uint256 hodlEnd = FullMath.mulDivRoundingUp(Valuation.quote(b.amount0, b.amount1, price), supply, b.shares);
        uint256 nav = FullMath.mulDivRoundingUp(r, hodlEnd, WAD);
        s = ParLite.settle(_epoch(FEE_BPS), tenure, EpochClose({nav: nav, supply: supply, price: price}));
        assertEq(s.record.navEnd * WAD / s.record.hodlEnd, r, "the helper hit the ratio it was asked for");
        record.append(tenure, s);
        supply += s.feeShares;
    }

    function _beginTenure() internal {
        supply = SUPPLY;
        tenure.begin(_basket());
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
        _close(parity, 0.8e18);
        assertGt(tenure.relativeHighWaterMark, WAD, "the outgoing curator was paid and raised the mark");
        assertEq(tenure.ratioAtOpen, 0.8e18, "then fell 20% behind the basket");

        HodlBasket memory today = HodlBasket({amount0: 3e18, amount1: 7e18, shares: supply});
        tenure.begin(today);

        assertEq(abi.encode(tenure.basket), abi.encode(today), "the new tenure benchmarks today's holdings");
        assertEq(tenure.relativeHighWaterMark, WAD, "from parity: no inherited mark");
        assertEq(tenure.ratioAtOpen, WAD, "and no inherited loss");
        assertEq(record.epochs.length, 2, "the outgoing curator's record stays");
    }

    function test_record_markAdvancesOnlyOnAPaidEpoch() public {
        _beginTenure();

        Settlement memory first = _close(parity, 1.1e18);
        assertEq(first.record.feePaid, 2e18, "10% of 0.10 over parity, on 200 shares");
        assertEq(tenure.relativeHighWaterMark, 1.09e18, "a paid epoch moves the mark to the post-fee ratio");
        assertEq(tenure.ratioAtOpen, 1.09e18, "where the next epoch opens");

        Settlement memory second = _close(parity, 1.06e18);
        assertGt(second.record.alpha, 0, "1.06 still beats HODL");
        assertEq(second.record.feePaid, 0, "but is below the 1.09 mark: no fee");
        assertEq(tenure.relativeHighWaterMark, 1.09e18, "and the mark stays");

        _close(parity, 0.75e18);
        assertEq(tenure.relativeHighWaterMark, 1.09e18, "a losing epoch does not lower it");

        uint256 supplyBefore = supply;
        Settlement memory fourth = _close(parity, 1.15e18);
        assertEq(fourth.record.feePaid, 0.006e18 * supplyBefore / WAD, "the next paid epoch pays only on 1.15 - 1.09");
        assertEq(tenure.relativeHighWaterMark, 1.144e18, "and moves the mark again");
        assertEq(record.epochs.length, 4, "every epoch is on the record");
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

    function test_record_aumCapGrowsWhenTheRatioDoesNotFall() public {
        PayTerms memory pay = _epoch(FEE_BPS).pay;
        _beginTenure();
        assertEq(ParLite.aumCap(pay, record.nonNegativeEpochs), 1_000e18, "a curator with no record starts at base");

        _close(parity, WAD);
        assertEq(ParLite.aumCap(pay, record.nonNegativeEpochs), 1_500e18, "an unchanged ratio counts: one step");

        _close(fourToOne, 0.96e18);
        assertEq(ParLite.aumCap(pay, record.nonNegativeEpochs), 1_500e18, "a falling ratio freezes the cap");

        _close(parity, 0.98e18);
        assertEq(ParLite.aumCap(pay, record.nonNegativeEpochs), 2_000e18, "a rising one resumes it, paid or not");

        EpochRecord memory losing = record.epochs[1];
        assertEq(losing.ratioChange, -0.04e18, "the losing epoch stays on the record");
        assertEq(losing.alpha, -20e18);
    }

    /// @dev Any sequence of epochs at any prices: a fee is paid only on a ratio above the mark the epoch
    /// closed against, never at or below it, and the mark never falls below parity or below itself.
    function testFuzz_record_noFeeEverAtOrBelowTheMark(uint16[8] memory moves, int24[8] memory ticks, uint16 feeBps)
        public
    {
        feeBps = uint16(bound(feeBps, 0, 10_000));
        _beginTenure();
        for (uint256 k; k < moves.length; k++) {
            OraclePrice price = _priceAt(TickMath.getSqrtPriceAtTick(int24(bound(ticks[k], -50_000, 50_000))));
            uint256 r = bound(moves[k], 5_000, 20_000) * 1e14;
            HodlBasket memory b = tenure.basket;
            uint256 hodlEnd = FullMath.mulDivRoundingUp(Valuation.quote(b.amount0, b.amount1, price), supply, b.shares);
            uint256 nav = FullMath.mulDivRoundingUp(r, hodlEnd, WAD);
            uint256 markBefore = tenure.relativeHighWaterMark;

            Settlement memory s =
                ParLite.settle(_epoch(feeBps), tenure, EpochClose({nav: nav, supply: supply, price: price}));
            record.append(tenure, s);
            supply += s.feeShares;

            if (r <= markBefore) {
                assertEq(s.record.feePaid, 0, "no fee at or below the mark");
                assertEq(s.feeShares, 0, "no fee shares");
                assertEq(tenure.relativeHighWaterMark, markBefore, "and the mark stays");
            }
            if (s.record.feePaid > 0) assertGt(r, markBefore, "a fee only on a new high");
            assertGe(tenure.relativeHighWaterMark, markBefore, "the mark never falls");
            assertGe(tenure.relativeHighWaterMark, WAD, "nor below parity");
        }
    }
}
