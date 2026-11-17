// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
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
    TrackRecord,
    TrackRecordLib
} from "../../src/libraries/ParLite.sol";
import {Holdings} from "../../src/libraries/ShareMath.sol";
import {Valuation} from "../../src/libraries/Valuation.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

/// @notice Par-lite pay rules and the track record, with no pool. Unless a test says otherwise every epoch
/// opens on a 100/100 basket over 200 shares at a 10% performance fee.
contract ParLiteUnitTest is Test {
    using TrackRecordLib for TrackRecord;

    uint256 internal constant WAD = 1e18;
    uint256 internal constant SUPPLY = 200e18;
    uint16 internal constant FEE_BPS = 1_000;

    MockOracle internal feed;
    OraclePrice internal parity;
    OraclePrice internal fourToOne;

    TrackRecord internal record;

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
            hodl: HodlBasket({amount0: 100e18, amount1: 100e18, shares: SUPPLY}),
            fees0: 0,
            fees1: 0
        });
    }

    function _settle(OraclePrice price, uint256 nav, uint256 highWaterMark) internal pure returns (Settlement memory) {
        return ParLite.settle(
            _epoch(FEE_BPS), EpochClose({nav: nav, supply: SUPPLY, price: price, highWaterMark: highWaterMark})
        );
    }

    // ---------------------------------------------------------------- settle

    function test_settle_hodlHurdleBindsAboveTheMark() public view {
        Settlement memory s = _settle(fourToOne, 520e18, 1e18);
        assertEq(s.record.hodlEnd, 500e18, "HODL per share is 2.5, well above the 1.0 mark");
        assertEq(s.record.alpha, 20e18);
        assertEq(s.record.feePaid, 2e18, "10% of the 0.10 per share above HODL, not of the 1.6 above the mark");
        assertEq(s.highWaterMark, 2.6e18 - 0.01e18, "the mark moves to post-fee NAV per share");
    }

    function test_settle_markBindsAboveHodl() public view {
        Settlement memory s = _settle(parity, 260e18, 1.2e18);
        assertEq(s.record.feePaid, 2e18, "10% of the 0.10 per share above the 1.2 mark, not of the 0.30 above HODL");
    }

    function test_settle_atTheHurdlePaysNothing() public view {
        Settlement memory s = _settle(parity, 200e18, 1e18);
        assertEq(s.record.alpha, 0);
        assertEq(s.record.feePaid, 0);
        assertEq(s.feeShares, 0);
    }

    function test_settle_drawdownIsBpsBelowTheMark() public view {
        assertEq(_settle(parity, 200e18, 1.25e18).record.drawdown, 2_000, "1.0 is 20% below 1.25");
        assertEq(_settle(parity, 300e18, 1.25e18).record.drawdown, 0, "none above the mark");
    }

    function test_settle_valuesEpochFeesAtTheClosingPrice() public view {
        EpochState memory epoch = _epoch(FEE_BPS);
        epoch.fees0 = 3e18;
        epoch.fees1 = 5e18;
        Settlement memory s =
            ParLite.settle(epoch, EpochClose({nav: 500e18, supply: SUPPLY, price: fourToOne, highWaterMark: 1e18}));
        assertEq(s.record.fees, 17e18, "3 * 4 + 5");
        assertEq(s.record.navEnd, 500e18);
    }

    function test_settle_paysAtTheEpochsOwnRate() public view {
        EpochClose memory close = EpochClose({nav: 220e18, supply: SUPPLY, price: parity, highWaterMark: 1e18});
        assertEq(ParLite.settle(_epoch(1_000), close).record.feePaid, 2e18, "10% of the gain");
        assertEq(ParLite.settle(_epoch(5_000), close).record.feePaid, 10e18, "50% of the same gain");
        assertEq(ParLite.settle(_epoch(0), close).record.feePaid, 0, "a zero rate pays nothing");
        assertEq(ParLite.settle(_epoch(0), close).highWaterMark, 1e18, "and leaves the mark");
    }

    function test_settle_hodlScalesToTheClosingSupply() public view {
        Settlement memory s = ParLite.settle(
            _epoch(FEE_BPS), EpochClose({nav: 400e18, supply: 2 * SUPPLY, price: parity, highWaterMark: 1e18})
        );
        assertEq(s.record.hodlEnd, 400e18, "in-kind deposits doubled supply, so the benchmark doubles");
        assertEq(s.record.alpha, 0);
    }

    function test_settle_fullFeeOverAZeroHurdleMintsNothing() public {
        EpochState memory epoch = _epoch(10_000);
        epoch.hodl = HodlBasket({amount0: 0, amount1: 0, shares: SUPPLY});
        Settlement memory s = ParLite.settle(
            epoch, EpochClose({nav: 1e18, supply: SUPPLY, price: _priceAt(uint160(1 << 96)), highWaterMark: 0})
        );
        assertEq(s.feeShares, 0, "no finite share count is worth the whole vault");
        assertEq(s.record.feePaid, 0, "so nothing is paid");
    }

    function testFuzz_settle_nothingPaidWhileTrailingHodl(uint256 nav, uint256 highWaterMark, uint160 sqrtPriceX96)
        public
    {
        sqrtPriceX96 =
            uint160(bound(sqrtPriceX96, TickMath.getSqrtPriceAtTick(-50_000), TickMath.getSqrtPriceAtTick(50_000)));
        OraclePrice price = _priceAt(sqrtPriceX96);
        uint256 hodlEnd = Valuation.quote(100e18, 100e18, price);
        nav = bound(nav, 0, hodlEnd);
        highWaterMark = bound(highWaterMark, 0, 1e30);

        Settlement memory s = _settle(price, nav, highWaterMark);

        assertLe(s.record.alpha, 0);
        assertEq(s.record.feePaid, 0, "no fee at or below HODL, whatever the mark");
        assertEq(s.feeShares, 0, "no fee shares");
        assertEq(s.highWaterMark, highWaterMark, "the mark stays");
    }

    function testFuzz_settle_feeOnlyAboveBothHurdles(uint256 nav, uint256 highWaterMark, uint160 sqrtPriceX96) public {
        sqrtPriceX96 =
            uint160(bound(sqrtPriceX96, TickMath.getSqrtPriceAtTick(-50_000), TickMath.getSqrtPriceAtTick(50_000)));
        OraclePrice price = _priceAt(sqrtPriceX96);
        nav = bound(nav, 0, 1e30);
        highWaterMark = bound(highWaterMark, 0, 200e18);

        Settlement memory s = _settle(price, nav, highWaterMark);

        uint256 navPerShare = nav * WAD / SUPPLY;
        uint256 hodlPerShare = Valuation.quote(100e18, 100e18, price) * WAD / SUPPLY;
        if (s.feeShares == 0) {
            assertEq(s.record.feePaid, 0, "nothing paid without shares minted");
            assertEq(s.highWaterMark, highWaterMark, "and the mark stays");
        } else {
            assertGt(navPerShare, highWaterMark, "paid only above the mark");
            assertGt(navPerShare, hodlPerShare, "and above HODL per share");
            uint256 hurdle = highWaterMark > hodlPerShare ? highWaterMark : hodlPerShare;
            assertLe(s.record.feePaid, (navPerShare - hurdle) * FEE_BPS / 10_000 * SUPPLY / WAD, "on the excess only");
            assertGt(s.highWaterMark, highWaterMark, "a paid epoch raises the mark");
            assertLe(s.highWaterMark, navPerShare, "to no more than NAV per share");

            // The minted shares are worth no more than the fee, and LPs keep at least the new mark.
            uint256 curatorValue = s.feeShares * nav / (SUPPLY + s.feeShares);
            assertLe(curatorValue, s.record.feePaid, "fee shares are worth no more than the fee");
            assertGe(nav * WAD / (SUPPLY + s.feeShares), s.highWaterMark, "post-mint NAV per share is the mark");
        }
    }

    /// @dev Open an epoch on any holdings at any price, change nothing, close at the same price: alpha is
    /// exactly zero and nobody is paid.
    function testFuzz_settle_untouchedBasketScoresZero(
        uint96 idle0,
        uint96 idle1,
        uint96 liquidity,
        int24 tickLower,
        int24 width,
        int24 priceTick,
        uint256 supply
    ) public {
        tickLower = int24(bound(tickLower, -100_000, 100_000)) / 60 * 60;
        width = int24(bound(width, 1, 500)) * 60;
        supply = bound(supply, 1_001, type(uint128).max);
        OraclePrice price = _priceAt(TickMath.getSqrtPriceAtTick(int24(bound(priceTick, -200_000, 200_000))));
        Holdings memory h = Holdings({
            idle0: idle0, idle1: idle1, liquidity: liquidity, tickLower: tickLower, tickUpper: tickLower + width
        });

        (uint256 amount0, uint256 amount1) = Valuation.amountsAt(h, price);
        EpochState memory epoch = _epoch(FEE_BPS);
        epoch.hodl = HodlBasket({amount0: amount0, amount1: amount1, shares: supply});
        uint256 navPerShare = Valuation.quote(amount0, amount1, price) * WAD / supply;

        Settlement memory s = ParLite.settle(
            epoch, EpochClose({nav: Valuation.nav(h, price), supply: supply, price: price, highWaterMark: navPerShare})
        );

        assertEq(s.record.alpha, 0, "an untouched basket neither beats nor trails itself");
        assertEq(s.record.navEnd, s.record.hodlEnd);
        assertEq(s.feeShares, 0, "and earns nothing");
        assertEq(s.record.drawdown, 0);
    }

    // ---------------------------------------------------------------- the record

    function test_record_markStartsAtTheFirstEpochOnly() public {
        record.open(1.3e18);
        assertEq(record.highWaterMark, 1.3e18, "a first epoch starts the mark at NAV per share");

        record.append(_settle(parity, 200e18, record.highWaterMark));
        record.open(5e18);
        assertEq(record.highWaterMark, 1.3e18, "a curator with a record keeps their mark");
    }

    function test_record_markAdvancesOnlyOnAPaidEpoch() public {
        record.open(1e18);

        record.append(_settle(parity, 220e18, record.highWaterMark));
        assertEq(record.highWaterMark, 1.09e18, "a paid epoch moves the mark to post-fee NAV per share");

        record.append(_settle(parity, 212e18, record.highWaterMark));
        assertEq(record.highWaterMark, 1.09e18, "beating HODL under the mark pays nothing and moves nothing");

        record.append(_settle(parity, 150e18, record.highWaterMark));
        assertEq(record.highWaterMark, 1.09e18, "a losing epoch does not lower it");

        record.append(_settle(parity, 230e18, record.highWaterMark));
        assertEq(record.highWaterMark, 1.15e18 - 0.006e18, "the next paid epoch moves it again");
        assertEq(record.epochs.length, 4, "every epoch is on the record");
    }

    function test_record_aumCapGrowsOnNonNegativeAlphaAndFreezesOnNegative() public {
        PayTerms memory pay = _epoch(FEE_BPS).pay;
        record.open(1e18);
        assertEq(ParLite.aumCap(pay, record.nonNegativeEpochs), 1_000e18, "a curator with no record starts at base");

        record.append(_settle(parity, 200e18, record.highWaterMark));
        assertEq(ParLite.aumCap(pay, record.nonNegativeEpochs), 1_500e18, "alpha == 0 counts: one step");

        record.append(_settle(fourToOne, 480e18, record.highWaterMark));
        assertEq(ParLite.aumCap(pay, record.nonNegativeEpochs), 1_500e18, "a negative epoch freezes the cap");

        record.append(_settle(parity, 205e18, record.highWaterMark));
        assertEq(ParLite.aumCap(pay, record.nonNegativeEpochs), 2_000e18, "and the next positive one resumes it");

        EpochRecord memory losing = record.epochs[1];
        assertEq(losing.alpha, -20e18, "the losing epoch stays on the record");
    }
}
