// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

import {ICharter, RebalanceIntent, SwapLeg} from "../src/interfaces/ICharter.sol";
import {Mandate, MandateLib} from "../src/libraries/MandateLib.sol";
import {Holdings} from "../src/libraries/ShareMath.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice EIP-712 curator-signed rebalance intents relayed by any caller under all mandate rules.
contract SignedIntentTest is CharterFixture {
    bytes32 internal constant INTENT_TYPEHASH = keccak256(
        "RebalanceIntent(int24 tickLower,int24 tickUpper,bool zeroForOne,uint128 amountIn,uint256 nonce,uint48 deadline)"
    );

    address internal curatorSigner;
    uint256 internal curatorKey;
    address internal strangerSigner;
    uint256 internal strangerKey;

    function setUp() public override {
        super.setUp();
        (curatorSigner, curatorKey) = makeAddrAndKey("curatorSigner");
        (strangerSigner, strangerKey) = makeAddrAndKey("strangerSigner");

        Mandate memory m = _defaultMandate();
        m.curator = curatorSigner;
        charter = _deployCharter(m, 0x7701);
        charterKey = charter.poolKey();
        _approveCharter(alice);
    }

    function _signIntent(RebalanceIntent memory intent, uint256 key) internal view returns (bytes memory) {
        return _signForDomain(charter.DOMAIN_SEPARATOR(), intent, key);
    }

    function _signForDomain(bytes32 domainSeparator, RebalanceIntent memory intent, uint256 key)
        internal
        pure
        returns (bytes memory)
    {
        bytes32 structHash = keccak256(
            abi.encode(
                INTENT_TYPEHASH,
                intent.tickLower,
                intent.tickUpper,
                intent.zeroForOne,
                intent.amountIn,
                intent.nonce,
                intent.deadline
            )
        );
        bytes32 digest = MessageHashUtils.toTypedDataHash(domainSeparator, structHash);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(key, digest);
        return abi.encodePacked(r, s, v);
    }

    function _defaultIntent(int24 tickLower, int24 tickUpper) internal view returns (RebalanceIntent memory) {
        return RebalanceIntent({
            tickLower: tickLower,
            tickUpper: tickUpper,
            zeroForOne: false,
            amountIn: 0,
            nonce: charter.nonces(curatorSigner),
            deadline: uint48(block.timestamp + 10 minutes)
        });
    }

    function test_intent_validSignatureRelayedByStrangerRebalances() public {
        _fundVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        RebalanceIntent memory intent = _defaultIntent(tickLower, tickUpper);
        bytes memory sig = _signIntent(intent, curatorKey);

        vm.expectEmit(true, true, false, true, address(charter));
        emit ICharter.RebalancedWithIntent(curatorSigner, stranger, 0);
        vm.prank(stranger);
        charter.rebalanceWithIntent(intent, sig);

        Holdings memory h = charter.holdings();
        assertEq(h.tickLower, tickLower, "tickLower moved by intent");
        assertEq(h.tickUpper, tickUpper, "tickUpper moved by intent");
        assertEq(charter.epoch().rebalances, 1, "rebalance budget spent");
        assertEq(charter.nonces(curatorSigner), 1, "nonce incremented");
    }

    function test_intent_rebalanceWithSwapLegViaRelayer() public {
        _fundVault();
        RebalanceIntent memory initialIntent = _defaultIntent(-600, 600);
        bytes memory initialSig = _signIntent(initialIntent, curatorKey);
        vm.prank(stranger);
        charter.rebalanceWithIntent(initialIntent, initialSig);

        _afterCooldown();
        RebalanceIntent memory intent = RebalanceIntent({
            tickLower: -300,
            tickUpper: 300,
            zeroForOne: true,
            amountIn: 0.05e18,
            nonce: 1,
            deadline: uint48(block.timestamp + 10 minutes)
        });
        bytes memory sig = _signIntent(intent, curatorKey);

        vm.prank(stranger);
        charter.rebalanceWithIntent(intent, sig);
        assertEq(charter.epoch().rebalances, 2);
        assertEq(charter.nonces(curatorSigner), 2);
    }

    function test_intent_wrongSignerRevertsInvalidSigner() public {
        _fundVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        RebalanceIntent memory intent = _defaultIntent(tickLower, tickUpper);
        bytes memory sig = _signIntent(intent, strangerKey);

        vm.expectRevert(ICharter.InvalidSigner.selector);
        vm.prank(stranger);
        charter.rebalanceWithIntent(intent, sig);
        assertEq(charter.nonces(curatorSigner), 0, "nonce untouched");
    }

    function test_intent_expiredDeadlineRevertsAtOneSecondPast() public {
        _fundVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        RebalanceIntent memory intent = _defaultIntent(tickLower, tickUpper);
        bytes memory sig = _signIntent(intent, curatorKey);

        vm.warp(intent.deadline + 1);
        vm.expectRevert(abi.encodeWithSelector(ICharter.IntentExpired.selector, intent.deadline));
        vm.prank(stranger);
        charter.rebalanceWithIntent(intent, sig);
    }

    function test_intent_succeedsAtExactDeadline() public {
        _fundVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        RebalanceIntent memory intent = _defaultIntent(tickLower, tickUpper);
        bytes memory sig = _signIntent(intent, curatorKey);

        vm.warp(intent.deadline);
        vm.prank(stranger);
        charter.rebalanceWithIntent(intent, sig);
        assertEq(charter.epoch().rebalances, 1);
    }

    function test_intent_replayAndOutOfOrderNoncesRevertInvalidNonce() public {
        _fundVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();

        RebalanceIntent memory ahead = _defaultIntent(tickLower, tickUpper);
        ahead.nonce = 1;
        ahead.deadline = uint48(block.timestamp + 2 hours);
        bytes memory aheadSig = _signIntent(ahead, curatorKey);
        vm.expectRevert(abi.encodeWithSelector(ICharter.InvalidNonce.selector, 1, 0));
        vm.prank(stranger);
        charter.rebalanceWithIntent(ahead, aheadSig);

        RebalanceIntent memory first = _defaultIntent(tickLower, tickUpper);
        first.deadline = uint48(block.timestamp + 2 hours);
        bytes memory firstSig = _signIntent(first, curatorKey);
        vm.prank(stranger);
        charter.rebalanceWithIntent(first, firstSig);

        _afterCooldown();
        vm.expectRevert(abi.encodeWithSelector(ICharter.InvalidNonce.selector, 0, 1));
        vm.prank(stranger);
        charter.rebalanceWithIntent(first, firstSig);
    }

    function test_intent_invalidateNonceBlocksSignedOrderAndOnlyCuratorCalls() public {
        _fundVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        RebalanceIntent memory stale = _defaultIntent(tickLower, tickUpper);
        bytes memory staleSig = _signIntent(stale, curatorKey);

        vm.prank(stranger);
        vm.expectRevert(ICharter.NotCurator.selector);
        charter.invalidateNonce();

        // Works even while paused so the curator can cancel pending signatures ahead of unpause.
        vm.prank(guardian);
        charter.pauseCurator();
        vm.expectEmit(true, false, false, true, address(charter));
        emit ICharter.NonceInvalidated(curatorSigner, 0);
        vm.prank(curatorSigner);
        charter.invalidateNonce();
        vm.prank(owner);
        charter.unpauseCurator();

        vm.expectRevert(abi.encodeWithSelector(ICharter.InvalidNonce.selector, 0, 1));
        vm.prank(stranger);
        charter.rebalanceWithIntent(stale, staleSig);

        RebalanceIntent memory fresh = _defaultIntent(tickLower, tickUpper);
        bytes memory freshSig = _signIntent(fresh, curatorKey);
        vm.prank(stranger);
        charter.rebalanceWithIntent(fresh, freshSig);
        assertEq(charter.nonces(curatorSigner), 2);
    }

    function test_intent_pausedCuratorRevertsCuratorIsPaused() public {
        _fundVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        RebalanceIntent memory intent = _defaultIntent(tickLower, tickUpper);
        bytes memory sig = _signIntent(intent, curatorKey);

        vm.prank(guardian);
        charter.pauseCurator();

        vm.expectRevert(ICharter.CuratorIsPaused.selector);
        vm.prank(stranger);
        charter.rebalanceWithIntent(intent, sig);
    }

    function test_intent_mandateRulesStillApply() public {
        _fundVault();
        // Width smaller than minWidth (120) must still revert Width.
        RebalanceIntent memory narrow = _defaultIntent(-30, 30);
        bytes memory narrowSig = _signIntent(narrow, curatorKey);
        vm.expectPartialRevert(MandateLib.Width.selector);
        vm.prank(stranger);
        charter.rebalanceWithIntent(narrow, narrowSig);

        // Oversized swap leg must still revert MaxLoss.
        RebalanceIntent memory badSwap = _defaultIntent(-600, 600);
        badSwap.zeroForOne = true;
        badSwap.amountIn = 40e18;
        bytes memory badSwapSig = _signIntent(badSwap, curatorKey);
        vm.expectPartialRevert(MandateLib.MaxLoss.selector);
        vm.prank(stranger);
        charter.rebalanceWithIntent(badSwap, badSwapSig);
        assertEq(charter.nonces(curatorSigner), 0, "failed mandate rolls back nonce consumption");
    }

    function test_intent_domainSeparatorRejectsWrongContractAndUpdatesOnChainIdChange() public {
        _fundVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        RebalanceIntent memory intent = _defaultIntent(tickLower, tickUpper);

        bytes32 originalDomain = charter.DOMAIN_SEPARATOR();
        bytes32 wrongDomain = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("Charter"),
                keccak256("1"),
                block.chainid,
                address(0xBEEF)
            )
        );
        bytes memory wrongSig = _signForDomain(wrongDomain, intent, curatorKey);
        vm.expectRevert(ICharter.InvalidSigner.selector);
        vm.prank(stranger);
        charter.rebalanceWithIntent(intent, wrongSig);

        // Simulate a hard fork changing block.chainid: old chain's signature stops matching.
        bytes memory oldChainSig = _signForDomain(originalDomain, intent, curatorKey);
        vm.chainId(block.chainid + 1);
        assertTrue(charter.DOMAIN_SEPARATOR() != originalDomain, "domain separator updates on fork");

        vm.expectRevert(ICharter.InvalidSigner.selector);
        vm.prank(stranger);
        charter.rebalanceWithIntent(intent, oldChainSig);

        bytes memory newChainSig = _signIntent(intent, curatorKey);
        vm.prank(stranger);
        charter.rebalanceWithIntent(intent, newChainSig);
        assertEq(charter.epoch().rebalances, 1);
    }

    function test_intent_curatorRotationRejectsOldCuratorIntents() public {
        _fundVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        RebalanceIntent memory oldIntent = _defaultIntent(tickLower, tickUpper);
        oldIntent.deadline = uint48(block.timestamp + TIMELOCK + 10 minutes);
        bytes memory oldSig = _signIntent(oldIntent, curatorKey);

        Mandate memory next = charter.mandate();
        next.curator = strangerSigner;
        _replaceMandate(next);

        vm.expectRevert(ICharter.InvalidSigner.selector);
        vm.prank(stranger);
        charter.rebalanceWithIntent(oldIntent, oldSig);

        RebalanceIntent memory newIntent = RebalanceIntent({
            tickLower: tickLower,
            tickUpper: tickUpper,
            zeroForOne: false,
            amountIn: 0,
            nonce: charter.nonces(strangerSigner),
            deadline: uint48(block.timestamp + 10 minutes)
        });
        bytes memory newSig = _signIntent(newIntent, strangerKey);
        vm.prank(stranger);
        charter.rebalanceWithIntent(newIntent, newSig);
        assertEq(charter.epoch().rebalances, 1);
    }

    function test_intent_tamperedFieldRevertsInvalidSigner() public {
        _fundVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        RebalanceIntent memory intent = _defaultIntent(tickLower, tickUpper);
        bytes memory sig = _signIntent(intent, curatorKey);

        intent.tickUpper += 60;
        vm.expectRevert(ICharter.InvalidSigner.selector);
        vm.prank(stranger);
        charter.rebalanceWithIntent(intent, sig);
    }

    function test_intent_badSignatureLengthRevertsEcdsaError() public {
        _fundVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        RebalanceIntent memory intent = _defaultIntent(tickLower, tickUpper);

        vm.expectRevert(abi.encodeWithSelector(ECDSA.ECDSAInvalidSignatureLength.selector, 3));
        vm.prank(stranger);
        charter.rebalanceWithIntent(intent, hex"010203");
    }
}
