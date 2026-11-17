// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {TickTrail, Trail} from "../../src/libraries/TickTrail.sol";

contract TickTrailUnitTest is Test {
    function test_seed_startsBothTicksAtTheOpeningTick() public pure {
        Trail memory t = TickTrail.seed(120, 7);
        assertEq(t.blockOpenTick, 120);
        assertEq(t.truncatedTick, 120);
        assertEq(t.blockNumber, 7);
    }

    function test_observe_recordsTheBlockOpenTickOncePerBlock() public pure {
        Trail memory t = TickTrail.observe(TickTrail.seed(0, 1), 30, 2);
        assertEq(t.blockOpenTick, 30, "the first swap of block 2 records where the block opened");

        t = TickTrail.observe(t, 400, 2);
        assertEq(t.blockOpenTick, 30, "a later swap in the same block does not move the open");
        assertEq(t.truncatedTick, 30, "nor the truncated tick");
        assertEq(TickTrail.blockOpenTick(t, 400, 2), 30, "so the block-open read in block 2 is 30");

        t = TickTrail.observe(t, 400, 3);
        assertEq(t.blockOpenTick, 400, "block 3 records its own open");
    }

    function test_observe_seedBlockAlreadyHasItsOpen() public pure {
        Trail memory t = TickTrail.observe(TickTrail.seed(-60, 5), 900, 5);
        assertEq(t.blockOpenTick, -60, "the pool opened at -60 in block 5");
        assertEq(t.truncatedTick, -60);
    }

    function test_blockOpenTick_isSpotWhenNoSwapThisBlock() public pure {
        Trail memory t = TickTrail.observe(TickTrail.seed(0, 1), 30, 2);
        assertEq(TickTrail.blockOpenTick(t, 75, 3), 75, "nothing has swapped in block 3, so it opened at spot");
        assertEq(TickTrail.blockOpenTick(t, 75, 2), 30, "block 2's open is the recorded one");
    }

    function test_observe_clampsThePerBlockMove() public pure {
        Trail memory t = TickTrail.observe(TickTrail.seed(0, 1), 1_000, 2);
        assertEq(t.blockOpenTick, 1_000, "the open is the raw tick");
        assertEq(t.truncatedTick, TickTrail.MAX_STEP, "the truncated tick moves one step up");

        t = TickTrail.observe(t, -1_000, 3);
        assertEq(t.truncatedTick, 0, "and one step down");

        t = TickTrail.observe(t, 20, 4);
        assertEq(t.truncatedTick, 20, "a move inside the step is followed exactly");
    }

    function test_observe_stepIsPerObservedBlockNotPerElapsedBlock() public pure {
        Trail memory t = TickTrail.observe(TickTrail.seed(0, 1), 5_000, 1_000_000);
        assertEq(t.truncatedTick, TickTrail.MAX_STEP, "a million quiet blocks still buy one step");
    }

    function test_observe_sustainedMoveIsTrackedAtOneStepPerBlock() public pure {
        Trail memory t = TickTrail.seed(0, 0);
        for (uint48 b = 1; b <= 10; b++) {
            t = TickTrail.observe(t, 10_000, b);
        }
        assertEq(t.truncatedTick, 10 * TickTrail.MAX_STEP);
    }

    function testFuzz_observe_movesTowardTheOpenByAtMostOneStep(int24 truncated, int24 open, uint48 blockNumber)
        public
        pure
    {
        truncated = int24(bound(truncated, TickMath.MIN_TICK, TickMath.MAX_TICK));
        open = int24(bound(open, TickMath.MIN_TICK, TickMath.MAX_TICK));
        blockNumber = uint48(bound(blockNumber, 1, type(uint48).max));
        Trail memory before = Trail({blockOpenTick: truncated, truncatedTick: truncated, blockNumber: blockNumber - 1});

        Trail memory next = TickTrail.observe(before, open, blockNumber);

        int256 moved = int256(next.truncatedTick) - truncated;
        assertLe(moved < 0 ? -moved : moved, TickTrail.MAX_STEP, "at most one step");
        if (open >= truncated) {
            assertGe(next.truncatedTick, truncated, "toward the open");
            assertLe(next.truncatedTick, open, "without passing it");
        } else {
            assertLe(next.truncatedTick, truncated, "toward the open");
            assertGe(next.truncatedTick, open, "without passing it");
        }
        assertEq(next.blockOpenTick, open);
        assertEq(next.blockNumber, blockNumber);
    }
}
