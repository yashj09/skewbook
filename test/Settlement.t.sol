// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";

import {ICharter} from "../src/interfaces/ICharter.sol";
import {Mandate} from "../src/libraries/MandateLib.sol";
import {EpochRecord, EpochState, ParLite, PayTerms, Tenure, Tranche} from "../src/libraries/ParLite.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice What `settleEpoch` writes: fee shares to the epoch's curator worth the fee, one record, the
/// tenure's mark, and the next epoch on the same basket. And `deposit` settles an overdue epoch before a
/// joiner buys in.
contract SettlementTest is CharterFixture {
    address internal bob = makeAddr("bob");

    function setUp() public override {
        super.setUp();
        _fund(bob, 1_000e18);
    }

    /// @dev Fees at a flat price beat HODL, which is the tenure's opening mark.
    function _profitableEpoch() internal {
        _fundVault();
        _washVolume(20, 5e18);
        _syncOracleToSpot();
        _endEpoch();
    }

    function test_settleEpoch_escrowsFeeSharesWorthTheFeeForTheEpochsCurator() public {
        _profitableEpoch();
        uint256 supplyBefore = charter.totalShares();

        EpochRecord memory record = charter.settleEpoch();

        uint256 feeShares = _escrowed(curator);
        assertGt(record.feePaid, 0, "the epoch paid a fee");
        assertEq(charter.totalShares(), supplyBefore + feeShares, "only the fee shares were minted");
        assertEq(_shares(address(charter)), feeShares, "into Charter's own balance");
        assertEq(_shares(curator), 0, "and none to the curator until they vest");
        Tranche memory t = charter.escrow()[0];
        assertEq(t.epoch, 0, "the tranche records the epoch that paid it");
        assertEq(t.vestsAt, charter.mandate().pay.vestEpochs, "and vests that many settlements later");
        uint256 curatorValue = feeShares * charter.nav() / charter.totalShares();
        assertLe(curatorValue, record.feePaid, "the fee shares are worth no more than the fee");
        assertApproxEqAbs(curatorValue, record.feePaid, 10, "and the fee to within rounding");
        assertEq(record.navEnd, charter.nav(), "NAV is unchanged by the mint: it only dilutes");

        Tenure memory tenure = charter.tenure();
        uint256 ratioAfter = charter.nav() * ParLite.WAD / _hodlNow(tenure);
        assertGe(ratioAfter, ParLite.WAD, "LPs keep at least HODL, the mark the epoch opened at");
        assertApproxEqAbs(tenure.relativeHighWaterMark, ratioAfter, 1e3, "the new mark is the post-fee ratio");
        assertEq(tenure.ratioAtOpen, tenure.relativeHighWaterMark, "and the next epoch opens on it");
        assertEq(t.m1, tenure.relativeHighWaterMark, "the tranche paid up to the new mark");
        assertLt(t.m0, ParLite.WAD, "from the old mark, restated on the supply after the mint");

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
        assertGt(_escrowed(curator), 0, "held for the curator who ran it");
        assertEq(_escrowed(successor), 0, "not for the one the mandate names now");
        assertEq(charter.trackRecord(curator).length, 1, "the record is the runner's too");
        assertEq(charter.trackRecord(successor).length, 0, "and the successor has none yet");
        assertEq(charter.epoch().curator, successor, "the next epoch is the successor's");
        Tenure memory t = charter.tenure();
        assertEq(t.basket.shares, charter.totalShares(), "on a basket struck for today's supply");
        assertApproxEqAbs(_hodlNow(t), charter.nav(), 2, "worth today's NAV");
        assertEq(t.relativeHighWaterMark, ParLite.WAD, "starting at parity, not at the predecessor's mark");
    }

    function test_settleEpoch_opensTheNextEpochOnTheSameBasket() public {
        _profitableEpoch();
        Tenure memory before = charter.tenure();
        charter.settleEpoch();

        EpochState memory e = charter.epoch();
        assertEq(e.startedAt, block.timestamp, "the next epoch opens at settlement");
        assertEq(e.endsAt, block.timestamp + charter.mandate().epochLength, "for one epoch length");
        assertEq(e.rebalances, 0, "with a fresh budget");
        assertEq(e.fees0 + e.fees1, 0, "and no fees yet");
        assertEq(
            abi.encode(charter.tenure().basket), abi.encode(before.basket), "the same curator keeps the same basket"
        );
        assertLt(before.basket.shares, charter.totalShares(), "though the fee mint grew the supply it is scaled to");
    }

    function test_deposit_settlesAnOverdueEpochFirst() public {
        _profitableEpoch();

        vm.prank(bob);
        charter.deposit(50e18, 50e18, 0, bob);

        assertEq(charter.trackRecord(curator).length, 1, "the joiner's deposit settled the ended epoch");
        assertGt(_escrowed(curator), 0, "and escrowed its fee before the joiner's shares were sized");
        assertEq(charter.epoch().startedAt, block.timestamp, "the joiner is in the new epoch");
        vm.expectPartialRevert(ICharter.EpochNotEnded.selector);
        charter.settleEpoch();
    }

    function test_settleEpoch_paysNothingOnAnIdleEpoch() public {
        _fundVault();
        _endEpoch();

        EpochRecord memory record = charter.settleEpoch();
        assertEq(record.alpha, 0, "an untouched vault ties HODL exactly");
        assertEq(record.ratioChange, 0, "and holds its ratio");
        assertEq(record.feePaid, 0, "and earns nothing");
        assertEq(_shares(curator), 0, "so nothing is minted");
        assertEq(charter.escrow().length, 0, "or escrowed");
    }

    // ---------------------------------------------------------------- settlement grace

    /// @dev Fees at a flat price beat HODL, and the epoch is settled `delay` seconds after it ends.
    function _settleProfitableEpochAfter(uint256 delay) internal returns (EpochRecord memory) {
        _fundVault();
        _washVolume(20, 5e18);
        _syncOracleToSpot();
        vm.warp(charter.epoch().endsAt + delay);
        vm.roll(block.number + 1);
        return charter.settleEpoch();
    }

    function test_settleEpoch_atTheLastSecondOfTheGraceIsOnTime() public {
        PayTerms memory pay = charter.mandate().pay;
        EpochRecord memory record = _settleProfitableEpochAfter(pay.settlementGrace);

        assertGt(record.feePaid, 0, "settled `settlementGrace` seconds after the end, the epoch pays its fee");
        assertGt(_escrowed(curator), 0, "into escrow");
        assertEq(charter.aumCap(), uint256(pay.aumCapBase) + pay.aumCapStep, "and earns its cap step");
    }

    /// @dev One second later the same epoch pays nothing, and the gain waits for the next on-time settlement:
    /// delay costs the curator time, and the whole fee if the gain does not last.
    function test_settleEpoch_afterTheGracePaysNothingAndTheGainWaits() public {
        PayTerms memory pay = charter.mandate().pay;
        uint256 snapshot = vm.snapshotState();
        uint256 onTimeFee = _settleProfitableEpochAfter(pay.settlementGrace).feePaid;
        vm.revertToState(snapshot);

        EpochRecord memory late = _settleProfitableEpochAfter(pay.settlementGrace + 1);
        assertGt(late.ratioChange, 0, "the vault gained on its basket");
        assertEq(late.feePaid, 0, "but a late settlement pays no fee");
        assertEq(charter.escrow().length, 0, "and escrows nothing");
        assertEq(charter.tenure().relativeHighWaterMark, ParLite.WAD, "the mark stays, so the gain is still unpaid");
        assertEq(charter.aumCap(), pay.aumCapBase, "and a late epoch earns no cap step");

        _endEpoch();
        EpochRecord memory next = charter.settleEpoch();
        assertEq(next.ratioChange, 0, "nothing moved since");
        assertEq(next.feePaid, onTimeFee, "the next on-time settlement pays the fee the gain earned");
        assertGt(_escrowed(curator), 0, "into escrow");
    }

    function test_settleEpoch_afterTheGraceReleasesNothingUntilTheNextOnTimeOne() public {
        Mandate memory m = charter.mandate();
        m.pay.vestEpochs = 1;
        _replaceMandate(m);
        _settleProfitableEpochAfter(0);
        uint256 escrowed = _escrowed(curator);
        assertEq(charter.escrow()[0].vestsAt, 1, "the fee vests at the next settlement");

        vm.warp(charter.epoch().endsAt + m.pay.settlementGrace + 1);
        charter.settleEpoch();
        assertEq(_shares(curator), 0, "a late settlement releases nothing");
        assertEq(_escrowed(curator), escrowed, "the due tranche stays in escrow, exposed to clawback");

        _endEpoch();
        charter.settleEpoch();
        assertEq(_shares(curator), escrowed, "the next on-time settlement releases it whole");
        assertEq(charter.escrow().length, 0, "and empties the escrow");
    }

    function test_settleEpoch_afterTheGraceStillClawsBack() public {
        _settleProfitableEpochAfter(0);
        assertGt(_escrowed(curator), 0, "a fee is in escrow");

        _swapOnCharter(true, 40e18);
        _syncOracleToSpot();
        vm.warp(charter.epoch().endsAt + charter.epoch().pay.settlementGrace + 1);
        charter.settleEpoch();
        assertEq(_escrowed(curator), 0, "a late settlement claws back the fee whose gain is gone");
        assertEq(_shares(curator), 0, "and releases none of it");
    }

    /// @dev The tenure's basket for every share outstanding now, at the oracle, rounded as `ParLite` rounds.
    function _hodlNow(Tenure memory t) internal view returns (uint256) {
        return
            FullMath.mulDivRoundingUp(
                _quote(t.basket.amount0, t.basket.amount1), charter.totalShares(), t.basket.shares
            );
    }
}
