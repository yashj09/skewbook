// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ICharter, SwapLeg} from "../src/interfaces/ICharter.sol";
import {Mandate, MandateLib} from "../src/libraries/MandateLib.sol";
import {Holdings} from "../src/libraries/ShareMath.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice The six failure modes Charter is pitched against. Each one reverts or earns nothing.
contract AttackGalleryTest is CharterFixture {
    function test_gallery_fatFingerSwapLeg_revertsMaxLoss() public {
        _seedVault();
        _afterCooldown();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();

        vm.expectPartialRevert(MandateLib.MaxLoss.selector);
        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, SwapLeg({zeroForOne: true, amountIn: 40e18}));

        Holdings memory h = charter.holdings();
        assertGt(h.liquidity, 0, "the vault's position is untouched by the reverted rebalance");

        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, SwapLeg({zeroForOne: true, amountIn: 0.05e18}));
        assertEq(charter.epoch().rebalances, 2, "a swap leg inside maxLossBps goes through on the same venue");
    }

    function test_gallery_pumpThenRebalance_revertsOracleDeviation() public {
        _seedVault();
        uint24 maxDeviation = charter.mandate().maxDeviation;

        _swapOnCharter(false, 30e18);
        _afterCooldown();
        assertGt(_distance(_spotTick(), _oracleTick()), maxDeviation, "the pump left spot outside the oracle gate");

        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        vm.expectPartialRevert(MandateLib.OracleDeviation.selector);
        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, _noSwap());
    }

    /// @dev A pump past the feed gate stops the deposit outright. A pump inside it lets the deposit through,
    /// and the in-kind slice leaves the pumper nothing to take.
    function test_gallery_pumpThenDeposit_revertsPastTheFeedGainsNothingWithin() public {
        uint256 aliceShares = _fundVault();
        uint256 aliceDepositValue = _quote(SEED, SEED);
        uint24 maxDeviation = charter.mandate().maxDeviation;

        uint256 pumpedOut = _swapOnCharter(false, 30e18);
        assertGt(_distance(_spotTick(), _oracleTick()), maxDeviation, "spot is pumped away from the oracle");
        vm.expectPartialRevert(MandateLib.OracleDeviation.selector);
        charter.deposit(50e18, 50e18, 0, address(this));
        _swapOnCharter(true, pumpedOut);

        uint256 attackerValueBefore = _walletValue(address(this));
        pumpedOut = _swapOnCharter(false, 1.8e18);
        uint24 pushed = _distance(_spotTick(), _oracleTick());
        assertGt(pushed, maxDeviation * 3 / 4, "a pump close to the gate");
        assertLe(pushed, maxDeviation, "and inside it");
        (uint256 attackerShares,,) = charter.deposit(50e18, 50e18, 0, address(this));
        assertGt(attackerShares, 0, "the deposit at the pumped price went through");
        _swapOnCharter(true, pumpedOut);
        charter.withdraw(attackerShares, 0, 0, address(this));

        assertLe(
            _walletValue(address(this)),
            attackerValueBefore,
            "pump, deposit, unwind, withdraw ends no richer at the oracle"
        );

        vm.prank(alice);
        (uint256 out0, uint256 out1) = charter.withdraw(aliceShares, 0, 0, alice);
        assertGe(_quote(out0, out1), aliceDepositValue, "the honest LP's claim was not diluted");
    }

    function test_gallery_sameBlockPush_revertsIntraBlockMove() public {
        _seedVault();
        _afterCooldown();
        Mandate memory m = charter.mandate();
        int24 blockOpenTick = _spotTick();

        _swapOnCharter(false, 8.5e18);
        int24 pushedTick = _spotTick();
        assertLe(_distance(pushedTick, _oracleTick()), m.maxDeviation, "the push stays inside the oracle gate");
        assertGt(_distance(pushedTick, blockOpenTick), m.intraBlockDelta, "the push exceeds the intra-block bound");

        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        vm.expectPartialRevert(MandateLib.IntraBlockMove.selector);
        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, _noSwap());

        vm.roll(block.number + 1);
        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, _noSwap());
        assertEq(charter.epoch().rebalances, 2, "the same rebalance passes once the push is a block old");
    }

    function test_gallery_overBudgetRebalance_revertsBudget() public {
        _seedVault();
        uint16 budget = charter.mandate().rebalanceBudget;

        for (uint16 used = 1; used < budget; used++) {
            _afterCooldown();
            _rebalanceAroundSpot();
        }
        assertEq(charter.epoch().rebalances, budget, "the epoch's budget is spent");

        _afterCooldown();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        vm.expectPartialRevert(MandateLib.Budget.selector);
        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, _noSwap());
    }

    function test_gallery_mandateLoosening_lpExitsBeforeItApplies() public {
        uint256 aliceShares = _fundVault();
        Mandate memory agreed = charter.mandate();
        // A second read, not `= agreed`: memory structs alias, and loosening `loose` would rewrite `agreed`.
        Mandate memory loose = charter.mandate();
        loose.maxLossBps = 5_000;
        loose.maxDeviation = 5_000;

        vm.prank(guardian);
        vm.expectRevert(ICharter.NotTightening.selector);
        charter.tighten(loose);

        vm.prank(owner);
        charter.proposeMandate(loose);
        assertEq(charter.mandate().maxLossBps, agreed.maxLossBps, "a proposal changes nothing yet");

        vm.expectPartialRevert(ICharter.TimelockActive.selector);
        charter.executeMandate();

        vm.prank(alice);
        (uint256 out0, uint256 out1) = charter.withdraw(aliceShares, 0, 0, alice);
        assertGt(out0 + out1, 0, "the LP exits inside the timelock window");
        assertEq(charter.mandate().maxLossBps, agreed.maxLossBps, "and exits under the mandate they agreed to");

        vm.warp(block.timestamp + TIMELOCK);
        vm.prank(stranger);
        charter.executeMandate();
        assertEq(charter.mandate().maxLossBps, loose.maxLossBps, "the looser mandate applies only after the window");
    }
}
