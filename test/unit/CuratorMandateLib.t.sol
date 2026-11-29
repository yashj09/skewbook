// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {CurveParams} from "../../src/libraries/ASMath.sol";
import {CuratorMandateLib} from "../../src/libraries/CuratorMandateLib.sol";
import {ISkewBook} from "../../src/interfaces/ISkewBook.sol";

contract CuratorMandateLibTest is Test {
    ISkewBook.CuratorMandate internal mandate;
    CurveParams internal baseline;

    function setUp() public {
        mandate = ISkewBook.CuratorMandate({
            gammaMinBps: 500,
            gammaMaxBps: 15_000,
            baseSpreadMinBps: 5,
            baseSpreadMaxBps: 80,
            kappaMinBps: 2,
            kappaMaxBps: 50,
            targetSkewMinBps: -1_000,
            targetSkewMaxBps: 1_000,
            maxShiftCapBps: 300,
            maxSwapFractionCapBps: 2_500,
            oracleMaxAge: 120
        });
        baseline = CurveParams({
            gammaBps: 2_500,
            baseSpreadBps: 15,
            kappaBps: 10,
            targetSkewBps: 0,
            maxShiftBps: 150,
            maxSwapFractionBps: 2_000
        });
    }

    function test_validate_and_checkParams_happyPath() public view {
        CuratorMandateLib.validate(mandate);
        CuratorMandateLib.checkParams(mandate, baseline);
    }

    function test_validate_rejectsInvertedBoundsAndZeroSpread() public {
        ISkewBook.CuratorMandate memory bad = mandate;
        bad.gammaMinBps = 20_000;
        vm.expectRevert(CuratorMandateLib.InvalidMandateBounds.selector);
        this.callValidate(bad);

        bad = mandate;
        bad.baseSpreadMinBps = 0;
        vm.expectRevert(CuratorMandateLib.InvalidMandateBounds.selector);
        this.callValidate(bad);

        bad = mandate;
        bad.oracleMaxAge = 2;
        vm.expectRevert(CuratorMandateLib.InvalidMandateBounds.selector);
        this.callValidate(bad);
    }

    function test_checkParams_revertsPerFieldOutsideMandate() public {
        CurveParams memory p = baseline;
        p.gammaBps = 20_000;
        vm.expectRevert(
            abi.encodeWithSelector(
                CuratorMandateLib.GammaOutOfBounds.selector, p.gammaBps, mandate.gammaMinBps, mandate.gammaMaxBps
            )
        );
        this.callCheckParams(mandate, p);

        p = baseline;
        p.baseSpreadBps = 100;
        vm.expectRevert(
            abi.encodeWithSelector(
                CuratorMandateLib.BaseSpreadOutOfBounds.selector,
                p.baseSpreadBps,
                mandate.baseSpreadMinBps,
                mandate.baseSpreadMaxBps
            )
        );
        this.callCheckParams(mandate, p);

        p = baseline;
        p.maxSwapFractionBps = 3_000;
        vm.expectRevert(
            abi.encodeWithSelector(
                CuratorMandateLib.SwapFractionExceedsCap.selector,
                p.maxSwapFractionBps,
                mandate.maxSwapFractionCapBps
            )
        );
        this.callCheckParams(mandate, p);
    }

    function test_tightens_and_enforceDefensiveStep() public {
        ISkewBook.CuratorMandate memory narrower = mandate;
        narrower.gammaMaxBps = 10_000;
        narrower.maxSwapFractionCapBps = 1_500;
        assertTrue(CuratorMandateLib.tightens(mandate, narrower));

        narrower.gammaMaxBps = 18_000;
        assertFalse(CuratorMandateLib.tightens(mandate, narrower));

        CurveParams memory defense = baseline;
        defense.gammaBps = 5_000;
        defense.baseSpreadBps = 40;
        defense.maxSwapFractionBps = 1_000;
        CuratorMandateLib.enforceDefensiveStep(mandate, baseline, defense);

        defense.baseSpreadBps = 10; // looser spread -> rejected
        vm.expectRevert(CuratorMandateLib.NotStrictlyDefensive.selector);
        this.callEnforceDefense(mandate, baseline, defense);
    }

    function callValidate(ISkewBook.CuratorMandate memory m) external pure {
        CuratorMandateLib.validate(m);
    }

    function callCheckParams(ISkewBook.CuratorMandate memory m, CurveParams memory p) external pure {
        CuratorMandateLib.checkParams(m, p);
    }

    function callEnforceDefense(
        ISkewBook.CuratorMandate memory m,
        CurveParams memory prev,
        CurveParams memory next
    ) external pure {
        CuratorMandateLib.enforceDefensiveStep(m, prev, next);
    }
}
