// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";
import {Actions} from "@uniswap/v4-periphery/src/libraries/Actions.sol";

import {ICharter} from "../src/interfaces/ICharter.sol";
import {Mandate, MandateLib, SwapVenue} from "../src/libraries/MandateLib.sol";
import {PayTerms} from "../src/libraries/ParLite.sol";
import {ShareMath} from "../src/libraries/ShareMath.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice Who may do what: the hook is the only LP, the curator the only rebalancer, the guardian can only
/// take power away, and only the owner gives it back.
contract RolesTest is CharterFixture {
    function test_soleLp_aStrangerCannotAddLiquidityToTheCharterPool() public {
        bytes[] memory params = new bytes[](2);
        params[0] = abi.encode(
            charterKey,
            -HALF_WIDTH,
            HALF_WIDTH,
            1e18,
            type(uint128).max,
            type(uint128).max,
            stranger,
            Constants.ZERO_BYTES
        );
        params[1] = abi.encode(currency0, currency1);
        bytes memory actions = abi.encodePacked(uint8(Actions.MINT_POSITION), uint8(Actions.SETTLE_PAIR));

        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(charter),
                IHooks.beforeAddLiquidity.selector,
                abi.encodeWithSelector(ICharter.LiquidityOnlyViaCharter.selector),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        positionManager.modifyLiquidities(abi.encode(actions, params), block.timestamp);
    }

    function test_rebalance_onlyTheCurator() public {
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();

        vm.prank(stranger);
        vm.expectRevert(ICharter.NotCurator.selector);
        charter.rebalance(tickLower, tickUpper, _noSwap());
    }

    function test_firstDeposit_locksDeadSharesForever() public {
        uint256 aliceShares = _fundVault();
        assertEq(charter.balanceOf(address(0), SHARES), ShareMath.DEAD_SHARES, "the first deposit locks dead shares");
        assertEq(charter.totalShares(), aliceShares + ShareMath.DEAD_SHARES, "on top of the depositor's own");

        vm.prank(alice);
        charter.withdraw(aliceShares, 0, 0, alice);
        assertEq(charter.totalShares(), ShareMath.DEAD_SHARES, "supply never returns to a donation-inflatable zero");
    }

    function test_guardian_cannotLoosenTheMandate() public {
        Mandate memory looser = charter.mandate();
        looser.maxLossBps += 1;

        vm.prank(guardian);
        vm.expectRevert(ICharter.NotTightening.selector);
        charter.tighten(looser);
    }

    function test_guardian_cannotShortenTheOracleAge() public {
        Mandate memory shorter = charter.mandate();
        shorter.oracleMaxAge = 1 minutes;

        vm.prank(guardian);
        vm.expectRevert(ICharter.NotTightening.selector);
        charter.tighten(shorter);
        assertEq(charter.mandate().oracleMaxAge, 1 hours, "deposits and settlement read the feed too");
    }

    function test_guardian_tighteningAppliesImmediately() public {
        Mandate memory tighter = charter.mandate();
        tighter.maxLossBps = 10;

        vm.prank(guardian);
        charter.tighten(tighter);
        assertEq(charter.mandate().maxLossBps, 10, "no timelock on a tightening");
    }

    function test_guardian_cannotTightenIntoAnInvalidMandate() public {
        Mandate memory deadFeed = charter.mandate();
        deadFeed.oracleMaxAge = 0;
        _expectGuardianTightenInvalid(deadFeed, "an oracle age of 0 would brick deposits and settlement");

        Mandate memory noBudget = charter.mandate();
        noBudget.rebalanceBudget = 0;
        _expectGuardianTightenInvalid(noBudget, "a zero budget would be a second, unlisted pause");

        Mandate memory crossedWidths = charter.mandate();
        crossedWidths.minWidth = crossedWidths.maxWidth + 60;
        _expectGuardianTightenInvalid(crossedWidths, "crossed widths would forbid every range");
    }

    function test_guardian_pauseSurvivesExecuteMandate() public {
        vm.prank(guardian);
        charter.pauseCurator();

        Mandate memory next = charter.mandate();
        next.cooldown = 2 hours;
        vm.prank(owner);
        charter.proposeMandate(next);
        vm.warp(block.timestamp + TIMELOCK);
        charter.executeMandate();
        assertEq(charter.mandate().cooldown, 2 hours, "the proposal applied");
        assertTrue(charter.curatorPaused(), "but executing a mandate does not lift a guardian pause");

        vm.prank(guardian);
        vm.expectRevert(ICharter.NotOwner.selector);
        charter.unpauseCurator();

        vm.prank(owner);
        charter.unpauseCurator();
        assertFalse(charter.curatorPaused(), "the owner's unpause lifts it at once");
    }

    function test_guardian_pauseOutlivesAProposalQueuedBeforeIt() public {
        Mandate memory next = charter.mandate();
        next.cooldown = 2 hours;
        vm.prank(owner);
        charter.proposeMandate(next);
        vm.prank(guardian);
        charter.pauseCurator();

        vm.warp(block.timestamp + TIMELOCK);
        charter.executeMandate();
        assertTrue(charter.curatorPaused(), "a proposal written before the pause does not lift it");

        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        vm.prank(curator);
        vm.expectRevert(ICharter.CuratorIsPaused.selector);
        charter.rebalance(tickLower, tickUpper, _noSwap());
    }

    function test_guardian_tightenCancelsPendingProposal() public {
        Mandate memory loose = charter.mandate();
        loose.maxLossBps = 500;
        vm.prank(owner);
        charter.proposeMandate(loose);

        Mandate memory tighter = charter.mandate();
        tighter.maxLossBps = 10;
        vm.prank(guardian);
        charter.tighten(tighter);

        (, uint48 executableAt) = charter.pendingMandate();
        assertEq(executableAt, 0, "the tightening cancelled the proposal written against the looser mandate");

        vm.warp(block.timestamp + TIMELOCK);
        vm.expectRevert(ICharter.NoPendingMandate.selector);
        charter.executeMandate();
        assertEq(charter.mandate().maxLossBps, 10, "so nothing undoes the tightening without a fresh timelock");
    }

    function test_cancelMandate_ownerOrGuardianOnly() public {
        Mandate memory next = charter.mandate();
        next.maxLossBps = 500;
        vm.prank(owner);
        charter.proposeMandate(next);

        vm.prank(stranger);
        vm.expectRevert(ICharter.NotOwnerOrGuardian.selector);
        charter.cancelMandate();

        vm.prank(guardian);
        charter.cancelMandate();
        (, uint48 executableAt) = charter.pendingMandate();
        assertEq(executableAt, 0, "the guardian may cancel: it only keeps power from the curator");

        vm.prank(owner);
        charter.proposeMandate(next);
        vm.prank(owner);
        charter.cancelMandate();
        (, executableAt) = charter.pendingMandate();
        assertEq(executableAt, 0, "and so may the owner");
    }

    /// @dev Every field moved at once, so a field `Charter._store` forgets to copy shows up here.
    function test_mandateWrites_keepEveryField() public {
        Mandate memory next = Mandate({
            curator: makeAddr("successor"),
            pay: PayTerms({
                perfFeeBps: 1_500, aumCapBase: 2_000e18, aumCapStep: 700e18, vestEpochs: 5, settlementGrace: 1 hours
            }),
            epochLength: 2 days,
            rebalanceBudget: 6,
            cooldown: 2 hours,
            maxDeviation: 150,
            intraBlockDelta: 30,
            minWidth: 180,
            maxWidth: 6_000,
            maxLossBps: 40,
            maxSkewBps: 5_000,
            oracleMaxAge: 2 hours,
            venue: SwapVenue({fee: 3000, tickSpacing: 60, hooks: IHooks(address(0))})
        });
        vm.prank(owner);
        charter.proposeMandate(next);
        (Mandate memory pending,) = charter.pendingMandate();
        assertEq(abi.encode(pending), abi.encode(next), "the proposal is stored whole");

        vm.warp(block.timestamp + TIMELOCK);
        charter.executeMandate();
        assertEq(abi.encode(charter.mandate()), abi.encode(next), "and applied whole");

        Mandate memory tighter = charter.mandate();
        tighter.pay = PayTerms({
            perfFeeBps: 1_000, aumCapBase: 1_000e18, aumCapStep: 300e18, vestEpochs: 6, settlementGrace: 1 hours
        });
        tighter.rebalanceBudget = 5;
        tighter.cooldown = 3 hours;
        tighter.maxDeviation = 120;
        tighter.intraBlockDelta = 25;
        tighter.minWidth = 240;
        tighter.maxWidth = 5_400;
        tighter.maxLossBps = 30;
        tighter.maxSkewBps = 4_000;
        tighter.venue = SwapVenue({fee: 0, tickSpacing: 0, hooks: IHooks(address(0))});
        vm.prank(guardian);
        charter.tighten(tighter);
        assertEq(abi.encode(charter.mandate()), abi.encode(tighter), "a tightening is stored whole too");
    }

    function _expectGuardianTightenInvalid(Mandate memory next, string memory why) internal {
        vm.prank(guardian);
        vm.expectRevert(MandateLib.InvalidMandate.selector);
        charter.tighten(next);
        assertEq(abi.encode(charter.mandate()), abi.encode(_defaultMandate()), why);
    }
}
