// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {ICharter} from "../src/interfaces/ICharter.sol";
import {Mandate} from "../src/libraries/MandateLib.sol";
import {OraclePrice, OraclePriceLib} from "../src/libraries/OraclePrice.sol";
import {
    EpochClose,
    EpochRecord,
    EpochState,
    HodlBasket,
    ParLite,
    PayTerms,
    Settlement
} from "../src/libraries/ParLite.sol";
import {MockOracle} from "../src/oracles/MockOracle.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice Curator pay through the hook: nothing for trailing HODL, nothing below the high-water mark,
/// capacity from the record, epochs that exist only once funded and keep the terms they opened with.
contract ParLiteTest is CharterFixture {
    function test_parLite_curatorEarnsNothingWhileTrailingHodl() public {
        _seedVault();
        uint256 navStart = charter.nav();

        _swapOnCharter(false, 40e18);
        _syncOracleToSpot();
        _endEpoch();
        EpochRecord memory record = charter.settleEpoch();

        assertGt(record.navEnd, navStart, "currency0 rallied: NAV is at a new high, which a share-price mark would pay");
        assertLt(record.alpha, 0, "but the vault sold into the rally and trails holding the opening basket");
        assertEq(record.feePaid, 0, "so no performance fee is charged");
        assertEq(_shares(curator), 0, "and no fee shares are minted");
    }

    function test_parLite_feeOnlyAboveHighWaterMark() public {
        _seedVault();

        _washVolume(20, 5e18);
        _syncOracleToSpot();
        _endEpoch();
        EpochRecord memory first = charter.settleEpoch();
        uint256 feeShares = _shares(curator);
        uint256 highWaterMark = charter.highWaterMark(curator);
        assertGt(first.alpha, 0, "epoch 1: fees at a flat price beat HODL");
        assertGt(first.feePaid, 0, "epoch 1: the curator is paid on the outperformance");
        assertGt(feeShares, 0, "epoch 1: the fee is minted as shares");

        _swapOnCharter(true, 40e18);
        _syncOracleToSpot();
        _endEpoch();
        EpochRecord memory second = charter.settleEpoch();
        assertLt(second.alpha, 0, "epoch 2: a price move leaves the vault behind HODL");
        assertGt(second.drawdown, 0, "epoch 2: NAV per share closes below the high-water mark");

        _washVolume(5, 1e18);
        _syncOracleToSpot();
        _endEpoch();
        EpochRecord memory third = charter.settleEpoch();
        assertGt(third.alpha, 0, "epoch 3: the vault beats its re-based HODL basket");
        assertEq(third.feePaid, 0, "epoch 3: but is still under the high-water mark, so no fee");
        assertEq(_shares(curator), feeShares, "epoch 3: no new fee shares");
        assertEq(charter.highWaterMark(curator), highWaterMark, "the mark moves only on an epoch that paid a fee");
    }

    function test_parLite_highWaterMarkStartsAtNavPerShareWhenCuratorFirstOpens() public {
        assertEq(charter.highWaterMark(curator), 0, "no epoch has opened for the curator yet");

        vm.prank(alice);
        charter.deposit(SEED, SEED, 0, alice);

        assertEq(
            charter.highWaterMark(curator),
            charter.nav() * ParLite.WAD / charter.totalShares(),
            "the first epoch starts the curator's mark at today's NAV per share"
        );
    }

    function test_parLite_aumCapGrowsAfterNonNegativeAlphaAndFreezesAfterNegative() public {
        _seedVault();
        PayTerms memory pay = charter.mandate().pay;
        assertEq(charter.aumCap(), pay.aumCapBase, "a curator with no record starts at the base cap");

        vm.expectPartialRevert(ICharter.AumCapExceeded.selector);
        charter.deposit(2_000e18, 2_000e18, 0, address(this));

        _washVolume(20, 5e18);
        _syncOracleToSpot();
        _endEpoch();
        assertGe(charter.settleEpoch().alpha, 0, "epoch 1 closes with alpha >= 0");
        assertEq(charter.aumCap(), uint256(pay.aumCapBase) + pay.aumCapStep, "the cap rises one step");

        _swapOnCharter(true, 40e18);
        _syncOracleToSpot();
        _endEpoch();
        assertLt(charter.settleEpoch().alpha, 0, "epoch 2 closes with alpha < 0");
        assertEq(charter.aumCap(), uint256(pay.aumCapBase) + pay.aumCapStep, "the cap is frozen by the losing epoch");

        _washVolume(5, 1e18);
        _syncOracleToSpot();
        _endEpoch();
        assertGe(charter.settleEpoch().alpha, 0, "epoch 3 closes with alpha >= 0");
        assertEq(charter.aumCap(), uint256(pay.aumCapBase) + 2 * uint256(pay.aumCapStep), "the cap grows again");
        assertEq(charter.trackRecord(curator).length, 3, "every epoch is on the curator's record");
    }

    function test_parLite_settleEpochIsPermissionlessAndOnlyAfterEpochEnds() public {
        _seedVault();

        vm.prank(stranger);
        vm.expectPartialRevert(ICharter.EpochNotEnded.selector);
        charter.settleEpoch();

        _endEpoch();
        vm.prank(stranger);
        charter.settleEpoch();
        assertEq(charter.trackRecord(curator).length, 1, "a stranger settled the ended epoch");

        vm.prank(stranger);
        vm.expectPartialRevert(ICharter.EpochNotEnded.selector);
        charter.settleEpoch();
        assertEq(charter.trackRecord(curator).length, 1, "the next epoch cannot be settled early");
    }

    function test_parLite_settleEpochBeforeFirstDepositRevertsNoEpoch() public {
        _endEpoch();

        vm.prank(stranger);
        vm.expectRevert(ICharter.NoEpoch.selector);
        charter.settleEpoch();
        assertEq(charter.trackRecord(curator).length, 0, "nothing was recorded for an unfunded vault");
    }

    function test_parLite_mandateChangeMidEpochDoesNotRepriceIt() public {
        _seedVault();
        PayTerms memory agreed = charter.mandate().pay;
        Mandate memory next = charter.mandate();
        next.pay.perfFeeBps = 5_000;
        next.pay.aumCapBase = 10_000e18;

        vm.prank(owner);
        charter.proposeMandate(next);
        vm.warp(block.timestamp + TIMELOCK);
        charter.executeMandate();

        assertEq(charter.mandate().pay.perfFeeBps, 5_000, "the new mandate applies");
        assertEq(charter.epoch().pay.perfFeeBps, agreed.perfFeeBps, "the running epoch keeps the fee it opened with");
        assertEq(charter.aumCap(), agreed.aumCapBase, "and the cap it opened with");

        _endEpoch();
        charter.settleEpoch();
        assertEq(charter.epoch().pay.perfFeeBps, 5_000, "the next epoch opens on the new terms");
    }
}

