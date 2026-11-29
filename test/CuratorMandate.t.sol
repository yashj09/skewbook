// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {SkewBook} from "../src/SkewBook.sol";
import {ISkewBook} from "../src/interfaces/ISkewBook.sol";
import {CurveParams} from "../src/libraries/ASMath.sol";
import {CuratorMandateLib} from "../src/libraries/CuratorMandateLib.sol";
import {SkewBookFixture} from "./utils/SkewBookFixture.sol";

contract CuratorMandateTest is SkewBookFixture {
    function setUp() public {
        _setupSkewBookFixture();
    }

    function test_curatorCanTuneWithinMandate_andRevertsOutsideBounds() public {
        CurveParams memory tuned = CurveParams({
            gammaBps: 10_000,
            baseSpreadBps: 35,
            kappaBps: 25,
            targetSkewBps: -250,
            maxShiftBps: 250,
            maxSwapFractionBps: 1_500
        });

        vm.prank(curator);
        hook.tune(tuned);
        assertEq(hook.curveParams().gammaBps, 10_000);
        assertEq(hook.curveParams().targetSkewBps, -250);

        CurveParams memory breach = tuned;
        breach.gammaBps = defaultMandate.gammaMaxBps + 1;
        vm.prank(curator);
        vm.expectRevert(
            abi.encodeWithSelector(
                CuratorMandateLib.GammaOutOfBounds.selector,
                breach.gammaBps,
                defaultMandate.gammaMinBps,
                defaultMandate.gammaMaxBps
            )
        );
        hook.tune(breach);

        address stranger = makeAddr("stranger");
        vm.prank(stranger);
        vm.expectRevert(ISkewBook.Unauthorized.selector);
        hook.tune(tuned);
    }

    function test_wideningMandateRequiresTimelock_whileTighteningIsImmediate() public {
        ISkewBook.CuratorMandate memory widened = defaultMandate;
        widened.gammaMaxBps = 25_000;

        vm.prank(admin);
        hook.proposeMandate(widened);
        uint48 eta = hook.pendingProposal().executeAfter;
        assertEq(eta, uint48(block.timestamp) + hook.MANDATE_TIMELOCK());

        // 1 second early -> reverts.
        vm.warp(eta - 1);
        vm.prank(admin);
        vm.expectRevert(abi.encodeWithSelector(ISkewBook.TimelockActive.selector, eta));
        hook.executeMandate();

        // At eta -> succeeds!
        vm.warp(eta);
        vm.prank(admin);
        hook.executeMandate();
        assertEq(hook.mandate().gammaMaxBps, 25_000);

        // Strictly tightening proposal sets eta == block.timestamp (immediate).
        ISkewBook.CuratorMandate memory stricter = widened;
        stricter.gammaMaxBps = 15_000;
        vm.prank(admin);
        hook.proposeMandate(stricter);
        assertEq(hook.pendingProposal().executeAfter, uint48(vm.getBlockTimestamp()));

        vm.prank(admin);
        hook.executeMandate();
        assertEq(hook.mandate().gammaMaxBps, 15_000);
    }

    function test_cancelMandate_and_guardianAsymmetricDefense() public {
        ISkewBook.CuratorMandate memory widened = defaultMandate;
        widened.maxSwapFractionCapBps = 4_000;
        vm.prank(admin);
        hook.proposeMandate(widened);

        vm.prank(admin);
        hook.cancelMandate();
        vm.prank(admin);
        vm.expectRevert(ISkewBook.NoPendingProposal.selector);
        hook.executeMandate();

        // Guardian can pause(true) and pause swaps/deposits, but CANNOT unpause!
        vm.prank(guardian);
        hook.pause(true);
        assertTrue(hook.paused());

        vm.prank(trader);
        vm.expectRevert(); // wrapped FailedHookCall on PoolManager
        router.swap(
            poolKey,
            _defaultSwapParams(true, -1e18),
            0,
            block.timestamp + 60
        );

        vm.prank(guardian);
        vm.expectRevert(ISkewBook.Unauthorized.selector);
        hook.pause(false);

        vm.prank(admin);
        hook.pause(false);
        assertFalse(hook.paused());

        // Guardian tighten-only defense: can widen spread & reduce maxSwapFraction, cannot loosen!
        CurveParams memory defensive = defaultParams;
        defensive.gammaBps = 8_000;
        defensive.baseSpreadBps = 60;
        defensive.maxSwapFractionBps = 500;
        vm.prank(guardian);
        hook.tighten(defensive);
        assertEq(hook.curveParams().baseSpreadBps, 60);

        CurveParams memory looser = defensive;
        looser.baseSpreadBps = 20;
        vm.prank(guardian);
        vm.expectRevert(CuratorMandateLib.NotStrictlyDefensive.selector);
        hook.tighten(looser);
    }

    function test_roleRotation_revokesOldCuratorAndGuardian() public {
        address newCurator = makeAddr("newCurator");
        address newGuardian = makeAddr("newGuardian");

        vm.prank(admin);
        hook.setCurator(newCurator);
        vm.prank(admin);
        hook.setGuardian(newGuardian);

        vm.prank(curator);
        vm.expectRevert(ISkewBook.Unauthorized.selector);
        hook.tune(defaultParams);

        vm.prank(guardian);
        vm.expectRevert(ISkewBook.Unauthorized.selector);
        hook.pause(true);

        vm.prank(newGuardian);
        hook.pause(true);
        assertTrue(hook.paused());
    }

    function _defaultSwapParams(bool zeroForOne, int256 amountSpecified)
        private
        pure
        returns (SwapParams memory)
    {
        return SwapParams({
            zeroForOne: zeroForOne,
            amountSpecified: amountSpecified,
            sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
        });
    }
}
