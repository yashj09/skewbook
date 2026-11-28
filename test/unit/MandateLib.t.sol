// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {Mandate, MandateLib, RebalanceSnapshot, SwapVenue} from "../../src/libraries/MandateLib.sol";
import {OraclePrice, OraclePriceLib} from "../../src/libraries/OraclePrice.sol";
import {ParLite, PayTerms} from "../../src/libraries/ParLite.sol";
import {Holdings} from "../../src/libraries/ShareMath.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

contract MandateLibUnitTest is Test {
    int24 internal constant SPACING = 60;
    uint48 internal constant NOW = 1_700_000_000;
    /// The number of `Mandate` fields `tightens` orders (curator, epochLength, oracleMaxAge and venue excluded).
    uint256 internal constant ORDERED_FIELDS = 13;

    // ---------------------------------------------------------------- fixtures

    function _mandate() internal pure returns (Mandate memory) {
        return Mandate({
            curator: address(0xC0),
            pay: PayTerms({
                perfFeeBps: 2000, aumCapBase: 1_000e18, aumCapStep: 500e18, vestEpochs: 7, settlementGrace: 1 hours
            }),
            epochLength: 1 days,
            rebalanceBudget: 4,
            cooldown: 1 hours,
            maxDeviation: 100,
            intraBlockDelta: 20,
            minWidth: 120,
            maxWidth: 12_000,
            maxLossBps: 50,
            maxSkewBps: 5_000,
            oracleMaxAge: 1 hours,
            venue: SwapVenue({fee: 500, tickSpacing: 10, hooks: IHooks(address(0))})
        });
    }

    /// A snapshot that passes every gate of `_mandate()`.
    function _snapshot() internal pure returns (RebalanceSnapshot memory) {
        return RebalanceSnapshot({
            timestamp: NOW,
            epochEndsAt: NOW + 1 hours,
            lastRebalanceAt: NOW - 1 hours,
            rebalancesThisEpoch: 3,
            spotTick: 30,
            oracleTick: 30,
            truncatedTick: 30,
            blockOpenTick: 30,
            tickLower: -600,
            tickUpper: 600,
            tickSpacing: SPACING,
            swapAmountIn: 1e18,
            activeLiquidity: 1e18
        });
    }

    function validate(Mandate memory m) external pure {
        MandateLib.validate(m, SPACING);
    }

    function validateAt(Mandate memory m, int24 spacing) external pure {
        MandateLib.validate(m, spacing);
    }

    function check(Mandate memory m, RebalanceSnapshot memory s) external pure {
        MandateLib.checkRebalance(m, s);
    }

    function checkSwap(Mandate memory m, uint160 sqrtPriceX96, bool zeroForOne, uint256 amountIn, uint256 amountOut)
        external
    {
        MockOracle feed = new MockOracle(sqrtPriceX96);
        OraclePrice price = OraclePriceLib.read(feed, 1 hours);
        MandateLib.checkSwapLeg(m, price, zeroForOne, amountIn, amountOut);
    }

    function checkSkew(uint16 maxSkewBps, uint256 idle0, uint256 idle1, uint128 liquidity, uint160 sqrtPriceX96)
        external
    {
        MockOracle feed = new MockOracle(sqrtPriceX96);
        OraclePrice price = OraclePriceLib.read(feed, 1 hours);
        Holdings memory h = Holdings({idle0: idle0, idle1: idle1, liquidity: liquidity, tickLower: -600, tickUpper: 600});
        MandateLib.checkSkew(maxSkewBps, h, price);
    }

    // ---------------------------------------------------------------- validate

    function test_validate_acceptsTheDefaultAndItsLimits() public view {
        this.validate(_mandate());

        Mandate memory m = _mandate();
        m.pay.perfFeeBps = 10_000;
        m.maxLossBps = 10_000;
        m.maxSkewBps = 10_000;
        this.validate(m);
        m.maxSkewBps = 0;
        m.minWidth = m.maxWidth;
        m.rebalanceBudget = 1;
        m.oracleMaxAge = 1;
        m.pay.vestEpochs = 1;
        this.validate(m);
        m.pay.vestEpochs = ParLite.MAX_VEST_EPOCHS;
        this.validate(m);
        m.pay.settlementGrace = 1;
        this.validate(m);
        m.pay.settlementGrace = ParLite.MAX_SETTLEMENT_GRACE;
        this.validate(m);
    }

    function test_validate_acceptsASwaplessVenue() public view {
        Mandate memory m = _mandate();
        m.venue = SwapVenue({fee: 0, tickSpacing: 0, hooks: IHooks(address(0))});
        this.validate(m);
    }

    function test_validate_rejects() public {
        Mandate memory m;

        m = _mandate();
        m.curator = address(0);
        _expectInvalid(m, "no curator");

        m = _mandate();
        m.pay.perfFeeBps = 10_001;
        _expectInvalid(m, "a fee over 100%");

        m = _mandate();
        m.pay.vestEpochs = 0;
        _expectInvalid(m, "a fee released at once, which no clawback could reach");

        m = _mandate();
        m.pay.vestEpochs = ParLite.MAX_VEST_EPOCHS + 1;
        _expectInvalid(m, "a vesting term past the escrow's bound");

        m = _mandate();
        m.pay.settlementGrace = 0;
        _expectInvalid(m, "no grace, so no settlement could be on time");

        m = _mandate();
        m.pay.settlementGrace = ParLite.MAX_SETTLEMENT_GRACE + 1;
        _expectInvalid(m, "a grace long enough to pick the closing price from");

        m = _mandate();
        m.epochLength = 0;
        _expectInvalid(m, "an epoch that ends as it opens");

        m = _mandate();
        m.rebalanceBudget = 0;
        _expectInvalid(m, "a zero budget, a second and unlisted pause");

        m = _mandate();
        m.oracleMaxAge = 0;
        _expectInvalid(m, "an oracle age of 0, which bricks deposits and settlement");

        m = _mandate();
        m.minWidth = 0;
        _expectInvalid(m, "a zero minimum width");

        m = _mandate();
        m.minWidth = m.maxWidth + SPACING;
        _expectInvalid(m, "crossed widths");

        m = _mandate();
        m.minWidth = 150;
        _expectInvalid(m, "a minimum width off the pool's tick spacing");

        m = _mandate();
        m.maxWidth = 12_030;
        _expectInvalid(m, "a maximum width off the pool's tick spacing");

        m = _mandate();
        m.maxLossBps = 10_001;
        _expectInvalid(m, "a loss bound over 100%");

        m = _mandate();
        m.maxSkewBps = 10_001;
        _expectInvalid(m, "a skew cap over 100%");

        m = _mandate();
        m.venue.tickSpacing = -10;
        _expectInvalid(m, "a negative venue spacing");

        m = _mandate();
        m.venue.tickSpacing = TickMath.MAX_TICK_SPACING + 1;
        _expectInvalid(m, "a venue spacing over the v4 maximum");

        m = _mandate();
        m.venue.fee = LPFeeLibrary.MAX_LP_FEE + 1;
        _expectInvalid(m, "a static venue fee over 100%");

        m = _mandate();
        m.venue.fee = LPFeeLibrary.DYNAMIC_FEE_FLAG;
        _expectInvalid(m, "a dynamic-fee venue with no hook to set the fee");

        m = _mandate();
        m.venue.hooks = IHooks(address(uint160(1 << 20)));
        _expectInvalid(m, "a venue hook address with no permission bits");

        m = _mandate();
        m.venue.hooks = IHooks(address(uint160(Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG)));
        _expectInvalid(m, "a venue hook that returns a delta it never computes");
    }

    function test_validate_rejectsASpacingBelowOneWithoutPanicking() public {
        vm.expectRevert(MandateLib.InvalidMandate.selector);
        this.validateAt(_mandate(), 0);
        vm.expectRevert(MandateLib.InvalidMandate.selector);
        this.validateAt(_mandate(), -SPACING);
    }

    function _expectInvalid(Mandate memory m, string memory why) internal {
        try this.validate(m) {
            fail(string.concat("validate accepted ", why));
        } catch (bytes memory reason) {
            assertEq(reason, abi.encodeWithSelector(MandateLib.InvalidMandate.selector), why);
        }
    }

    // ---------------------------------------------------------------- tightens

    function test_tightens_acceptsEqual() public pure {
        assertTrue(MandateLib.tightens(_mandate(), _mandate()));
    }

    function test_tightens_acceptsEachStricterField() public pure {
        for (uint256 field; field < ORDERED_FIELDS; field++) {
            Mandate memory next = _move(_mandate(), field, true);
            assertTrue(MandateLib.tightens(_mandate(), next), string.concat("stricter field ", vm.toString(field)));
        }
    }

    function test_tightens_rejectsEachLooserField() public pure {
        for (uint256 field; field < ORDERED_FIELDS; field++) {
            Mandate memory next = _move(_mandate(), field, false);
            assertFalse(MandateLib.tightens(_mandate(), next), string.concat("looser field ", vm.toString(field)));
        }
    }

    function test_tightens_rejectsALooseningHiddenAmongTightenings() public pure {
        Mandate memory next = _mandate();
        for (uint256 field = 1; field < ORDERED_FIELDS; field++) {
            next = _move(next, field, true);
        }
        next = _move(next, 0, false);
        assertFalse(MandateLib.tightens(_mandate(), next), "twelve tightenings do not buy one loosening");
    }

    function test_tightens_skewZeroMeansUncapped() public pure {
        Mandate memory uncapped = _mandate();
        uncapped.maxSkewBps = 0;
        Mandate memory capped = _mandate();
        capped.maxSkewBps = 5_000;

        assertTrue(MandateLib.tightens(uncapped, uncapped), "disabled stays disabled");
        assertTrue(MandateLib.tightens(uncapped, capped), "enabling a skew cap tightens");
        assertFalse(MandateLib.tightens(capped, uncapped), "disabling a skew cap loosens");
    }

    function test_tightens_rejectsAnyChangeToTheFixedFields() public pure {
        Mandate memory current = _mandate();
        Mandate memory next;

        next = _mandate();
        next.curator = address(0xBAD);
        assertFalse(MandateLib.tightens(current, next), "a new curator");

        next = _mandate();
        next.epochLength = current.epochLength + 1;
        assertFalse(MandateLib.tightens(current, next), "a longer epoch");
        next.epochLength = current.epochLength - 1;
        assertFalse(MandateLib.tightens(current, next), "a shorter epoch");

        next = _mandate();
        next.oracleMaxAge = current.oracleMaxAge - 1;
        assertFalse(MandateLib.tightens(current, next), "a shorter oracle age: it would gate deposits and settlement");
        next.oracleMaxAge = current.oracleMaxAge + 1;
        assertFalse(MandateLib.tightens(current, next), "a longer oracle age");

        next = _mandate();
        next.venue.fee = 3000;
        assertFalse(MandateLib.tightens(current, next), "a venue at another fee");

        next = _mandate();
        next.venue.tickSpacing = 60;
        assertFalse(MandateLib.tightens(current, next), "a venue at another spacing");

        next = _mandate();
        next.venue.hooks = IHooks(address(uint160(Hooks.BEFORE_SWAP_FLAG)));
        assertFalse(MandateLib.tightens(current, next), "a venue with hooks of someone's choosing");
    }

    function test_tightens_acceptsDroppingTheSwapLeg() public pure {
        Mandate memory next = _mandate();
        next.venue = SwapVenue({fee: 0, tickSpacing: 0, hooks: IHooks(address(0))});
        assertTrue(MandateLib.tightens(_mandate(), next), "no venue at all is stricter than any venue");
        assertFalse(MandateLib.tightens(next, _mandate()), "and adding one back is not");
    }

    /// @dev Moves one ordered field one unit stricter or looser.
    function _move(Mandate memory m, uint256 field, bool stricter) internal pure returns (Mandate memory) {
        int8 d = stricter ? int8(-1) : int8(1);
        if (field == 0) m.maxLossBps = uint16(int16(m.maxLossBps) + d);
        else if (field == 1) m.pay.perfFeeBps = uint16(int16(m.pay.perfFeeBps) + d);
        else if (field == 2) m.pay.aumCapBase = stricter ? m.pay.aumCapBase - 1 : m.pay.aumCapBase + 1;
        else if (field == 3) m.pay.aumCapStep = stricter ? m.pay.aumCapStep - 1 : m.pay.aumCapStep + 1;
        else if (field == 4) m.rebalanceBudget = uint16(int16(m.rebalanceBudget) + d);
        else if (field == 5) m.maxDeviation = uint24(int24(m.maxDeviation) + d);
        else if (field == 6) m.intraBlockDelta = uint24(int24(m.intraBlockDelta) + d);
        else if (field == 7) m.maxWidth = m.maxWidth + d * SPACING;
        else if (field == 8) m.cooldown = stricter ? m.cooldown + 1 : m.cooldown - 1;
        else if (field == 9) m.minWidth = m.minWidth - d * SPACING;
        else if (field == 10) m.pay.vestEpochs = stricter ? m.pay.vestEpochs + 1 : m.pay.vestEpochs - 1;
        else if (field == 11) m.pay.settlementGrace = stricter ? m.pay.settlementGrace - 1 : m.pay.settlementGrace + 1;
        else if (field == 12) m.maxSkewBps = uint16(int16(m.maxSkewBps) + d);
        return m;
    }

    // ---------------------------------------------------------------- checkRebalance

    function test_checkRebalance_passesAtEveryBoundary() public view {
        RebalanceSnapshot memory s = _snapshot();
        s.oracleTick = s.spotTick + 100;
        s.truncatedTick = s.spotTick - 100;
        s.blockOpenTick = s.spotTick + 20;
        s.tickLower = -60;
        s.tickUpper = 60;
        this.check(_mandate(), s);
    }

    function test_checkRebalance_firstRebalanceHasNoCooldown() public view {
        RebalanceSnapshot memory s = _snapshot();
        s.lastRebalanceAt = 0;
        s.timestamp = 1;
        this.check(_mandate(), s);
    }

    function test_checkRebalance_epochOverdue() public {
        RebalanceSnapshot memory s = _snapshot();
        s.epochEndsAt = s.timestamp + 1;
        this.check(_mandate(), s);

        s.epochEndsAt = s.timestamp;
        vm.expectRevert(abi.encodeWithSelector(MandateLib.EpochOverdue.selector, s.timestamp));
        this.check(_mandate(), s);

        s.epochEndsAt = 0;
        vm.expectRevert(abi.encodeWithSelector(MandateLib.EpochOverdue.selector, uint48(0)));
        this.check(_mandate(), s);
    }

    function test_checkRebalance_cooldown() public {
        RebalanceSnapshot memory s = _snapshot();
        s.timestamp = s.lastRebalanceAt + 1 hours;
        this.check(_mandate(), s);

        s.timestamp -= 1;
        vm.expectRevert(abi.encodeWithSelector(MandateLib.Cooldown.selector, s.lastRebalanceAt + 1 hours));
        this.check(_mandate(), s);
    }

    function test_checkRebalance_budget() public {
        RebalanceSnapshot memory s = _snapshot();
        s.rebalancesThisEpoch = 3;
        this.check(_mandate(), s);

        s.rebalancesThisEpoch = 4;
        vm.expectRevert(abi.encodeWithSelector(MandateLib.Budget.selector, uint16(4), uint16(4)));
        this.check(_mandate(), s);
    }

    function test_checkRebalance_oracleDeviation() public {
        RebalanceSnapshot memory s = _snapshot();
        s.oracleTick = s.spotTick - 100;
        this.check(_mandate(), s);

        s.oracleTick = s.spotTick - 101;
        vm.expectRevert(abi.encodeWithSelector(MandateLib.OracleDeviation.selector, s.spotTick, s.oracleTick, 100));
        this.check(_mandate(), s);

        s.oracleTick = s.spotTick + 101;
        vm.expectRevert(abi.encodeWithSelector(MandateLib.OracleDeviation.selector, s.spotTick, s.oracleTick, 100));
        this.check(_mandate(), s);
    }

    function test_checkRebalance_truncatedTickDeviation() public {
        RebalanceSnapshot memory s = _snapshot();
        s.truncatedTick = s.spotTick + 100;
        this.check(_mandate(), s);

        s.truncatedTick = s.spotTick + 101;
        vm.expectRevert(abi.encodeWithSelector(MandateLib.OracleDeviation.selector, s.spotTick, s.truncatedTick, 100));
        this.check(_mandate(), s);
    }

    function test_checkRebalance_externalFeedIsCheckedBeforeTheTruncatedTick() public {
        RebalanceSnapshot memory s = _snapshot();
        s.oracleTick = s.spotTick + 500;
        s.truncatedTick = s.spotTick - 500;
        vm.expectRevert(abi.encodeWithSelector(MandateLib.OracleDeviation.selector, s.spotTick, s.oracleTick, 100));
        this.check(_mandate(), s);
    }

    function test_checkRebalance_intraBlockMove() public {
        RebalanceSnapshot memory s = _snapshot();
        s.blockOpenTick = s.spotTick - 20;
        this.check(_mandate(), s);

        s.blockOpenTick = s.spotTick - 21;
        vm.expectRevert(abi.encodeWithSelector(MandateLib.IntraBlockMove.selector, s.spotTick, s.blockOpenTick, 20));
        this.check(_mandate(), s);
    }

    /// @dev With nothing in range at spot, swaps are free and the trail does not follow them, so only the feed
    /// binds: a stale truncated tick or a same-block move does not stop the rebalance.
    function test_checkRebalance_withNoLiquidityAtSpotOnlyTheFeedBinds() public {
        RebalanceSnapshot memory s = _snapshot();
        s.activeLiquidity = 0;
        s.truncatedTick = s.spotTick + 5_000;
        s.blockOpenTick = s.spotTick - 5_000;
        this.check(_mandate(), s);

        s.oracleTick = s.spotTick + 101;
        vm.expectRevert(abi.encodeWithSelector(MandateLib.OracleDeviation.selector, s.spotTick, s.oracleTick, 100));
        this.check(_mandate(), s);
    }

    function test_checkRebalance_withLiquidityAtSpotEveryPriceGateBinds() public {
        RebalanceSnapshot memory s = _snapshot();
        s.activeLiquidity = 1;
        s.truncatedTick = s.spotTick + 101;
        vm.expectRevert(abi.encodeWithSelector(MandateLib.OracleDeviation.selector, s.spotTick, s.truncatedTick, 100));
        this.check(_mandate(), s);

        s = _snapshot();
        s.activeLiquidity = 1;
        s.blockOpenTick = s.spotTick + 21;
        vm.expectRevert(abi.encodeWithSelector(MandateLib.IntraBlockMove.selector, s.spotTick, s.blockOpenTick, 20));
        this.check(_mandate(), s);
    }

    function test_checkRebalance_width() public {
        RebalanceSnapshot memory s = _snapshot();
        (s.tickLower, s.tickUpper) = (-60, 60);
        this.check(_mandate(), s);
        (s.tickLower, s.tickUpper) = (-6_000, 6_000);
        this.check(_mandate(), s);

        (s.tickLower, s.tickUpper) = (-60, 59);
        vm.expectRevert(abi.encodeWithSelector(MandateLib.Width.selector, int24(119), int24(120), int24(12_000)));
        this.check(_mandate(), s);

        (s.tickLower, s.tickUpper) = (-6_000, 6_001);
        vm.expectRevert(abi.encodeWithSelector(MandateLib.Width.selector, int24(12_001), int24(120), int24(12_000)));
        this.check(_mandate(), s);

        (s.tickLower, s.tickUpper) = (600, -600);
        vm.expectPartialRevert(MandateLib.Width.selector);
        this.check(_mandate(), s);
    }

    function test_checkRebalance_misalignedRange() public {
        RebalanceSnapshot memory s = _snapshot();
        (s.tickLower, s.tickUpper) = (-599, 601);
        vm.expectRevert(abi.encodeWithSelector(MandateLib.MisalignedRange.selector, int24(-599), int24(601)));
        this.check(_mandate(), s);
    }

    function test_checkRebalance_swaplessMandateRefusesASwapLegBeforeTheTrade() public {
        Mandate memory m = _mandate();
        m.venue = SwapVenue({fee: 0, tickSpacing: 0, hooks: IHooks(address(0))});
        RebalanceSnapshot memory s = _snapshot();
        vm.expectRevert(MandateLib.SwapLegNotAllowed.selector);
        this.check(m, s);

        s.swapAmountIn = 0;
        this.check(m, s);
    }

    function test_checkRebalance_reportsTheFirstBrokenRuleInOrder() public {
        RebalanceSnapshot memory s = _snapshot();
        s.epochEndsAt = 0;
        s.timestamp = s.lastRebalanceAt;
        s.rebalancesThisEpoch = 9;
        s.oracleTick = 5_000;
        s.blockOpenTick = -5_000;
        (s.tickLower, s.tickUpper) = (1, 2);

        vm.expectPartialRevert(MandateLib.EpochOverdue.selector);
        this.check(_mandate(), s);

        s.epochEndsAt = NOW + 1 hours;
        vm.expectPartialRevert(MandateLib.Cooldown.selector);
        this.check(_mandate(), s);

        s.timestamp = NOW;
        vm.expectPartialRevert(MandateLib.Budget.selector);
        this.check(_mandate(), s);

        s.rebalancesThisEpoch = 0;
        vm.expectPartialRevert(MandateLib.OracleDeviation.selector);
        this.check(_mandate(), s);

        s.oracleTick = s.spotTick;
        vm.expectPartialRevert(MandateLib.IntraBlockMove.selector);
        this.check(_mandate(), s);

        s.blockOpenTick = s.spotTick;
        vm.expectPartialRevert(MandateLib.Width.selector);
        this.check(_mandate(), s);

        (s.tickLower, s.tickUpper) = (-599, 601);
        vm.expectPartialRevert(MandateLib.MisalignedRange.selector);
        this.check(_mandate(), s);

        Mandate memory swapless = _mandate();
        swapless.venue = SwapVenue({fee: 0, tickSpacing: 0, hooks: IHooks(address(0))});
        (s.tickLower, s.tickUpper) = (-600, 600);
        vm.expectRevert(MandateLib.SwapLegNotAllowed.selector);
        this.check(swapless, s);
    }

    // ---------------------------------------------------------------- checkSwapLeg

    /// sqrtPriceX96 of 2 * 2^96: 4 currency1 per currency0, so values come out exact.
    uint160 internal constant FOUR_TO_ONE = uint160(2 << 96);

    function test_checkSwapLeg_sellingCurrency0() public {
        this.checkSwap(_mandate(), FOUR_TO_ONE, true, 1e18, 3.98e18);

        vm.expectRevert(abi.encodeWithSelector(MandateLib.MaxLoss.selector, 4e18, 3.98e18 - 1, uint16(50)));
        this.checkSwap(_mandate(), FOUR_TO_ONE, true, 1e18, 3.98e18 - 1);
    }

    function test_checkSwapLeg_buyingCurrency0() public {
        this.checkSwap(_mandate(), FOUR_TO_ONE, false, 4e18, 0.995e18);

        vm.expectRevert(abi.encodeWithSelector(MandateLib.MaxLoss.selector, 4e18, 3.98e18 - 4, uint16(50)));
        this.checkSwap(_mandate(), FOUR_TO_ONE, false, 4e18, 0.995e18 - 1);
    }

    function test_checkSwapLeg_zeroLossBoundAcceptsOnlyFullValue() public {
        Mandate memory m = _mandate();
        m.maxLossBps = 0;
        this.checkSwap(m, FOUR_TO_ONE, true, 1e18, 4e18);
        vm.expectPartialRevert(MandateLib.MaxLoss.selector);
        this.checkSwap(m, FOUR_TO_ONE, true, 1e18, 4e18 - 1);
    }

    function test_checkSwapLeg_swaplessMandateRefusesAnySwap() public {
        Mandate memory m = _mandate();
        m.venue = SwapVenue({fee: 0, tickSpacing: 0, hooks: IHooks(address(0))});
        vm.expectRevert(MandateLib.SwapLegNotAllowed.selector);
        this.checkSwap(m, FOUR_TO_ONE, true, 1e18, 4e18);
    }

    // ---------------------------------------------------------------- checkSkew

    function test_checkSkew_disabledWhenZero() public {
        this.checkSkew(0, 100e18, 0, 0, FOUR_TO_ONE);
    }

    function test_checkSkew_passesUpToBoundAndRevertsPast() public {
        // idle0 = 1e18 (4e18 at FOUR_TO_ONE), idle1 = 1e18 -> nav = 5e18, diff = 3e18 (6000 bps).
        this.checkSkew(6_000, 1e18, 1e18, 0, FOUR_TO_ONE);

        vm.expectRevert(abi.encodeWithSelector(MandateLib.SkewExceeded.selector, 4e18, 1e18, uint16(5_999)));
        this.checkSkew(5_999, 1e18, 1e18, 0, FOUR_TO_ONE);
    }

    function test_checkSkew_handlesZeroIdleAndBalancesAgainstNav() public {
        this.checkSkew(1, 0, 0, 0, FOUR_TO_ONE);
        // Position adds NAV so 1e18 of dust idle1 stays under 500 bps of NAV.
        this.checkSkew(500, 0, 1e18, 1_000e18, FOUR_TO_ONE);
    }
}
