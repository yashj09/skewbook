// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {OraclePrice, OraclePriceLib} from "../../src/libraries/OraclePrice.sol";
import {Holdings} from "../../src/libraries/ShareMath.sol";
import {Valuation} from "../../src/libraries/Valuation.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

contract ValuationUnitTest is Test {
    MockOracle internal feed;

    function setUp() public {
        feed = new MockOracle(uint160(1 << 96));
    }

    function _priceAt(uint160 sqrtPriceX96) internal returns (OraclePrice) {
        feed.setSqrtPriceX96(sqrtPriceX96);
        return OraclePriceLib.read(feed, 1 hours);
    }

    function _priceAtTick(int24 tick) internal returns (OraclePrice) {
        return _priceAt(TickMath.getSqrtPriceAtTick(tick));
    }

    function _position(uint128 liquidity) internal pure returns (Holdings memory) {
        return Holdings({idle0: 7, idle1: 11, liquidity: liquidity, tickLower: -600, tickUpper: 600});
    }

    function test_quote_exactAtRoundPrices() public {
        assertEq(Valuation.quote(100e18, 100e18, _priceAt(uint160(1 << 96))), 200e18, "at parity, 1 + 1");
        assertEq(Valuation.quote(100e18, 100e18, _priceAt(uint160(2 << 96))), 500e18, "at 4:1, 4 * 100 + 100");
        assertEq(Valuation.quote(3, 0, _priceAt(uint160(1 << 130))), 3 << 68, "sqrtP above 2^128 still prices exactly");
    }

    function test_quote_roundsDown() public {
        OraclePrice price = _priceAtTick(1);
        assertEq(Valuation.quote(1, 0, price), 1, "1.0001 currency1 for one wei of currency0 is worth 1");
        assertEq(Valuation.quote(9_999, 0, price), 9_999, "and 9_999.9999 for 9_999 wei is worth 9_999");
    }

    function test_amountsAt_belowRangeIsAllCurrency0() public {
        Holdings memory h = _position(1e18);
        (uint256 amount0, uint256 amount1) = Valuation.amountsAt(h, _priceAtTick(-1_200));
        assertEq(amount1, h.idle1, "no currency1 in a position priced below its range");
        assertEq(
            amount0 - h.idle0,
            SqrtPriceMath.getAmount0Delta(
                TickMath.getSqrtPriceAtTick(-600), TickMath.getSqrtPriceAtTick(600), 1e18, false
            ),
            "all of the range in currency0"
        );

        (uint256 atLower0, uint256 atLower1) = Valuation.amountsAt(h, _priceAtTick(-600));
        assertEq(atLower0, amount0, "at the lower tick the position is still all currency0");
        assertEq(atLower1, amount1, "with nothing in currency1");
    }

    function test_amountsAt_aboveRangeIsAllCurrency1() public {
        Holdings memory h = _position(1e18);
        (uint256 amount0, uint256 amount1) = Valuation.amountsAt(h, _priceAtTick(1_200));
        assertEq(amount0, h.idle0, "no currency0 in a position priced above its range");
        assertEq(
            amount1 - h.idle1,
            SqrtPriceMath.getAmount1Delta(
                TickMath.getSqrtPriceAtTick(-600), TickMath.getSqrtPriceAtTick(600), 1e18, false
            ),
            "all of the range in currency1"
        );
    }

    function test_amountsAt_insideRangeHoldsBoth() public {
        Holdings memory h = _position(1e18);
        (uint256 amount0, uint256 amount1) = Valuation.amountsAt(h, _priceAt(uint160(1 << 96)));
        assertGt(amount0, h.idle0, "some currency0");
        assertGt(amount1, h.idle1, "and some currency1");
        assertApproxEqAbs(amount0 - h.idle0, amount1 - h.idle1, 1, "a symmetric range at parity splits evenly");
    }

    function test_amountsAt_idleOnlyIgnoresTheRange() public {
        Holdings memory h = Holdings({idle0: 5e18, idle1: 3e18, liquidity: 0, tickLower: 0, tickUpper: 0});
        (uint256 amount0, uint256 amount1) = Valuation.amountsAt(h, _priceAtTick(-50_000));
        assertEq(amount0, 5e18, "idle currency0 as held");
        assertEq(amount1, 3e18, "idle currency1 as held");
        assertEq(Valuation.nav(h, _priceAt(uint160(2 << 96))), 23e18, "5 * 4 + 3");
    }

    /// @dev Re-pricing the position never claims more than the pool would charge to add the same liquidity.
    function testFuzz_amountsAt_neverExceedsWhatThePoolCharges(uint96 liquidity, int24 tick) public {
        tick = int24(bound(tick, -3_000, 3_000));
        Holdings memory h = _position(liquidity);
        (uint256 amount0, uint256 amount1) = Valuation.amountsAt(h, _priceAtTick(tick));
        (uint256 charge0, uint256 charge1) = _poolCharge(h, tick);

        assertLe(amount0 - h.idle0, charge0, "currency0 at most the pool's rounded-up charge");
        assertLe(amount1 - h.idle1, charge1, "currency1 likewise");
        assertLe(charge0 - (amount0 - h.idle0), 1, "and at most one wei below it");
        assertLe(charge1 - (amount1 - h.idle1), 1, "and at most one wei below it");
    }

    function testFuzz_nav_monotoneInPriceForAFixedBasket(
        uint96 idle0,
        uint96 idle1,
        uint96 liquidity,
        int24 tickLower,
        int24 width,
        int24 tickA,
        int24 tickB
    ) public {
        tickLower = int24(bound(tickLower, -100_000, 100_000)) / 60 * 60;
        width = int24(bound(width, 1, 500)) * 60;
        tickA = int24(bound(tickA, -200_000, 200_000));
        tickB = int24(bound(tickB, -200_000, 200_000));
        (int24 low, int24 high) = tickA < tickB ? (tickA, tickB) : (tickB, tickA);
        Holdings memory h = Holdings({
            idle0: idle0, idle1: idle1, liquidity: liquidity, tickLower: tickLower, tickUpper: tickLower + width
        });

        uint256 navLow = Valuation.nav(h, _priceAtTick(low));
        OraclePrice highPrice = _priceAtTick(high);
        uint256 navHigh = Valuation.nav(h, highPrice);

        // Flooring each amount can cost up to one wei of each token at the higher price.
        assertGe(navHigh + Valuation.quote(1, 0, highPrice) + 3, navLow, "a higher currency0 price never lowers NAV");
    }

    function _poolCharge(Holdings memory h, int24 tick) internal pure returns (uint256 amount0, uint256 amount1) {
        uint160 sqrtLower = TickMath.getSqrtPriceAtTick(h.tickLower);
        uint160 sqrtUpper = TickMath.getSqrtPriceAtTick(h.tickUpper);
        uint160 sqrtSpot = TickMath.getSqrtPriceAtTick(tick);
        if (tick < h.tickLower) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtLower, sqrtUpper, h.liquidity, true);
        } else if (tick < h.tickUpper) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtSpot, sqrtUpper, h.liquidity, true);
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtSpot, h.liquidity, true);
        } else {
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtUpper, h.liquidity, true);
        }
    }
}
