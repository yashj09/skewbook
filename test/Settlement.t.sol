// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ICharter} from "../src/interfaces/ICharter.sol";
import {Mandate} from "../src/libraries/MandateLib.sol";
import {EpochRecord, EpochState, ParLite} from "../src/libraries/ParLite.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice What `settleEpoch` writes: fee shares to the epoch's curator worth the fee, one record, the
/// next epoch's basket. And `deposit` settles an overdue epoch before a joiner buys in.
contract SettlementTest is CharterFixture {
    address internal bob = makeAddr("bob");

    function setUp() public override {
        super.setUp();
        _fund(bob, 1_000e18);
    }

    /// @dev Fees at a flat price beat HODL and the curator's opening mark.
    function _profitableEpoch() internal {
        _fundVault();
        _washVolume(20, 5e18);
        _syncOracleToSpot();
        _endEpoch();
    }

    function test_settleEpoch_mintsFeeSharesWorthTheFeeToTheEpochsCurator() public {
        _profitableEpoch();
        uint256 supplyBefore = charter.totalShares();

        EpochRecord memory record = charter.settleEpoch();

        uint256 feeShares = _shares(curator);
        assertGt(record.feePaid, 0, "the epoch paid a fee");
        assertEq(charter.totalShares(), supplyBefore + feeShares, "only the fee shares were minted");
        uint256 curatorValue = feeShares * charter.nav() / charter.totalShares();
        assertLe(curatorValue, record.feePaid, "the fee shares are worth no more than the fee");
        assertApproxEqAbs(curatorValue, record.feePaid, 10, "and the fee to within rounding");
        assertEq(record.navEnd, charter.nav(), "NAV is unchanged by the mint: it only dilutes");

        uint256 navPerShare = charter.nav() * ParLite.WAD / charter.totalShares();
        assertGe(navPerShare, charter.highWaterMark(curator), "LPs keep at least the new mark");
        assertApproxEqAbs(navPerShare, charter.highWaterMark(curator), 1e3, "which is post-fee NAV per share");

        EpochRecord[] memory history = charter.trackRecord(curator);
        assertEq(history.length, 1, "one record");
        assertEq(abi.encode(history[0]), abi.encode(record), "and it is the one settleEpoch returned");
    }

    function test_settleEpoch_paysTheEpochsCuratorAfterTheMandateNamesANewOne() public {
        _fundVault();
        _washVolume(20, 5e18);
        _syncOracleToSpot();
        address successor = makeAddr("successor");
        Mandate memory next = charter.mandate();
        next.curator = successor;
        vm.prank(owner);
        charter.proposeMandate(next);
        vm.warp(block.timestamp + TIMELOCK);
        charter.executeMandate();
        assertEq(charter.epoch().curator, curator, "the running epoch keeps the curator it opened with");

        _endEpoch();
        EpochRecord memory record = charter.settleEpoch();

        assertGt(record.feePaid, 0, "the epoch paid a fee");
        assertGt(_shares(curator), 0, "to the curator who ran it");
        assertEq(_shares(successor), 0, "not to the one the mandate names now");
        assertEq(charter.trackRecord(curator).length, 1, "the record is the runner's too");
        assertEq(charter.trackRecord(successor).length, 0, "and the successor has none yet");
        assertEq(charter.epoch().curator, successor, "the next epoch is the successor's");
        assertEq(
            charter.highWaterMark(successor),
            charter.nav() * ParLite.WAD / charter.totalShares(),
            "starting at today's NAV per share, not at the predecessor's mark"
        );
    }

    function test_settleEpoch_opensTheNextEpochOnTodaysBasket() public {
        _profitableEpoch();
        charter.settleEpoch();

        EpochState memory e = charter.epoch();
        assertEq(e.startedAt, block.timestamp, "the next epoch opens at settlement");
        assertEq(e.endsAt, block.timestamp + charter.mandate().epochLength, "for one epoch length");
        assertEq(e.rebalances, 0, "with a fresh budget");
        assertEq(e.fees0 + e.fees1, 0, "and no fees yet");
        assertEq(e.hodl.shares, charter.totalShares(), "its basket backs the supply after the fee mint");
        assertApproxEqAbs(
            _quote(e.hodl.amount0, e.hodl.amount1), charter.nav(), 2, "and is worth today's NAV at the oracle"
        );
    }

    function test_deposit_settlesAnOverdueEpochFirst() public {
        _profitableEpoch();

        vm.prank(bob);
        charter.deposit(50e18, 50e18, 0, bob);

        assertEq(charter.trackRecord(curator).length, 1, "the joiner's deposit settled the ended epoch");
        assertGt(_shares(curator), 0, "and minted its fee before the joiner's shares were sized");
        assertEq(charter.epoch().startedAt, block.timestamp, "the joiner is in the new epoch");
        vm.expectPartialRevert(ICharter.EpochNotEnded.selector);
        charter.settleEpoch();
    }

    function test_settleEpoch_paysNothingOnAnIdleEpoch() public {
        _fundVault();
        _endEpoch();

        EpochRecord memory record = charter.settleEpoch();
        assertEq(record.alpha, 0, "an untouched vault ties HODL exactly");
        assertEq(record.feePaid, 0, "and earns nothing");
        assertEq(_shares(curator), 0, "so nothing is minted");
    }
}
