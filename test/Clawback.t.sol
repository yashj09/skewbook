// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

import {Mandate} from "../src/libraries/MandateLib.sol";
import {EpochRecord, ParLite, Tranche} from "../src/libraries/ParLite.sol";
import {Holdings, ShareMath, Slice} from "../src/libraries/ShareMath.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice Fee clawback through the hook. A fee waits in escrow as shares Charter holds; a gain the vault
/// gives back burns its fee; a fee held through its term is released whole to the curator who earned it;
/// LPs withdraw against the whole supply meanwhile; a curator change moves nothing; and the escrow never
/// outgrows `ParLite.MAX_VEST_EPOCHS`, so a settlement's gas is bounded.
contract ClawbackTest is CharterFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    /// Measured at about 0.70M gas for a settlement that releases one tranche and pays one with twelve live,
    /// and 0.62M for a clawback through all twelve. The bound leaves room for drift, not for another order.
    uint256 internal constant SETTLEMENT_GAS_BOUND = 1_500_000;

    address internal bob = makeAddr("bob");
    address internal successor = makeAddr("successor");

    function setUp() public override {
        super.setUp();
        _fund(bob, 1_000e18);
    }

    /// @dev Wash volume at a flat price: the fees beat HODL, so the epoch pays.
    function _paidEpoch() internal returns (EpochRecord memory record) {
        _washVolume(20, 5e18);
        _syncOracleToSpot();
        _endEpoch();
        record = charter.settleEpoch();
        assertGt(record.feePaid, 0, "the epoch paid a fee");
    }

    /// @dev Sells currency0 into Charter's pool and marks the oracle there: the vault, being an LP, falls
    /// behind the basket it would otherwise have held.
    function _losingEpoch(uint256 amountIn) internal returns (EpochRecord memory) {
        _swapOnCharter(true, amountIn);
        _syncOracleToSpot();
        _endEpoch();
        return charter.settleEpoch();
    }

    function _vestIn(uint8 epochs) internal {
        Mandate memory m = charter.mandate();
        m.pay.vestEpochs = epochs;
        _replaceMandate(m);
    }

    function _handOverToSuccessor() internal {
        Mandate memory next = charter.mandate();
        next.curator = successor;
        _replaceMandate(next);
    }

    // ---------------------------------------------------------------- the clawback

    function test_clawback_feePaidAtAPeakAndFullyGivenBackIsFullyBurned() public {
        uint256 aliceShares = _fundVault();
        _paidEpoch();
        uint256 fee = _escrowed(curator);
        uint256 supplyAtPeak = charter.totalShares();
        assertEq(_shares(address(charter)), fee, "the fee waits in Charter's own balance");
        assertEq(_shares(curator), 0, "not the curator's");

        EpochRecord memory drop = _losingEpoch(40e18);

        assertLt(drop.alpha, 0, "the vault ends behind HODL");
        assertEq(_escrowed(curator), 0, "the whole fee is burned");
        assertEq(charter.escrow().length, 0);
        assertEq(_shares(address(charter)), 0, "Charter holds no shares");
        assertEq(_shares(curator), 0, "and the curator keeps none");
        assertEq(charter.totalShares(), supplyAtPeak - fee, "the burned shares leave the supply");
        assertEq(charter.totalShares(), aliceShares + ShareMath.DEAD_SHARES, "only the LPs' own shares remain");
        assertGe(charter.tenure().relativeHighWaterMark, ParLite.WAD, "the mark stops at parity");
    }

    function test_clawback_feeOnAGainPartlyGivenBackIsPartlyBurned() public {
        _fundVault();
        _paidEpoch();
        Tranche memory paid = charter.escrow()[0];
        uint256 supplyAtPeak = charter.totalShares();

        EpochRecord memory dip = _losingEpoch(12e18);

        uint256 r = ParLite.ratio(dip.navEnd, dip.hodlEnd);
        assertGt(r, paid.m0, "the vault gave back part of the gain the fee paid for");
        assertLt(r, paid.m1, "not all of it");
        uint256 burned = FullMath.mulDivRoundingUp(paid.shares, paid.m1 - r, paid.m1 - paid.m0);
        assertGt(burned, 0);
        assertLt(burned, paid.shares);
        assertEq(_escrowed(curator), paid.shares - burned, "(m1 - r) / (m1 - m0) of the tranche is burned");
        assertEq(charter.totalShares(), supplyAtPeak - burned, "and leaves the supply");
        assertEq(
            charter.tenure().relativeHighWaterMark,
            charter.tenure().ratioAtOpen,
            "the mark falls to the ratio the burn left, where the next epoch opens"
        );
        assertEq(charter.escrow()[0].m1, charter.tenure().relativeHighWaterMark, "the tranche now pays up to there");

        _endEpoch();
        EpochRecord memory same = charter.settleEpoch();
        assertEq(same.feePaid, 0, "an unchanged vault pays nothing for the lift the burn gave the LPs");
        assertEq(_escrowed(curator), paid.shares - burned, "and burns nothing more");
    }

    function test_clawback_feeHeldThroughItsTermIsReleasedWhole() public {
        _vestIn(2);
        _fundVault();
        _paidEpoch();
        uint256 fee = _escrowed(curator);
        Tranche memory paid = charter.escrow()[0];
        assertEq(paid.epoch, 0, "the tranche records the epoch that paid it");
        assertEq(paid.vestsAt, 2, "and vests two settlements later");

        _endEpoch();
        charter.settleEpoch();
        assertEq(_escrowed(curator), fee, "held through the first");
        assertEq(_shares(curator), 0);

        uint256 supply = charter.totalShares();
        _endEpoch();
        charter.settleEpoch();
        assertEq(_shares(curator), fee, "released whole at the second");
        assertEq(charter.escrow().length, 0);
        assertEq(_shares(address(charter)), 0);
        assertEq(charter.totalShares(), supply, "a release mints and burns nothing");

        vm.prank(curator);
        (uint256 out0, uint256 out1) = charter.withdraw(fee, 0, 0, curator);
        assertGt(_quote(out0, out1), 0, "the curator withdraws released shares like any LP");

        _losingEpoch(40e18);
        assertEq(charter.escrow().length, 0, "and a later fall has nothing of theirs to burn");
    }

    // ---------------------------------------------------------------- LPs during escrow

    /// @dev Escrowed shares are ordinary shares the hook holds. An LP's withdraw is their slice of every
    /// holding over the whole supply, escrow included, exactly as if the curator held the fee shares; after
    /// a clawback the supply is smaller and the same shares take out more.
    function testFuzz_clawback_withdrawDuringEscrowPaysTheSliceOfTheWholeSupply(uint256 shares, bool clawedBack)
        public
    {
        _fundVault();
        vm.prank(bob);
        charter.deposit(50e18, 50e18, 0, bob);
        _paidEpoch();
        if (clawedBack) _losingEpoch(12e18);
        Tranche[] memory before = charter.escrow();
        assertGt(before.length, 0, "a fee is in escrow");

        shares = bound(shares, 1, _shares(alice));
        Holdings memory h = charter.holdings();
        uint256 supply = charter.totalShares();
        uint256 navBefore = charter.nav();
        (uint256 expected0, uint256 expected1) = _sliceAtSpot(h, supply, shares);

        vm.prank(alice);
        (uint256 out0, uint256 out1) = charter.withdraw(shares, 0, 0, alice);

        assertEq(out0, expected0, "currency0: the slice over a supply that counts the escrow");
        assertEq(out1, expected1, "currency1 likewise");
        assertApproxEqAbs(_quote(out0, out1), navBefore * shares / supply, 1e6, "worth that share of NAV");
        assertEq(abi.encode(charter.escrow()), abi.encode(before), "the escrow is untouched by a withdraw");
        assertEq(charter.totalShares(), supply - shares);
    }

    /// @dev An LP who stays gets the clawback; one who left before it does not.
    function test_clawback_burnAccruesToTheSharesStillOutstanding() public {
        _fundVault();
        vm.prank(bob);
        (uint256 bobShares,,) = charter.deposit(50e18, 50e18, 0, bob);
        _paidEpoch();

        uint256 aliceShares = _shares(alice);
        vm.prank(alice);
        charter.withdraw(aliceShares, 0, 0, alice);
        uint256 fee = _escrowed(curator);

        _swapOnCharter(true, 20e18);
        _syncOracleToSpot();
        uint256 supplyAtClose = charter.totalShares();
        _endEpoch();
        uint256 navAtClose = charter.settleEpoch().navEnd;

        uint256 burned = fee - _escrowed(curator);
        assertGt(burned, 0, "the fall claws the fee back");
        assertEq(charter.nav(), navAtClose, "the burn moves no assets");
        assertEq(charter.totalShares(), supplyAtClose - burned, "it only shrinks the supply");
        assertGt(
            FullMath.mulDiv(navAtClose, bobShares, supplyAtClose - burned),
            FullMath.mulDiv(navAtClose, bobShares, supplyAtClose),
            "so bob, who stayed, owns more of the same NAV; alice, who left, gets none of it"
        );
    }

    function _sliceAtSpot(Holdings memory h, uint256 supply, uint256 shares)
        internal
        view
        returns (uint256 amount0, uint256 amount1)
    {
        Slice memory slice = ShareMath.sliceOut(h, supply, shares);
        (uint160 sqrtPriceX96, int24 tick,,) = poolManager.getSlot0(charterKey.toId());
        uint160 lower = TickMath.getSqrtPriceAtTick(h.tickLower);
        uint160 upper = TickMath.getSqrtPriceAtTick(h.tickUpper);
        amount0 = slice.idle0;
        amount1 = slice.idle1;
        if (tick < h.tickLower) {
            amount0 += SqrtPriceMath.getAmount0Delta(lower, upper, slice.liquidity, false);
        } else if (tick < h.tickUpper) {
            amount0 += SqrtPriceMath.getAmount0Delta(sqrtPriceX96, upper, slice.liquidity, false);
            amount1 += SqrtPriceMath.getAmount1Delta(lower, sqrtPriceX96, slice.liquidity, false);
        } else {
            amount1 += SqrtPriceMath.getAmount1Delta(lower, upper, slice.liquidity, false);
        }
    }

    // ---------------------------------------------------------------- curator change

    function test_clawback_curatorChangeNeitherReleasesNorBurnsTheEscrow() public {
        _fundVault();
        _paidEpoch();
        Tranche memory paid = charter.escrow()[0];

        _handOverToSuccessor();
        _endEpoch();
        charter.settleEpoch();
        assertEq(charter.epoch().curator, successor, "the successor's epoch is running");

        Tranche[] memory held = charter.escrow();
        assertEq(held.length, 1, "the outgoing curator's fee is still in escrow");
        assertEq(held[0].curator, curator, "still theirs");
        assertEq(held[0].shares, paid.shares, "none of it burned or released by the hand-over");
        assertEq(held[0].vestsAt, paid.vestsAt, "on its own term");
        assertEq(held[0].m1, ParLite.WAD, "restated so the hand-over is parity on the successor's scale");
        assertEq(_shares(curator), 0);
    }

    function test_clawback_outgoingEscrowIsClawedBackWhenTheVaultFallsUnderTheSuccessor() public {
        _fundVault();
        _paidEpoch();
        _handOverToSuccessor();
        _endEpoch();
        charter.settleEpoch();

        EpochRecord memory drop = _losingEpoch(40e18);
        assertLt(drop.alpha, 0, "the vault falls behind the successor's basket");
        assertEq(_escrowed(curator), 0, "a handed-over fee goes when the gain it paid for does");
        assertEq(_escrowed(successor), 0, "and the successor is paid nothing for the refund");
        assertEq(drop.feePaid, 0);
    }

    function test_clawback_outgoingEscrowVestsToTheOutgoingCurator() public {
        _vestIn(2);
        _fundVault();
        _paidEpoch();
        uint256 fee = _escrowed(curator);
        _handOverToSuccessor();
        _endEpoch();
        charter.settleEpoch();
        _endEpoch();
        charter.settleEpoch();

        assertEq(_shares(curator), fee, "released on its term to the curator who earned it");
        assertEq(_shares(successor), 0, "not to the one running the vault now");
        assertEq(charter.escrow().length, 0);
    }

    // ---------------------------------------------------------------- bounds

    /// @dev Twelve paid epochs on the longest term fill the escrow. A settlement that releases one and pays
    /// one, and a clawback through every tranche at once, both stay under the bound.
    function test_clawback_settlementGasIsBoundedWithTheMostTranches() public {
        _vestIn(ParLite.MAX_VEST_EPOCHS);
        _fundVault();
        for (uint256 k; k < ParLite.MAX_VEST_EPOCHS; k++) {
            _paidEpoch();
            assertEq(charter.escrow().length, k + 1, "one tranche per paid epoch");
        }

        _washVolume(20, 5e18);
        _syncOracleToSpot();
        _endEpoch();
        uint256 start = gasleft();
        charter.settleEpoch();
        uint256 paidAndReleased = start - gasleft();
        assertEq(charter.escrow().length, ParLite.MAX_VEST_EPOCHS, "the oldest vests as the newest is paid");
        assertGt(_shares(curator), 0, "the oldest was released");

        uint256 escrowed = _escrowed(curator);
        _swapOnCharter(true, 80e18);
        _syncOracleToSpot();
        _endEpoch();
        start = gasleft();
        charter.settleEpoch();
        uint256 clawback = start - gasleft();
        assertLt(_escrowed(curator), escrowed, "the fall claws back");

        emit log_named_uint("settlement gas, pay and release at the bound", paidAndReleased);
        emit log_named_uint("settlement gas, clawback through every tranche", clawback);
        assertLt(paidAndReleased, SETTLEMENT_GAS_BOUND);
        assertLt(clawback, SETTLEMENT_GAS_BOUND);
    }
}
