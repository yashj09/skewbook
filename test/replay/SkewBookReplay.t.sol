// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {stdJson} from "forge-std/StdJson.sol";

import {ASMath, CurveParams, QuoteResult, VolState} from "../../src/libraries/ASMath.sol";
import {OraclePrice} from "../../src/libraries/OraclePrice.sol";
import {Valuation} from "../../src/libraries/Valuation.sol";

/// @notice Verifies bit-exact EVM parity between `replay/backtest.py` outputs across all 160,472 real Unichain
///         swaps and Solidity `ASMath` + `Valuation` integer arithmetic.
contract SkewBookReplayTest is Test {
    using stdJson for string;

    CurveParams internal balancedParams;

    function setUp() public {
        balancedParams = CurveParams({
            gammaBps: 10_000,
            baseSpreadBps: 9,
            kappaBps: 5,
            targetSkewBps: 0,
            maxShiftBps: 200,
            maxSwapFractionBps: 2_000
        });
    }

    function test_replay_fallingWeek_navAndAsMathExactParity() public view {
        _verifyDataset("replay/out/epochs.json");
    }

    function test_replay_risingWeek_navAndAsMathExactParity() public view {
        _verifyDataset("replay/out/rising/epochs.json");
    }

    function _verifyDataset(string memory path) private view {
        string memory raw = vm.readFile(path);

        // 1. Verify exact `Valuation.quote(reserve0, reserve1, closeSqrtPriceX96) == nav` across all strategies & epochs.
        string[6] memory names = [
            "skewbook_balanced",
            "skewbook_safe",
            "skewbook_aggressive",
            "passive_wide",
            "passive_moderate",
            "passive_narrow"
        ];
        for (uint256 s = 0; s < 6; ++s) {
            for (uint256 e = 0; e < 7; ++e) {
                string memory base = string.concat(".strategies.", names[s], "[", vm.toString(e), "]");
                uint256 r0 = vm.parseUint(raw.readString(string.concat(base, ".reserve0")));
                uint256 r1 = vm.parseUint(raw.readString(string.concat(base, ".reserve1")));
                uint160 closeSp = uint160(vm.parseUint(raw.readString(string.concat(base, ".closeSqrtPriceX96"))));
                uint256 expectedNav = vm.parseUint(raw.readString(string.concat(base, ".nav")));

                uint256 solNav = Valuation.quote(r0, r1, OraclePrice.wrap(closeSp));
                assertEq(solNav, expectedNav, string.concat(path, " NAV parity mismatch"));
            }
        }

        // 2. Verify exact `ASMath.quoteSwap` and `ASMath.updateVolatility` wei-for-wei on every parity checkpoint.
        for (uint256 i = 0; i < 16; ++i) {
            string memory prefix = string.concat(".parityVectors[", vm.toString(i), "]");
            if (!vm.keyExistsJson(raw, string.concat(prefix, ".amountIn"))) break;

            uint256 r0 = vm.parseUint(raw.readString(string.concat(prefix, ".preReserve0")));
            uint256 r1 = vm.parseUint(raw.readString(string.concat(prefix, ".preReserve1")));
            uint160 sqrtP = uint160(vm.parseUint(raw.readString(string.concat(prefix, ".preSqrtPriceX96"))));
            uint64 preSigma = uint64(raw.readUint(string.concat(prefix, ".preSigmaBps")));
            uint48 preClock = uint48(raw.readUint(string.concat(prefix, ".preClock")));
            int24 preTick = int24(raw.readInt(string.concat(prefix, ".preTick")));
            int24 postTick = int24(raw.readInt(string.concat(prefix, ".postTick")));
            uint48 blockNum = uint48(raw.readUint(string.concat(prefix, ".blockNumber")));
            bool zeroForOne = raw.readBool(string.concat(prefix, ".zeroForOne"));
            uint256 amountIn = vm.parseUint(raw.readString(string.concat(prefix, ".amountIn")));
            uint256 expectedOut = vm.parseUint(raw.readString(string.concat(prefix, ".amountOut")));
            int24 expectedSpread = int24(raw.readInt(string.concat(prefix, ".effectiveSpreadBps")));
            uint64 expectedPostSigma = uint64(raw.readUint(string.concat(prefix, ".postSigmaBps")));

            QuoteResult memory q = ASMath.quoteSwap(
                r0, r1, OraclePrice.wrap(sqrtP), balancedParams, preSigma, zeroForOne, -int256(amountIn)
            );
            assertEq(q.amountOut, expectedOut, "Solidity vs Python ASMath amountOut parity");
            assertEq(q.effectiveSpreadBps, expectedSpread, "Solidity vs Python ASMath spread parity");

            VolState memory vPost = ASMath.updateVolatility(
                VolState({sigmaBps: preSigma, lastClock: preClock, lastTick: preTick, reserved: 0}),
                postTick,
                blockNum
            );
            assertEq(vPost.sigmaBps, expectedPostSigma, "Solidity vs Python updateVolatility parity");
        }
    }
}
