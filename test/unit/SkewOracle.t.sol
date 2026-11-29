// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SkewOracle} from "../../src/libraries/SkewOracle.sol";
import {OraclePrice} from "../../src/libraries/OraclePrice.sol";

contract SkewOracleTest is Test {
    using SkewOracle for SkewOracle.Observation;

    SkewOracle.Observation internal obs;

    function setUp() public {
        obs.seed(-200_310, 1_000, 150);
    }

    function test_record_clampsLargeJumpAndAccumulatesTwap() public {
        // Jump of +1,000 ticks in one timestamp is clamped to +150 ticks.
        int24 t1 = obs.record(-199_310, 1_012);
        assertEq(t1, -200_160);
        assertEq(obs.tickCumulative, int56(-200_310) * 12);

        // Repeated calls in the same timestamp cannot push truncated tick further.
        int24 tSame = obs.record(-195_000, 1_012);
        assertEq(tSame, -200_160);

        // Next timestamp steps down toward observed tick, also clamped to -150.
        int24 t2 = obs.record(-202_000, 1_024);
        assertEq(t2, -200_310);
        assertEq(obs.averageTick(0, 24, 1_024), -200_235);
    }

    function test_fallbackPrice_matchesTruncatedTickSqrtPrice() public view {
        OraclePrice px = obs.fallbackPrice();
        assertEq(px.sqrtPriceX96(), TickMath.getSqrtPriceAtTick(-200_310));
    }
}
