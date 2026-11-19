// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "forge-std/interfaces/IERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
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
    Settlement,
    Tenure,
    Tranche
} from "../src/libraries/ParLite.sol";
import {MockOracle} from "../src/oracles/MockOracle.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice Curator pay through the hook: nothing for trailing HODL, nothing until a loss against the
/// tenure's basket is re-earned, pay for beating HODL in a falling market, a fresh tenure per curator,
/// capacity from the record, epochs that exist only once funded and keep the terms they opened with.
contract ParLiteTest is CharterFixture {
    function test_parLite_curatorEarnsNothingWhileTrailingHodl() public {
        _fundVault();
        uint256 navStart = charter.nav();

        _swapOnCharter(false, 40e18);
        _syncOracleToSpot();
        _endEpoch();
        EpochRecord memory record = charter.settleEpoch();

        assertGt(record.navEnd, navStart, "currency0 rallied: NAV is at a new high, which a share-price mark would pay");
        assertLt(record.alpha, 0, "but the vault sold into the rally and trails holding the opening basket");
        assertEq(record.feePaid, 0, "so no performance fee is charged");
        assertEq(_shares(curator), 0, "and no fee shares are minted");
        assertEq(charter.escrow().length, 0, "or escrowed");
    }

    /// @dev A loss that wipes out a paid gain takes its escrowed fee with it and returns the mark to
    /// parity; the part of the loss below parity must still be re-earned before any fee.
    function test_parLite_lossAgainstHodlMustBeReEarnedBeforeAnyFee() public {
        _fundVault();

        _washVolume(20, 5e18);
        _syncOracleToSpot();
        _endEpoch();
        EpochRecord memory first = charter.settleEpoch();
        uint256 feeShares = _escrowed(curator);
        assertGt(first.alpha, 0, "epoch 1: fees at a flat price beat HODL");
        assertGt(first.feePaid, 0, "epoch 1: the curator is paid on the outperformance");
        assertGt(feeShares, 0, "epoch 1: the fee is escrowed as shares");
        assertGt(charter.tenure().relativeHighWaterMark, ParLite.WAD, "epoch 1: the mark moves above parity");

        _swapOnCharter(true, 40e18);
        _syncOracleToSpot();
        _endEpoch();
        EpochRecord memory second = charter.settleEpoch();
        assertLt(second.ratioChange, 0, "epoch 2: a price move costs the vault against the basket");
        assertLt(second.alpha, 0, "epoch 2: and leaves it behind HODL over the tenure");
        assertGt(second.drawdown, 0, "epoch 2: the ratio closes below the mark");
        assertEq(_escrowed(curator), 0, "epoch 2: the gain the fee paid for is gone, and so is the fee");
        assertApproxEqAbs(
            charter.tenure().relativeHighWaterMark, ParLite.WAD, 2, "epoch 2: the mark falls back to parity"
        );

        _washVolume(5, 1e18);
        _syncOracleToSpot();
        _endEpoch();
        EpochRecord memory third = charter.settleEpoch();
        assertGt(third.ratioChange, 0, "epoch 3: the vault gains on the basket");
        assertGt(third.drawdown, 0, "epoch 3: but is still behind HODL");
        assertEq(third.feePaid, 0, "epoch 3: so no fee");
        assertEq(charter.escrow().length, 0, "epoch 3: nothing escrowed");
        assertApproxEqAbs(charter.tenure().relativeHighWaterMark, ParLite.WAD, 2, "the mark stays at parity");
    }

    /// @dev Fault 3 of a share-price high-water mark: in a falling market NAV per share never regains the
    /// level it started at, so a curator who loses less than holding would have is never paid.
    function test_parLite_fallingMarketBeatingHodlIsPaid() public {
        _fundVault();
        uint256 navPerShareAtStart = charter.nav() * ParLite.WAD / charter.totalShares();

        _washVolume(20, 5e18);
        _swapOnCharter(true, 2e18);
        _syncOracleToSpot();
        _endEpoch();
        uint256 supply = charter.totalShares();
        EpochRecord memory record = charter.settleEpoch();

        assertLt(record.navEnd * ParLite.WAD / supply, navPerShareAtStart, "currency0 fell: NAV per share is down");
        assertGt(record.alpha, 0, "but the vault's fees beat what holding the basket lost");
        assertGt(record.feePaid, 0, "so the curator is paid");
        assertGt(_escrowed(curator), 0, "in escrowed fee shares");
        assertLe(record.feePaid * 10_000, uint256(record.alpha) * charter.epoch().pay.perfFeeBps, "on the excess only");
    }

    function test_parLite_tenureStartsAtParityOnTheFirstDeposit() public {
        Tenure memory before = charter.tenure();
        assertEq(before.basket.shares, 0, "no tenure before the first deposit");
        assertEq(before.relativeHighWaterMark, 0);

        vm.prank(alice);
        charter.deposit(SEED, SEED, 0, alice);

        Tenure memory t = charter.tenure();
        assertEq(t.basket.shares, charter.totalShares(), "the basket backs the whole supply, dead shares included");
        assertApproxEqAbs(
            _quote(t.basket.amount0, t.basket.amount1), charter.nav(), 2, "and is what the vault holds at the oracle"
        );
        assertEq(t.relativeHighWaterMark, ParLite.WAD, "so the tenure starts at parity");
        assertEq(t.ratioAtOpen, ParLite.WAD);
    }

    function test_parLite_curatorChangeStartsAFreshTenure() public {
        _fundVault();
        Tenure memory first = charter.tenure();
        _swapOnCharter(true, 40e18);
        _syncOracleToSpot();

        address successor = makeAddr("successor");
        Mandate memory next = charter.mandate();
        next.curator = successor;
        vm.prank(owner);
        charter.proposeMandate(next);
        vm.warp(block.timestamp + TIMELOCK);
        charter.executeMandate();
        _endEpoch();
        EpochRecord memory last = charter.settleEpoch();
        assertLt(last.alpha, 0, "the outgoing curator leaves the vault behind their basket");

        Tenure memory t = charter.tenure();
        assertNotEq(abi.encode(t.basket), abi.encode(first.basket), "the successor is benchmarked on a new basket");
        assertEq(t.basket.shares, charter.totalShares(), "today's holdings for today's supply");
        assertApproxEqAbs(_quote(t.basket.amount0, t.basket.amount1), charter.nav(), 2, "worth today's NAV");
        assertEq(t.relativeHighWaterMark, ParLite.WAD, "from parity, not the predecessor's mark");
        assertEq(t.ratioAtOpen, ParLite.WAD, "nor the predecessor's loss");

        _washVolume(20, 5e18);
        _syncOracleToSpot();
        _endEpoch();
        EpochRecord memory own = charter.settleEpoch();
        assertGt(own.feePaid, 0, "beating the new basket pays the successor at once");
        assertGt(_escrowed(successor), 0, "in escrowed fee shares");
        assertEq(charter.trackRecord(curator).length, 1, "the predecessor's record stays");
        assertEq(charter.trackRecord(successor).length, 1, "and the successor has its own");
    }

    function test_parLite_aumCapGrowsWhenTheRatioRisesAndFreezesOtherwise() public {
        _fundVault();
        PayTerms memory pay = charter.mandate().pay;
        assertEq(charter.aumCap(), pay.aumCapBase, "a curator with no record starts at the base cap");

        vm.expectPartialRevert(ICharter.AumCapExceeded.selector);
        charter.deposit(2_000e18, 2_000e18, 0, address(this));

        _washVolume(20, 5e18);
        _syncOracleToSpot();
        _endEpoch();
        assertGt(charter.settleEpoch().ratioChange, 0, "epoch 1: the ratio rises");
        assertEq(charter.aumCap(), uint256(pay.aumCapBase) + pay.aumCapStep, "the cap rises one step");

        _swapOnCharter(true, 40e18);
        _syncOracleToSpot();
        _endEpoch();
        assertLt(charter.settleEpoch().ratioChange, 0, "epoch 2: the ratio falls");
        assertEq(charter.aumCap(), uint256(pay.aumCapBase) + pay.aumCapStep, "the cap is frozen by the losing epoch");

        _washVolume(5, 1e18);
        _syncOracleToSpot();
        _endEpoch();
        assertGt(charter.settleEpoch().ratioChange, 0, "epoch 3: the ratio rises, unpaid");
        assertEq(charter.aumCap(), uint256(pay.aumCapBase) + 2 * uint256(pay.aumCapStep), "the cap grows again");
        assertEq(charter.trackRecord(curator).length, 3, "every epoch is on the curator's record");
    }

    /// @dev Regression for the review's idle-curator cap (reviewer C): a funded vault nobody touches scores
    /// `ratioChange == 0` exactly every epoch, which used to add a cap step each time.
    function test_parLite_anIdleCuratorEarnsNoCapacity() public {
        _fundVault();
        uint256 capBefore = charter.aumCap();
        for (uint256 i; i < 10; i++) {
            _endEpoch();
            assertEq(charter.settleEpoch().ratioChange, 0, "an untouched vault holds its ratio exactly");
        }
        assertEq(charter.aumCap(), capBefore, "ten idle epochs add nothing to the cap");
        assertEq(charter.trackRecord(curator).length, 10, "though every one is on the record");
    }

    /// @dev Regression for the review's dust-vault cap (reviewer B): a curator seeds 2,000 wei of currency0,
    /// which no range can use, so the basket is exactly what the vault holds whatever the market does.
    function test_parLite_anIdleDustVaultEarnsNoCapacityWhateverTheMarketDoes() public {
        uint256 capBefore = charter.aumCap();
        IERC20(Currency.unwrap(currency0)).transfer(curator, 2_000);
        _approveCharter(curator);
        vm.prank(curator);
        charter.deposit(2_000, 0, 0, curator);
        assertEq(charter.holdings().liquidity, 0, "nothing is deployed");

        for (uint256 i; i < 10; i++) {
            oracle.setTick(int24(int256(i) * 500 - 2_500));
            _endEpoch();
            assertEq(charter.settleEpoch().ratioChange, 0, "the ratio cannot move");
        }
        assertEq(charter.aumCap(), capBefore, "ten do-nothing epochs on 2,000 wei add nothing to the cap");
    }

    function test_parLite_settleEpochIsPermissionlessAndOnlyAfterEpochEnds() public {
        _fundVault();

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
        _fundVault();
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

/// @notice Par-lite pay rules at the library boundary, with literal numbers and no pool. The tenure's basket
/// is 100/100 over 200 shares, struck at parity, so it was worth 1.0 a share; the fee is 10%. Every epoch
/// settles with no escrow, so these pin the fee rule alone; the clawback has its own suites.
contract ParLiteScoringTest is Test {
    uint256 internal constant SUPPLY = 200e18;

    OraclePrice internal parity;
    /// 4 currency1 per currency0: sqrtPriceX96 is exactly 2 * 2^96, so values come out exact.
    OraclePrice internal fourToOne;

    function setUp() public {
        parity = OraclePriceLib.read(new MockOracle(Constants.SQRT_PRICE_1_1), 1 hours);
        fourToOne = OraclePriceLib.read(new MockOracle(uint160(2 << 96)), 1 hours);
    }

    /// @dev Closes an epoch on the tenure's basket, carrying the mark and the opening ratio from `previous`.
    function _settle(OraclePrice price, uint256 nav, uint256 supply, Settlement memory previous)
        internal
        pure
        returns (Settlement memory)
    {
        EpochState memory epoch = EpochState({
            index: 0,
            startedAt: 0,
            endsAt: 1 days,
            rebalances: 0,
            curator: address(0xC0),
            pay: PayTerms({perfFeeBps: 1_000, aumCapBase: 0, aumCapStep: 0, vestEpochs: 7, settlementGrace: 1 hours}),
            fees0: 0,
            fees1: 0
        });
        Tenure memory tenure = Tenure({
            basket: HodlBasket({amount0: 100e18, amount1: 100e18, shares: SUPPLY}),
            relativeHighWaterMark: previous.relativeHighWaterMark,
            ratioAtOpen: previous.ratio
        });
        return
            ParLite.settle(epoch, tenure, new Tranche[](0), EpochClose({nav: nav, supply: supply, price: price, at: 0}));
    }

    function _start() internal pure returns (Settlement memory s) {
        s.relativeHighWaterMark = 1e18;
        s.ratio = 1e18;
    }

    function test_parLite_feeOnlyOnNewHighsOfNavOverHodl() public view {
        Settlement memory first = _settle(parity, 220e18, SUPPLY, _start());
        assertEq(first.record.feePaid, 2e18, "ratio 1.10 over a parity mark: 10% of 0.10 on 200 shares of HODL");
        assertEq(first.relativeHighWaterMark, 1.09e18, "the mark moves to the post-fee ratio: 1.10 - 0.01");

        // The fee shares are now part of the supply the basket is scaled to.
        uint256 supply = SUPPLY + first.feeShares;
        Settlement memory second = _settle(parity, supply * 106 / 100 + 1, supply, first);
        assertEq(second.record.ratioChange, -0.03e18, "the ratio slips from 1.09 to 1.06");
        assertGt(second.record.alpha, 0, "which still beats HODL");
        assertEq(second.record.feePaid, 0, "but is below the 1.09 mark: no fee");
        assertEq(second.feeShares, 0, "and no fee shares");
        assertEq(second.relativeHighWaterMark, 1.09e18, "the mark moves only on an epoch that paid a fee");

        uint256 nav = supply * 115 / 100 + 1;
        Settlement memory third = _settle(parity, nav, supply, second);
        uint256 feePaid = supply * 6 / 1_000;
        assertEq(third.record.feePaid, feePaid, "10% of the 0.06 the ratio rose above the mark, per share of HODL");
        assertEq(third.feeShares, supply * feePaid / (nav - feePaid), "minted shares are worth the fee at NAV");
        assertEq(third.relativeHighWaterMark, 1.144e18, "and the mark moves to 1.15 - 0.006");
    }

    function test_parLite_trailingHodlPaysNothingAtANewHigh() public view {
        Settlement memory s = _settle(fourToOne, 480e18, SUPPLY, _start());

        assertEq(s.record.hodlEnd, 500e18, "holding 100/100 is worth 500 once currency0 is worth 4");
        assertEq(s.record.alpha, -20e18, "NAV/share 2.4 is far above the 1.0 a share started at but trails HODL by 20");
        assertEq(s.record.feePaid, 0, "trailing HODL pays nothing, however high NAV per share is");
        assertEq(s.relativeHighWaterMark, 1e18, "and leaves the mark where it was");
    }

    function test_parLite_beatingHodlInAFallPaysBelowTheStartingShareValue() public view {
        Settlement memory start = _start();
        Settlement memory s = _settle(fourToOne, 525e18, SUPPLY, start);
        assertEq(s.record.feePaid, 2.5e18, "at 4:1 the vault beats the 500 basket by 25");

        uint256 supply = SUPPLY + s.feeShares;
        Settlement memory fall = _settle(parity, supply * 1_100 / 1_000 + 1, supply, s);
        assertLt(
            fall.record.navEnd * 1e18 / supply, 2.6e18, "currency0 falls back to 1: NAV per share is far below its peak"
        );
        assertGt(fall.record.feePaid, 0, "but the ratio rose from 1.045 to 1.10, so the curator is paid");
    }
}
