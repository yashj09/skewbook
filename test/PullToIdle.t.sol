// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Vm} from "forge-std/Vm.sol";

import {ICharter} from "../src/interfaces/ICharter.sol";
import {OraclePriceLib} from "../src/libraries/OraclePrice.sol";
import {EpochState} from "../src/libraries/ParLite.sol";
import {Holdings} from "../src/libraries/ShareMath.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice The guardian's exit for the whole vault: everything to idle claims in one unlock, whatever the
/// feed, the epoch or the curator are doing. LPs keep depositing and withdrawing against the idle claims.
contract PullToIdleTest is CharterFixture {
    address internal bob = makeAddr("bob");

    function setUp() public override {
        super.setUp();
        _fund(bob, 1_000e18);
    }

    function test_pullToIdle_movesEverythingToIdleClaims() public {
        _seedVault();
        _washVolume(5, 10e18);
        _syncOracleToSpot();
        uint256 navBefore = charter.nav();

        vm.expectEmit(address(charter));
        emit ICharter.PulledToIdle();
        vm.prank(guardian);
        charter.pullToIdle();

        Holdings memory h = charter.holdings();
        assertEq(h.liquidity, 0, "no liquidity is left in the pool");
        assertGt(h.idle0, 0, "the position came back as currency0 claims");
        assertGt(h.idle1, 0, "and currency1 claims");
        EpochState memory e = charter.epoch();
        assertGt(e.fees0 + e.fees1, 0, "its fees were booked into the epoch");
        // Holdings leave out fees the position has not collected; pulling collects them.
        assertApproxEqAbs(
            charter.nav(), navBefore + _quote(e.fees0, e.fees1), 10, "NAV is the same tokens plus the fees, now idle"
        );
        assertEq(currency0.balanceOf(address(charter)), 0, "the hook holds no currency0");
        assertEq(currency1.balanceOf(address(charter)), 0, "nor currency1");
    }

    function test_pullToIdle_isNeverBlockedByTheOracle() public {
        _seedVault();
        vm.prank(guardian);
        charter.pauseCurator();
        oracle.freeze();
        _endEpoch();
        vm.expectPartialRevert(OraclePriceLib.StaleOracle.selector);
        charter.nav();

        vm.prank(guardian);
        charter.pullToIdle();
        assertEq(charter.holdings().liquidity, 0, "a dead feed, a paused curator and an overdue epoch stop nothing");
    }

    function test_pullToIdle_onlyTheGuardian() public {
        _seedVault();
        address[3] memory others = [curator, owner, stranger];
        for (uint256 i = 0; i < others.length; i++) {
            vm.prank(others[i]);
            vm.expectRevert(ICharter.NotGuardian.selector);
            charter.pullToIdle();
        }
    }

    function test_pullToIdle_secondCallDoesNothing() public {
        _seedVault();
        vm.prank(guardian);
        charter.pullToIdle();
        Holdings memory idle = charter.holdings();

        vm.recordLogs();
        vm.prank(guardian);
        charter.pullToIdle();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(logs.length, 0, "no event, no unlock");
        Holdings memory h = charter.holdings();
        assertEq(h.idle0, idle.idle0, "currency0 claims unchanged");
        assertEq(h.idle1, idle.idle1, "currency1 claims unchanged");
    }

    function test_pullToIdle_depositsKeepWorking() public {
        _seedVault();
        vm.prank(guardian);
        charter.pullToIdle();
        Holdings memory before = charter.holdings();
        uint256 supply = charter.totalShares();

        vm.prank(bob);
        (uint256 shares, uint256 paid0, uint256 paid1) = charter.deposit(10e18, 10e18, 0, bob);

        assertGt(shares, 0, "an idle vault still takes deposits");
        Holdings memory h = charter.holdings();
        assertEq(h.liquidity, 0, "and keeps them idle");
        assertEq(h.idle0, before.idle0 + paid0, "every currency0 paid is a claim");
        assertEq(h.idle1, before.idle1 + paid1, "every currency1 paid is a claim");
        assertGe(paid0 * supply, before.idle0 * shares, "the slice of currency0 rounds against the depositor");
        assertGe(paid1 * supply, before.idle1 * shares, "and of currency1");
    }

    function test_pullToIdle_withdrawalsKeepWorking() public {
        uint256 aliceShares = _seedVault();
        vm.prank(guardian);
        charter.pullToIdle();
        Holdings memory before = charter.holdings();
        uint256 supply = charter.totalShares();

        vm.prank(alice);
        (uint256 out0, uint256 out1) = charter.withdraw(aliceShares, 0, 0, alice);

        assertEq(out0, before.idle0 * aliceShares / supply, "the pro-rata currency0 claim, rounded down");
        assertEq(out1, before.idle1 * aliceShares / supply, "and currency1");
        assertApproxEqAbs(out0, SEED, SEED / 1e6, "which is what Alice put in");
        assertApproxEqAbs(out1, SEED, SEED / 1e6, "on both sides");
    }

    function test_pullToIdle_curatorRedeploysTheIdleClaims() public {
        _seedVault();
        vm.prank(guardian);
        charter.pullToIdle();

        _afterCooldown();
        _rebalanceAroundSpot();

        Holdings memory h = charter.holdings();
        assertGt(h.liquidity, 0, "the curator's next rebalance puts the claims back to work");
        assertLt(h.idle0 + h.idle1, SEED / 1e9, "all but dust");
    }
}
