// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "forge-std/interfaces/IERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";

import {MandateLib} from "../src/libraries/MandateLib.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";
import {PriceMover} from "./utils/PriceMover.sol";

/// @notice The first deposit against a free push. Before it the pool is empty, so anyone can move spot for
/// nothing, and the first deposit's split between position and idle is decided at spot. The feed gate
/// (`|spot - oracle| <= maxDeviation` on every deposit) refuses a pushed spot; what is left is a push inside
/// the gate, which costs the depositor under a basis point on the demo mandate.
/// @dev Regression tests for the review's first-deposit sandwich (reviewers A and B): each ran the attack
/// and showed it profitable; here the same attack is refused or bounded.
contract FirstDepositTest is CharterFixture {
    PriceMover internal mover;

    function setUp() public override {
        super.setUp();
        mover = new PriceMover(poolManager);
        IERC20(Currency.unwrap(currency0)).transfer(address(mover), 10_000e18);
        IERC20(Currency.unwrap(currency1)).transfer(address(mover), 10_000e18);
    }

    /// Reviewer B: a free push to tick 7,000, past the initial range, then the honest first deposit.
    function test_firstDeposit_afterAFreePushPastTheRange_revertsOracleDeviation() public {
        uint256 moverBefore = _walletValue(address(mover));
        (int256 paid0, int256 paid1) = mover.moveTo(charterKey, 7_000);
        assertEq(paid0, 0, "pushing an empty pool is free");
        assertEq(paid1, 0, "on both sides");
        assertEq(_spotTick(), 7_000);

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(MandateLib.OracleDeviation.selector, int24(7_000), int24(0), 100));
        charter.deposit(SEED, SEED, SEED - 1_000, alice);

        assertEq(charter.totalShares(), 0, "nothing was deposited");
        assertEq(_walletValue(address(mover)), moverBefore, "and the pusher has nobody's tokens to trade against");
    }

    /// Reviewer A: a free push just past the initial range's top, to tick 6,060.
    function test_firstDeposit_afterAFreePushJustPastTheRange_revertsOracleDeviation() public {
        mover.moveTo(charterKey, 6_060);

        vm.prank(alice);
        vm.expectPartialRevert(MandateLib.OracleDeviation.selector);
        charter.deposit(SEED, SEED, 0, alice);
    }

    /// The bound that remains: push to the edge of the gate for free, let the first deposit land at that
    /// spot, trade back to the feed through it. On the demo mandate (`maxDeviation` 100 on a 12,000-tick
    /// initial range) that takes about 0.5 bps of a balanced 200-token deposit.
    function test_firstDeposit_sandwichInsideTheGate_costsTheDepositorUnderOneBasisPoint() public {
        uint24 maxDeviation = charter.mandate().maxDeviation;
        uint256 moverBefore = _walletValue(address(mover));
        uint256 deposited = _quote(SEED, SEED);

        mover.moveTo(charterKey, int24(maxDeviation));
        vm.prank(alice);
        (uint256 aliceShares,,) = charter.deposit(SEED, SEED, 0, alice);
        mover.moveTo(charterKey, 0);

        vm.prank(alice);
        (uint256 out0, uint256 out1) = charter.withdraw(aliceShares, 0, 0, alice);
        uint256 aliceOut = _quote(out0, out1);
        uint256 moverGain = _walletValue(address(mover)) - moverBefore;

        assertLt(deposited - aliceOut, deposited / 10_000, "the depositor loses under 1 bp");
        assertGt(deposited - aliceOut, deposited / 1e6, "a real loss, so the bound above is measured, not vacuous");
        assertLt(moverGain, deposited / 10_000, "and the pusher gains under 1 bp of it");
    }

    /// Control: the same deposit and exit with nobody pushing.
    function test_firstDeposit_unpushed_returnsTheDeposit() public {
        vm.prank(alice);
        (uint256 aliceShares,,) = charter.deposit(SEED, SEED, 0, alice);
        vm.prank(alice);
        (uint256 out0, uint256 out1) = charter.withdraw(aliceShares, 0, 0, alice);
        assertGe(_quote(out0, out1), _quote(SEED, SEED) * 9_999 / 10_000, "all but the dead shares' dust");
    }

    /// The gate is the feed's, not the opening tick's: with the feed moved, a first deposit pushed onto the
    /// new price goes through and one left at the old price does not.
    function test_firstDeposit_isGatedOnTheFeedNotTheOpeningTick() public {
        oracle.setTick(1_200);
        vm.prank(alice);
        vm.expectPartialRevert(MandateLib.OracleDeviation.selector);
        charter.deposit(SEED, SEED, 0, alice);

        mover.moveTo(charterKey, 1_200);
        vm.prank(alice);
        (uint256 aliceShares,,) = charter.deposit(SEED, SEED, 0, alice);
        assertGt(aliceShares, 0, "a spot moved to the feed is accepted");
    }
}
