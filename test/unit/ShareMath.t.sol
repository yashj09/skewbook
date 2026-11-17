// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {Holdings, ShareMath, Slice} from "../../src/libraries/ShareMath.sol";

contract ShareMathUnitTest is Test {
    function seed(uint256 amount0, uint256 amount1) external pure returns (uint256) {
        return ShareMath.seedShares(amount0, amount1);
    }

    function test_seedShares_balancedAndSingleSided() public pure {
        assertEq(ShareMath.seedShares(1e18, 1e18), 1e18, "balanced seed: sqrt(a0 * a1)");
        assertEq(ShareMath.seedShares(4e18, 1e18), 2e18, "unbalanced seed: sqrt(a0 * a1)");
        assertEq(ShareMath.seedShares(0, 5e18), 5e18, "single-sided seed falls back to the amount");
        assertEq(ShareMath.seedShares(7e6, 0), 7e6, "on either side");
    }

    function test_seedShares_mustExceedDeadShares() public {
        assertEq(this.seed(1001, 1001), 1001, "one share above the dead shares is enough");
        vm.expectRevert(ShareMath.DepositTooSmall.selector);
        this.seed(1000, 1000);
        vm.expectRevert(ShareMath.DepositTooSmall.selector);
        this.seed(0, 0);
    }

    function testFuzz_firstDepositorCannotTakeEverythingOut(uint112 amount0, uint112 amount1) public view {
        uint256 supply;
        try this.seed(amount0, amount1) returns (uint256 shares) {
            supply = shares;
        } catch {
            return;
        }
        Holdings memory h = Holdings({idle0: amount0, idle1: amount1, liquidity: 0, tickLower: 0, tickUpper: 0});

        Slice memory out = ShareMath.sliceOut(h, supply, supply - ShareMath.DEAD_SHARES);

        assertLe(out.idle0, amount0, "never more than was paid in");
        assertLe(out.idle1, amount1, "never more than was paid in");
        if (amount0 > 0) assertGt(amount0 - out.idle0, 0, "the dead shares keep a claim on currency0");
        if (amount1 > 0) assertGt(amount1 - out.idle1, 0, "the dead shares keep a claim on currency1");
    }

    function testFuzz_depositThenWithdraw_neverReturnsMoreThanPaid(
        uint128 idle0,
        uint128 idle1,
        uint120 liquidity,
        uint256 supply,
        uint256 shares
    ) public pure {
        supply = bound(supply, ShareMath.DEAD_SHARES + 1, type(uint96).max);
        shares = bound(shares, 1, supply * 100);
        Holdings memory h =
            Holdings({idle0: idle0, idle1: idle1, liquidity: liquidity, tickLower: -600, tickUpper: 600});

        Slice memory paid = ShareMath.sliceIn(h, supply, shares);
        Holdings memory after_ = Holdings({
            idle0: h.idle0 + paid.idle0,
            idle1: h.idle1 + paid.idle1,
            liquidity: h.liquidity + paid.liquidity,
            tickLower: -600,
            tickUpper: 600
        });
        Slice memory back = ShareMath.sliceOut(after_, supply + shares, shares);

        assertLe(back.idle0, paid.idle0, "idle0: a round trip never profits");
        assertLe(back.idle1, paid.idle1, "idle1: a round trip never profits");
        assertLe(back.liquidity, paid.liquidity, "liquidity: a round trip never profits");

        assertGe(after_.idle0 * supply, h.idle0 * (supply + shares), "existing shares are not diluted: idle0");
        assertGe(after_.idle1 * supply, h.idle1 * (supply + shares), "existing shares are not diluted: idle1");
        assertGe(
            uint256(after_.liquidity) * supply,
            uint256(h.liquidity) * (supply + shares),
            "existing shares are not diluted: liquidity"
        );
    }

    function test_sharesForBudget_idleVaultIsProportional() public pure {
        Holdings memory h = Holdings({idle0: 100e18, idle1: 50e18, liquidity: 0, tickLower: 0, tickUpper: 0});
        uint256 shares = ShareMath.sharesForBudget(h, 0, 0, 100e18, 10e18, 10e18);
        assertApproxEqAbs(shares, 10e18, 1, "currency0 binds: 10% of the vault for 10% of its currency0");

        Slice memory paid = ShareMath.sliceIn(h, 100e18, shares);
        assertLe(paid.idle0, 10e18, "within budget");
        assertLe(paid.idle1, 5e18, "and the other side pays its proportion");
    }

    function test_sharesForBudget_zeroWhenBudgetCannotCoverRounding() public pure {
        Holdings memory h = Holdings({idle0: 100e18, idle1: 100e18, liquidity: 0, tickLower: 0, tickUpper: 0});
        assertEq(ShareMath.sharesForBudget(h, 0, 0, 100e18, 1, 1e18), 0, "one wei of currency0 buys nothing");
    }

    function testFuzz_sharesForBudget_pullNeverExceedsBudget(
        uint96 idle0,
        uint96 idle1,
        uint96 liquidity,
        int24 tickLower,
        int24 width,
        int24 spotTick,
        uint256 supply,
        uint96 amount0Max,
        uint96 amount1Max
    ) public pure {
        // Wide enough that one unit of liquidity can be worth many token units, which the shave must cover.
        tickLower = int24(bound(tickLower, -800_000, 780_000)) / 60 * 60;
        width = int24(bound(width, 1, 300)) * 60;
        spotTick = int24(bound(spotTick, int256(tickLower) - 2 * width, int256(tickLower) + 3 * width));
        supply = bound(supply, ShareMath.DEAD_SHARES + 1, type(uint96).max);
        Holdings memory h = Holdings({
            idle0: idle0, idle1: idle1, liquidity: liquidity, tickLower: tickLower, tickUpper: tickLower + width
        });

        (uint256 position0, uint256 position1) = _poolCharge(h, spotTick, liquidity);
        uint256 shares = ShareMath.sharesForBudget(h, position0, position1, supply, amount0Max, amount1Max);
        // A budget that would buy more than uint128 liquidity reverts in sliceIn (and in the pool), not here.
        vm.assume(uint256(liquidity) * shares / supply < type(uint128).max);
        Slice memory slice = ShareMath.sliceIn(h, supply, shares);
        (uint256 charge0, uint256 charge1) = _poolCharge(h, spotTick, slice.liquidity);

        assertLe(slice.idle0 + charge0, amount0Max, "currency0 pulled stays inside the budget");
        assertLe(slice.idle1 + charge1, amount1Max, "currency1 pulled stays inside the budget");
    }

    /// @dev What `Pool.modifyLiquidity` charges to add `liquidity` on `h`'s range with the pool at `tick`.
    function _poolCharge(Holdings memory h, int24 tick, uint128 liquidity)
        internal
        pure
        returns (uint256 amount0, uint256 amount1)
    {
        uint160 sqrtLower = TickMath.getSqrtPriceAtTick(h.tickLower);
        uint160 sqrtUpper = TickMath.getSqrtPriceAtTick(h.tickUpper);
        uint160 sqrtSpot = TickMath.getSqrtPriceAtTick(tick);
        if (tick < h.tickLower) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtLower, sqrtUpper, liquidity, true);
        } else if (tick < h.tickUpper) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtSpot, sqrtUpper, liquidity, true);
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtSpot, liquidity, true);
        } else {
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtUpper, liquidity, true);
        }
    }
}
