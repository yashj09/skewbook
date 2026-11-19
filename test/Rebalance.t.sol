// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Position} from "@uniswap/v4-core/src/libraries/Position.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {LiquidityAmounts} from "@uniswap/v4-core/test/utils/LiquidityAmounts.sol";

import {SwapLeg} from "../src/interfaces/ICharter.sol";
import {Mandate, MandateLib, SwapVenue} from "../src/libraries/MandateLib.sol";
import {EpochState} from "../src/libraries/ParLite.sol";
import {Holdings} from "../src/libraries/ShareMath.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice The rebalance through the public surface: one unlock that collects fees, moves the whole position,
/// optionally trades on the mandate's venue, redeploys idle claims and settles against claims without moving
/// an ERC-20.
contract RebalanceTest is CharterFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    function test_rebalance_movesTheWholePositionToTheNewRange() public {
        _fundVault();
        Holdings memory before = charter.holdings();
        uint256 navBefore = charter.nav();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();

        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, _noSwap());

        Holdings memory h = charter.holdings();
        assertEq(h.tickLower, tickLower, "the vault's range is the curator's");
        assertEq(h.tickUpper, tickUpper, "on both sides");
        assertEq(_liquidityAt(before.tickLower, before.tickUpper), 0, "nothing is left on the old range");
        assertGt(h.liquidity, before.liquidity, "the same tokens buy more liquidity on a narrower range");
        assertLt(h.idle0 + h.idle1, SEED / 1e9, "a centred re-range at the same spot leaves only dust idle");
        assertLe(charter.nav(), navBefore, "rounding goes to the pool, never to the vault's books");
        assertApproxEqAbs(charter.nav(), navBefore, 10, "a swapless re-range at the oracle price keeps NAV");
        assertEq(charter.epoch().rebalances, 1, "and spends one rebalance of the budget");
    }

    function test_rebalance_redeploysIdleClaims() public {
        vm.prank(alice);
        charter.deposit(SEED, SEED / 2, 0, alice);
        Holdings memory before = charter.holdings();
        assertGt(before.idle0, SEED / 3, "a lopsided first deposit leaves currency0 idle");

        // Wholly above spot: the new range takes currency0 only, from the old position and the idle claims.
        vm.prank(curator);
        charter.rebalance(60, 1_260, _noSwap());

        Holdings memory h = charter.holdings();
        assertGt(h.liquidity, 0, "the range above spot is funded");
        assertLt(h.idle0, 1e9, "every idle currency0 claim went into it");
        assertApproxEqAbs(h.idle1, SEED / 2, 1e9, "and currency1, which that range cannot use, is idle");
    }

    function test_rebalance_collectsFeesIntoTheEpoch() public {
        _seedVault();
        _washVolume(5, 10e18);
        EpochState memory e = charter.epoch();
        assertEq(e.fees0 + e.fees1, 0, "fees accrue in the position until something collects them");

        _afterCooldown();
        _syncOracleToSpot();
        _rebalanceAroundSpot();

        e = charter.epoch();
        assertGt(e.fees0, 0, "the remove booked currency0 fees into the epoch");
        assertGt(e.fees1, 0, "and currency1 fees");
    }

    function test_rebalance_movesNoErc20() public {
        _fundVault();
        uint256 manager0 = currency0.balanceOf(address(poolManager));
        uint256 manager1 = currency1.balanceOf(address(poolManager));

        _rebalanceAroundSpot();

        assertEq(currency0.balanceOf(address(charter)), 0, "the hook holds no currency0");
        assertEq(currency1.balanceOf(address(charter)), 0, "nor currency1");
        assertEq(currency0.balanceOf(address(poolManager)), manager0, "the deltas netted into claims");
        assertEq(currency1.balanceOf(address(poolManager)), manager1, "with no transfer either way");
    }

    function test_rebalance_cooldownBetweenRebalances() public {
        _seedVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();

        vm.expectRevert(abi.encodeWithSelector(MandateLib.Cooldown.selector, uint48(block.timestamp + 1 hours)));
        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, _noSwap());
    }

    function test_rebalance_overdueEpochMustBeSettledFirst() public {
        _seedVault();
        _endEpoch();
        uint48 endsAt = charter.epoch().endsAt;
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();

        vm.expectRevert(abi.encodeWithSelector(MandateLib.EpochOverdue.selector, endsAt));
        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, _noSwap());

        vm.prank(stranger);
        charter.settleEpoch();
        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, _noSwap());
        assertEq(charter.epoch().rebalances, 1, "the rebalance counts against the new epoch's budget");
    }

    function test_rebalance_noEpochBeforeTheFirstDeposit() public {
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();

        vm.expectRevert(abi.encodeWithSelector(MandateLib.EpochOverdue.selector, uint48(0)));
        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, _noSwap());
    }

    // ---------------------------------------------------------------- swap leg

    function test_swapLeg_tradesOnTheVenueWithinMaxLoss() public {
        _seedVault();
        _afterCooldown();
        (uint256 before0, uint256 before1) = _vaultAmounts();
        int24 charterSpot = _spotTick();
        (, int24 venueSpot,,) = poolManager.getSlot0(venueKey.toId());
        uint128 amountIn = 0.05e18;

        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, SwapLeg({zeroForOne: true, amountIn: amountIn}));

        (uint256 after0, uint256 after1) = _vaultAmounts();
        assertApproxEqAbs(before0 - after0, amountIn, 2, "the vault paid the leg's currency0");
        assertGt(after1, before1, "and received currency1 for it");
        uint256 valueIn = _quote(amountIn, 0);
        uint256 valueOut = after1 - before1;
        assertGe(
            valueOut * 10_000, valueIn * (10_000 - charter.mandate().maxLossBps), "inside maxLossBps at the oracle"
        );
        (, int24 venueSpotAfter,,) = poolManager.getSlot0(venueKey.toId());
        assertLt(venueSpotAfter, venueSpot, "the trade moved the venue");
        assertEq(_spotTick(), charterSpot, "and not Charter's own pool");
    }

    function test_swapLeg_swaplessMandateRefusesASwap() public {
        Mandate memory swapless = _defaultMandate();
        swapless.venue = SwapVenue({fee: 0, tickSpacing: 0, hooks: IHooks(address(0))});
        charter = _deployCharter(swapless, 0x5555);
        charterKey = charter.poolKey();
        _approveCharter(alice);
        _fundVault();
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();

        vm.expectRevert(MandateLib.SwapLegNotAllowed.selector);
        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, SwapLeg({zeroForOne: true, amountIn: 1}));

        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, _noSwap());
        assertEq(charter.epoch().rebalances, 1, "a swapless mandate still re-ranges");
    }

    /// @dev Idle claims plus the position's amounts at spot, computed here and not by the code under test.
    function _vaultAmounts() internal view returns (uint256 amount0, uint256 amount1) {
        Holdings memory h = charter.holdings();
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(charterKey.toId());
        (amount0, amount1) = LiquidityAmounts.getAmountsForLiquidity(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(h.tickLower),
            TickMath.getSqrtPriceAtTick(h.tickUpper),
            h.liquidity
        );
        amount0 += h.idle0;
        amount1 += h.idle1;
    }

    function _liquidityAt(int24 tickLower, int24 tickUpper) internal view returns (uint128) {
        return poolManager.getPositionLiquidity(
            charterKey.toId(), Position.calculatePositionKey(address(charter), tickLower, tickUpper, bytes32(0))
        );
    }
}
