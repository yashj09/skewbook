// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";

import {Holdings, ShareMath, Slice} from "../src/libraries/ShareMath.sol";

/// @notice The share math needs no PoolManager, so it is fuzzed on its own.
contract ShareMathTest is Test {
    function testFuzz_sliceInNeverLessThanSliceOut(
        uint128 liquidity,
        uint128 idle0,
        uint128 idle1,
        uint128 supply,
        uint128 shares
    ) public pure {
        supply = uint128(bound(supply, ShareMath.DEAD_SHARES + 1, type(uint96).max));
        shares = uint128(bound(shares, 1, supply));
        Holdings memory h =
            Holdings({idle0: idle0, idle1: idle1, liquidity: liquidity, tickLower: -600, tickUpper: 600});

        Slice memory paid = ShareMath.sliceIn(h, supply, shares);
        Slice memory returned = ShareMath.sliceOut(h, supply, shares);

        assertGe(paid.liquidity, returned.liquidity, "liquidity: depositing then withdrawing never returns more");
        assertGe(paid.idle0, returned.idle0, "idle0: rounding goes against the user in both directions");
        assertGe(paid.idle1, returned.idle1, "idle1: rounding goes against the user in both directions");
    }
}
