// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {ASMath, CurveParams, QuoteResult, VolState} from "../../src/libraries/ASMath.sol";
import {OraclePrice} from "../../src/libraries/OraclePrice.sol";

contract ASMathUnitTest is Test {
    OraclePrice internal ethUsdcPrice;
    CurveParams internal balanced;

    function setUp() public {
        // 1e18 (18dp ETH) valued at 2000e6 (6dp USDC) -> price_raw = 2000 * 10^-12 = 2e-9.
        // sqrtPriceX96 = sqrt(2e-9) * 2^96 ≈ 3_543_191_142_285_914_378_072_064.
        ethUsdcPrice = OraclePrice.wrap(uint160(3_543_191_142_285_914_378_072_064));
        balanced = CurveParams({
            gammaBps: 4_500,
            baseSpreadBps: 8,
            kappaBps: 10,
            targetSkewBps: 0,
            maxShiftBps: 250,
            maxSwapFractionBps: 3_000
        });
    }

    function test_inventorySkew_balances18Over6EthUsdc() public view {
        // 50 ETH ($100,000) vs 100,000 USDC -> balanced skew ~ 0.
        int24 q = ASMath.inventorySkewBps(50e18, 100_000e6, ethUsdcPrice, 0);
        assertApproxEqAbs(q, 0, 1, "balanced 50 ETH / 100k USDC yields 0 skew");

        // 75 ETH ($150,000) vs 50,000 USDC -> q = +5,000 bps (+0.50).
        int24 qHeavy = ASMath.inventorySkewBps(75e18, 50_000e6, ethUsdcPrice, 0);
        assertApproxEqAbs(qHeavy, 5_000, 2, "75/25 split yields +5000 bps skew");
    }

    function test_quoteSwap_balancedSymmetricBidAndAsk() public view {
        QuoteResult memory sellEth = ASMath.quoteSwap(50e18, 100_000e6, ethUsdcPrice, balanced, 180, true, -1e18);
        QuoteResult memory buyEth =
            ASMath.quoteSwap(50e18, 100_000e6, ethUsdcPrice, balanced, 180, false, -2_000e6);

        assertApproxEqAbs(sellEth.reservationShiftBps, 0, 1);
        assertApproxEqAbs(buyEth.reservationShiftBps, 0, 1);
        assertGt(sellEth.effectiveSpreadBps, 0);
        assertGt(buyEth.effectiveSpreadBps, 0);
        // Selling 1 ETH (~$2k) pays ~12 bps spread -> ~1,997.6 USDC out.
        assertLt(sellEth.amountOut, 2_000e6);
        assertGt(sellEth.amountOut, 1_990e6);
    }

    function test_quoteSwap_ethHeavyGivesTakerDiscountToBuyAndDefendsSells() public view {
        // 80 ETH ($160k) vs 40,000 USDC -> q = +6,000 bps, with high gamma.
        CurveParams memory agg = balanced;
        agg.gammaBps = 8_500;
        QuoteResult memory dumpEth = ASMath.quoteSwap(80e18, 40_000e6, ethUsdcPrice, agg, 180, true, -2e18);
        QuoteResult memory buyEth = ASMath.quoteSwap(80e18, 40_000e6, ethUsdcPrice, agg, 180, false, -4_000e6);

        // Buying ETH reduces excess ETH inventory, so effectiveSpreadBps < 0 (discount vs oracle).
        assertLt(buyEth.effectiveSpreadBps, 0, "taker receives skew discount when pulling back toward balance");
        assertGt(buyEth.amountOut, 2e18, "discounted ETH buyer receives > 2 ETH for 4,000 USDC");
        // Dumping MORE ETH pays positive penalty + spread.
        assertGt(
            int256(dumpEth.effectiveSpreadBps),
            int256(uint256(buyEth.halfSpreadBps)),
            "toxic dump pays spread + skew surcharge"
        );
    }

    function test_quoteSwap_enforcesMaxSwapFractionAndExactOutRounding() public {
        vm.expectPartialRevert(ASMath.SwapExceedsReserveCap.selector);
        this.quote(50e18, 100_000e6, ethUsdcPrice, balanced, 180, false, -20e18);

        QuoteResult memory exactOut =
            ASMath.quoteSwap(50e18, 100_000e6, ethUsdcPrice, balanced, 180, false, int256(2e18));
        assertGt(exactOut.amountIn, 4_000e6, "exactOut requires > fair 4000 USDC at balanced skew");
    }

    function test_updateVolatility_scalesUpOnTickJumpAndDecaysOnQuietClock() public pure {
        VolState memory v;
        v = ASMath.updateVolatility(v, 100, 10);
        assertEq(v.sigmaBps, ASMath.BASE_VOL_BPS);

        // 40-tick jump in 1 flashblock spikes sigmaBps cleanly.
        v = ASMath.updateVolatility(v, 140, 11);
        assertGt(v.sigmaBps, ASMath.BASE_VOL_BPS);

        uint64 peak = v.sigmaBps;
        // 100 elapsed flashblocks with 0 tick move decays sigma toward MIN_VOL_BPS.
        v = ASMath.updateVolatility(v, 140, 111);
        assertLt(v.sigmaBps, peak);
    }

    function testFuzz_roundTripNeverExtractsValue(
        uint64 r0,
        uint64 r1,
        uint32 gammaBps,
        uint16 baseSpreadBps,
        uint16 tradePctBps,
        int24 oracleTick,
        bool zeroForOneFirst
    ) public view {
        uint256 reserve0 = bound(uint256(r0), 1e14, 1_000e18);
        uint256 reserve1 = bound(uint256(r1), 1e14, 1_000e18);
        CurveParams memory p = CurveParams({
            gammaBps: uint32(bound(gammaBps, 0, 10_000)),
            baseSpreadBps: uint16(bound(baseSpreadBps, 5, 100)),
            kappaBps: 10,
            targetSkewBps: 0,
            maxShiftBps: uint16(bound(uint256(baseSpreadBps) + 50, 50, 300)),
            maxSwapFractionBps: 2_500
        });
        OraclePrice oracle = OraclePrice.wrap(TickMath.getSqrtPriceAtTick(int24(bound(oracleTick, -60_000, 60_000))));
        uint256 amountIn =
            FullMath.mulDiv(zeroForOneFirst ? reserve0 : reserve1, bound(tradePctBps, 10, 1_500), 10_000);
        vm.assume(amountIn > 1e6);

        try this.quote(reserve0, reserve1, oracle, p, 180, zeroForOneFirst, -int256(amountIn)) returns (
            QuoteResult memory q1
        ) {
            if (q1.amountOut == 0) return;
            try this.quote(
                zeroForOneFirst ? reserve0 + q1.amountIn : reserve0 - q1.amountOut,
                zeroForOneFirst ? reserve1 - q1.amountOut : reserve1 + q1.amountIn,
                oracle,
                p,
                180,
                !zeroForOneFirst,
                -int256(q1.amountOut)
            ) returns (QuoteResult memory q2) {
                assertLe(q2.amountOut, q1.amountIn + 2, "round-trip never drains pool");
            } catch {}
        } catch {}
    }

    function quote(
        uint256 r0,
        uint256 r1,
        OraclePrice oracle,
        CurveParams memory params,
        uint64 sigmaBps,
        bool zeroForOne,
        int256 amountSpecified
    ) external pure returns (QuoteResult memory) {
        return ASMath.quoteSwap(r0, r1, oracle, params, sigmaBps, zeroForOne, amountSpecified);
    }
}
