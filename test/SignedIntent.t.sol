// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ISkewBook} from "../src/interfaces/ISkewBook.sol";
import {CurveParams} from "../src/libraries/ASMath.sol";
import {CuratorMandateLib} from "../src/libraries/CuratorMandateLib.sol";
import {SkewBookFixture} from "./utils/SkewBookFixture.sol";

contract SignedIntentTest is SkewBookFixture {
    function setUp() public {
        _setupSkewBookFixture();
    }

    function test_tuneWithIntent_acceptsRelayerSubmissionAndRejectsReplay() public {
        ISkewBook.TuneIntent memory intent = ISkewBook.TuneIntent({
            params: CurveParams({
                gammaBps: 9_200,
                baseSpreadBps: 25,
                kappaBps: 20,
                targetSkewBps: 100,
                maxShiftBps: 220,
                maxSwapFractionBps: 1_500
            }),
            nonce: 42,
            deadline: block.timestamp + 120
        });

        bytes memory sig = _signTuneIntent(curatorPk, intent);
        address relayer = makeAddr("relayer");

        vm.prank(relayer);
        hook.tuneWithIntent(intent, sig);

        assertTrue(hook.isNonceUsed(curator, 42));
        assertEq(hook.curveParams().gammaBps, 9_200);
        assertEq(hook.curveParams().targetSkewBps, 100);

        // Replaying the exact signed intent reverts InvalidNonce(42).
        vm.prank(relayer);
        vm.expectRevert(abi.encodeWithSelector(ISkewBook.InvalidNonce.selector, 42));
        hook.tuneWithIntent(intent, sig);
    }

    function test_tuneWithIntent_rejectsExpiredTamperedAndStrangerSignatures() public {
        ISkewBook.TuneIntent memory intent = ISkewBook.TuneIntent({
            params: defaultParams,
            nonce: 7,
            deadline: block.timestamp + 30
        });
        bytes memory validSig = _signTuneIntent(curatorPk, intent);

        // Tampered parameter -> invalid signature.
        ISkewBook.TuneIntent memory tampered = intent;
        tampered.params.gammaBps += 1;
        vm.expectRevert(ISkewBook.InvalidSignature.selector);
        hook.tuneWithIntent(tampered, validSig);

        // Unauthorized signer -> invalid signature.
        bytes memory badSignerSig = _signTuneIntent(traderPk, intent);
        vm.expectRevert(ISkewBook.InvalidSignature.selector);
        hook.tuneWithIntent(intent, badSignerSig);

        // Past deadline -> ExpiredIntent.
        vm.warp(intent.deadline + 1);
        vm.expectRevert(abi.encodeWithSelector(ISkewBook.ExpiredIntent.selector, intent.deadline));
        hook.tuneWithIntent(intent, validSig);
    }

    function test_invalidateNonce_cancelsPreSignedIntent_andStillEnforcesMandate() public {
        ISkewBook.TuneIntent memory intent = ISkewBook.TuneIntent({
            params: defaultParams,
            nonce: 99,
            deadline: block.timestamp + 300
        });
        bytes memory sig = _signTuneIntent(curatorPk, intent);

        vm.prank(curator);
        hook.invalidateNonce(99);
        assertTrue(hook.isNonceUsed(curator, 99));

        vm.expectRevert(abi.encodeWithSelector(ISkewBook.InvalidNonce.selector, 99));
        hook.tuneWithIntent(intent, sig);

        // Even validly signed curator intent cannot exceed CuratorMandate bounds!
        ISkewBook.TuneIntent memory overMandate = ISkewBook.TuneIntent({
            params: CurveParams({
                gammaBps: defaultMandate.gammaMaxBps + 500,
                baseSpreadBps: 15,
                kappaBps: 10,
                targetSkewBps: 0,
                maxShiftBps: 150,
                maxSwapFractionBps: 2_000
            }),
            nonce: 100,
            deadline: block.timestamp + 300
        });
        bytes memory sigOver = _signTuneIntent(curatorPk, overMandate);
        vm.expectRevert(
            abi.encodeWithSelector(
                CuratorMandateLib.GammaOutOfBounds.selector,
                overMandate.params.gammaBps,
                defaultMandate.gammaMinBps,
                defaultMandate.gammaMaxBps
            )
        );
        hook.tuneWithIntent(overMandate, sigOver);
    }
}
