// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ICharter} from "../src/interfaces/ICharter.sol";
import {Mandate} from "../src/libraries/MandateLib.sol";
import {OraclePriceLib} from "../src/libraries/OraclePrice.sol";
import {ShareMath} from "../src/libraries/ShareMath.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice Exit rights: no role and no dead feed can stop an LP from leaving.
contract WithdrawNeverBlockedTest is CharterFixture {
    function test_withdraw_succeedsWhileCuratorPaused() public {
        uint256 aliceShares = _fundVault();

        vm.prank(guardian);
        charter.pauseCurator();
        _afterCooldown();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        vm.prank(curator);
        vm.expectRevert(ICharter.CuratorIsPaused.selector);
        charter.rebalance(tickLower, tickUpper, _noSwap());

        _assertAliceExits(aliceShares, "withdraw works while the curator is paused");
    }

    function test_withdraw_succeedsWithPendingMandate() public {
        uint256 aliceShares = _fundVault();

        Mandate memory next = charter.mandate();
        next.pay.perfFeeBps = 3_000;
        vm.prank(owner);
        charter.proposeMandate(next);
        (, uint48 executableAt) = charter.pendingMandate();
        assertGt(executableAt, block.timestamp, "a mandate change is pending inside its timelock");

        _assertAliceExits(aliceShares, "withdraw works while a mandate change is pending");
    }

    function test_withdraw_succeedsWithStaleOracle() public {
        uint256 aliceShares = _fundVault();

        oracle.freeze();
        _endEpoch();
        vm.expectPartialRevert(OraclePriceLib.StaleOracle.selector);
        charter.settleEpoch();
        vm.expectPartialRevert(OraclePriceLib.StaleOracle.selector);
        charter.deposit(1e18, 1e18, 0, address(this));

        _assertAliceExits(aliceShares, "withdraw works while everything that needs a price reverts");
    }

    function test_withdraw_chargesNoFee() public {
        uint256 aliceShares = _fundVault();

        vm.prank(alice);
        (uint256 out0, uint256 out1) = charter.withdraw(aliceShares, 0, 0, alice);

        assertApproxEqAbs(out0, SEED, 1e6, "all of currency0 back, less only the dead shares' slice and rounding");
        assertApproxEqAbs(out1, SEED, 1e6, "all of currency1 back, less only the dead shares' slice and rounding");
        assertEq(charter.totalShares(), ShareMath.DEAD_SHARES, "only the dead shares remain");
        assertEq(_shares(curator), 0, "and nobody was minted a fee on the way out");
    }

    function _assertAliceExits(uint256 aliceShares, string memory step) internal {
        uint256 balance0 = currency0.balanceOf(alice);
        uint256 balance1 = currency1.balanceOf(alice);

        vm.prank(alice);
        (uint256 out0, uint256 out1) = charter.withdraw(aliceShares, 0, 0, alice);

        assertEq(_shares(alice), 0, step);
        assertGt(out0, 0, step);
        assertGt(out1, 0, step);
        assertEq(currency0.balanceOf(alice) - balance0, out0, step);
        assertEq(currency1.balanceOf(alice) - balance1, out1, step);
    }
}