/// @notice Par-lite pay rules at the library boundary, with literal numbers and no pool. Every epoch opens
/// on a 100/100 basket over 200 shares at a 10% performance fee.
contract ParLiteScoringTest is Test {
    uint256 internal constant SUPPLY = 200e18;

    OraclePrice internal parity;
    /// 4 currency1 per currency0: sqrtPriceX96 is exactly 2 * 2^96, so values come out exact.
    OraclePrice internal fourToOne;

    function setUp() public {
        parity = OraclePriceLib.read(new MockOracle(Constants.SQRT_PRICE_1_1), 1 hours);
        fourToOne = OraclePriceLib.read(new MockOracle(uint160(2 << 96)), 1 hours);
    }

    function _settle(OraclePrice price, uint256 nav, uint256 highWaterMark) internal pure returns (Settlement memory) {
        EpochState memory epoch = EpochState({
            startedAt: 0,
            endsAt: 1 days,
            rebalances: 0,
            curator: address(0xC0),
            pay: PayTerms({perfFeeBps: 1_000, aumCapBase: 0, aumCapStep: 0}),
            hodl: HodlBasket({amount0: 100e18, amount1: 100e18, shares: SUPPLY}),
            fees0: 0,
            fees1: 0
        });
        return ParLite.settle(epoch, EpochClose({nav: nav, supply: SUPPLY, price: price, highWaterMark: highWaterMark}));
    }

    function test_parLite_feeOnlyAboveHighWaterMark() public view {
        Settlement memory first = _settle(parity, 220e18, 1e18);
        assertEq(first.record.feePaid, 2e18, "NAV/share 1.10 over a 1.0 mark and HODL: 10% of 0.10 on 200 shares");
        assertEq(first.highWaterMark, 1.09e18, "the mark moves to post-fee NAV/share: 1.10 - 0.01");

        Settlement memory second = _settle(parity, 212e18, first.highWaterMark);
        assertGt(second.record.alpha, 0, "NAV/share 1.06 beats HODL again");
        assertEq(second.record.feePaid, 0, "but is below the 1.09 mark: no fee");
        assertEq(second.feeShares, 0, "and no fee shares");
        assertEq(second.highWaterMark, first.highWaterMark, "the mark moves only on an epoch that paid a fee");

        Settlement memory third = _settle(parity, 230e18, second.highWaterMark);
        uint256 feePerShare = (1.15e18 - 1.09e18) / 10;
        assertEq(third.record.feePaid, feePerShare * 200, "the fee is charged only on NAV/share above the mark");
        assertEq(
            third.feeShares,
            SUPPLY * feePerShare / (1.15e18 - feePerShare),
            "minted shares dilute NAV/share by exactly the fee"
        );
    }

    function test_parLite_trailingHodlPaysNothingAtANewHigh() public view {
        Settlement memory s = _settle(fourToOne, 480e18, 1e18);

        assertEq(s.record.hodlEnd, 500e18, "holding 100/100 is worth 500 once currency0 is worth 4");
        assertEq(s.record.alpha, -20e18, "NAV/share 2.4 is far above the 1.0 mark but trails HODL by 20");
        assertEq(s.record.feePaid, 0, "trailing HODL pays nothing, whatever the mark");
        assertEq(s.highWaterMark, 1e18, "and leaves the mark where it was");
    }
}
