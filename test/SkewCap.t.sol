// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ICharter, SwapLeg} from "../src/interfaces/ICharter.sol";
import {Mandate, MandateLib} from "../src/libraries/MandateLib.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice Post-rebalance cap on idle inventory skew (`Mandate.maxSkewBps`).
contract SkewCapTest is CharterFixture {
    function test_skewCap_disabledWhenZeroAllowsAllIdleInOneToken() public {
        _fundVault();

        // Wholly above spot (0): only currency0 deploys, leaving ~SEED of currency1 idle.
        vm.prank(curator);
        charter.rebalance(60, 1_260, _noSwap());

        assertGt(charter.holdings().idle1, SEED / 2, "currency1 stays idle with maxSkewBps = 0");
    }

    function test_skewCap_centeredRebalancePassesWithStrictCap() public {
        Mandate memory capped = _defaultMandate();
        capped.maxSkewBps = 100; // 1% of NAV
        charter = _deployCharter(capped, 0x6601);
        charterKey = charter.poolKey();
        _approveCharter(alice);
        _fundVault();

        _rebalanceAroundSpot();
        assertEq(charter.epoch().rebalances, 1, "rounding dust on a centred re-range passes");
    }

    function test_skewCap_imbalancedIdleRebalanceRevertsAndHigherCapAllowsIt() public {
        Mandate memory capped = _defaultMandate();
        capped.maxSkewBps = 2_000; // 20% of NAV
        charter = _deployCharter(capped, 0x6602);
        charterKey = charter.poolKey();
        _approveCharter(alice);
        _fundVault();

        // Deploying only above spot leaves ~50% of NAV idle in currency1, above the 20% cap.
        vm.expectPartialRevert(MandateLib.SkewExceeded.selector);
        vm.prank(curator);
        charter.rebalance(60, 1_260, _noSwap());

        // Under a 60% cap, the same asymmetric range fits.
        Mandate memory looser = _defaultMandate();
        looser.maxSkewBps = 6_000;
        charter = _deployCharter(looser, 0x6603);
        charterKey = charter.poolKey();
        _approveCharter(alice);
        _fundVault();

        vm.prank(curator);
        charter.rebalance(60, 1_260, _noSwap());
        assertEq(charter.epoch().rebalances, 1, "passes inside the 60% cap");
    }

    function test_skewCap_swapLegRestoringBalancePasses() public {
        Mandate memory capped = _defaultMandate();
        capped.maxSkewBps = 100; // 1% of NAV
        charter = _deployCharter(capped, 0x6604);
        charterKey = charter.poolKey();
        _approveCharter(alice);

        // Lopsided deposit leaves ~0.1e18 currency0 idle (~2.56% of ~3.9e18 NAV), above 1%.
        vm.prank(alice);
        charter.deposit(2e18, 1.9e18, 0, alice);

        vm.expectPartialRevert(MandateLib.SkewExceeded.selector);
        vm.prank(curator);
        charter.rebalance(-600, 600, _noSwap());

        // Selling half of the excess balances the idle claims so the centred deploy stays within 1%.
        vm.prank(curator);
        charter.rebalance(-600, 600, SwapLeg({zeroForOne: true, amountIn: 0.05e18}));
        assertEq(charter.epoch().rebalances, 1, "balanced by the swap leg");
    }

    function test_skewCap_guardianTightenRules() public {
        Mandate memory capped = _defaultMandate();
        capped.maxSkewBps = 5_000;
        vm.prank(guardian);
        charter.tighten(capped);
        assertEq(charter.mandate().maxSkewBps, 5_000, "enabling a cap from 0 tightens");

        Mandate memory tighter = capped;
        tighter.maxSkewBps = 2_000;
        vm.prank(guardian);
        charter.tighten(tighter);
        assertEq(charter.mandate().maxSkewBps, 2_000, "lowering the cap tightens");

        Mandate memory looser = tighter;
        looser.maxSkewBps = 3_000;
        vm.prank(guardian);
        vm.expectRevert(ICharter.NotTightening.selector);
        charter.tighten(looser);

        looser.maxSkewBps = 0;
        vm.prank(guardian);
        vm.expectRevert(ICharter.NotTightening.selector);
        charter.tighten(looser);
    }
}
