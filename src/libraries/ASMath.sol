// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";

import {OraclePrice} from "./OraclePrice.sol";

/// @notice Curated strategy parameters governing Avellaneda–Stoikov quoting.
struct CurveParams {
    /// Risk aversion (bps, 10_000 = 1.0, e.g. 4_500 = 0.45).
    uint32 gammaBps;
    /// Minimum half-spread charged on balanced quotes (bps).
    uint16 baseSpreadBps;
    /// Volatility-to-spread sensitivity weight (bps at gamma=1.0, calm vol).
    uint16 kappaBps;
    /// Target normalized inventory skew (bps, -5_000..+5_000; 0 = 50/50 balanced).
    int16 targetSkewBps;
    /// Hard cap on reservation price displacement from oracle mid (bps).
    uint16 maxShiftBps;
    /// Maximum fraction of output reserve consumable in a single swap (bps).
    uint16 maxSwapFractionBps;
}

/// @notice Single-slot realized volatility state updated in `afterSwap`.
struct VolState {
    uint64 sigmaBps;
    uint48 lastClock;
    int24 lastTick;
    uint120 reserved;
}

/// @notice Quoted execution details surfaced both inside `beforeSwap` and UI quote helpers.
struct QuoteResult {
    uint256 amountIn;
    uint256 amountOut;
    int24 reservationShiftBps;
    uint16 halfSpreadBps;
    int24 effectiveSpreadBps;
    int24 preSkewBps;
    int24 postSkewBps;
}

/// @notice Fixed-point Avellaneda–Stoikov reservation pricing and asymmetric spread math.
/// @dev Quotes use a 2-step trapezoidal midpoint across `[q_start, q_end]` so large swaps pay for
/// moving the inventory state, making two-way round-trip arbitrage strictly profitable for LPs.
library ASMath {
    uint256 internal constant BPS = 10_000;
    uint256 internal constant WAD = 1e18;
    uint256 internal constant Q128 = 1 << 128;
    uint256 internal constant Q192 = 1 << 192;

    uint64 internal constant BASE_VOL_BPS = 180;
    uint64 internal constant MIN_VOL_BPS = 60;
    uint64 internal constant MAX_VOL_BPS = 1_500;
    uint256 internal constant MIN_VAR_WAD = 25e16; // 0.25x
    uint256 internal constant MAX_VAR_WAD = 16e18; // 16.0x
    uint256 internal constant RESERVATION_SCALE = 85;
    uint256 internal constant VOL_EWMA_ALPHA_BPS = 2_000; // 20% weight on latest move
    uint256 internal constant VOL_STEP_SCALE_BPS = 45;

    error ZeroSwapAmount();
    error InsufficientReserves();
    error SwapExceedsReserveCap(uint256 outAmount, uint256 maxOut);
    error UnbalancedQuote();

    /// @notice Normalized inventory skew `q = ((val0 - val1) / (val0 + val1)) * 10_000 - targetSkewBps`, clamped to [-10_000, +10_000].
    function inventorySkewBps(uint256 reserve0, uint256 reserve1, OraclePrice oracle, int16 targetSkewBps)
        internal
        pure
        returns (int24)
    {
        uint256 val0 = _mul0To1(reserve0, oracle.sqrtPriceX96(), false);
        uint256 total = val0 + reserve1;
        if (total == 0) return 0;

        int256 raw;
        if (val0 >= reserve1) {
            raw = int256(FullMath.mulDiv(val0 - reserve1, BPS, total));
        } else {
            raw = -int256(FullMath.mulDiv(reserve1 - val0, BPS, total));
        }
        int256 shifted = raw - int256(targetSkewBps);
        if (shifted > int256(BPS)) shifted = int256(BPS);
        else if (shifted < -int256(BPS)) shifted = -int256(BPS);
        return int24(shifted);
    }

    /// @notice Variance multiplier `(sigma / BASE_VOL)^2` in WAD, clamped cleanly.
    function varianceFactorWad(uint64 sigmaBps) internal pure returns (uint256) {
        uint256 clamped = sigmaBps < MIN_VOL_BPS ? MIN_VOL_BPS : (sigmaBps > MAX_VOL_BPS ? MAX_VOL_BPS : sigmaBps);
        uint256 ratioWad = FullMath.mulDiv(clamped, WAD, BASE_VOL_BPS);
        uint256 varWad = FullMath.mulDiv(ratioWad, ratioWad, WAD);
        if (varWad < MIN_VAR_WAD) return MIN_VAR_WAD;
        if (varWad > MAX_VAR_WAD) return MAX_VAR_WAD;
        return varWad;
    }

    /// @notice Signed reservation price shift in bps vs oracle (`r = s * (1 - shiftBps / 10_000)`).
    /// @dev Positive shift happens when pool is long currency0 (`skewBps > 0`), lowering `r` to shed currency0.
    function reservationShiftBps(int24 skewBps, CurveParams memory params, uint256 varWad)
        internal
        pure
        returns (int24)
    {
        uint256 absSkew = skewBps >= 0 ? uint256(int256(skewBps)) : uint256(-int256(skewBps));
        uint256 mag = FullMath.mulDiv(
            absSkew * uint256(params.gammaBps) * RESERVATION_SCALE, varWad, BPS * BPS * WAD
        );
        if (mag > params.maxShiftBps) mag = params.maxShiftBps;
        // Downcast safe: maxShiftBps fits uint16 <= 10_000.
        return skewBps >= 0 ? int24(int256(mag)) : -int24(int256(mag));
    }

    /// @notice Half-spread `base + volSensitivity` in bps, floored at `baseSpreadBps` (>= 1).
    function halfSpreadBps(CurveParams memory params, uint256 varWad) internal pure returns (uint16) {
        uint256 volAdd = FullMath.mulDiv(uint256(params.kappaBps) * uint256(params.gammaBps), varWad, BPS * WAD);
        uint256 total = uint256(params.baseSpreadBps) + volAdd;
        if (total < 1) total = 1;
        if (total >= BPS) total = BPS - 1;
        return uint16(total);
    }

    /// @notice Effective price multiplier in bps relative to oracle for a swap moving inventory from `qPre` to `qPost`.
    /// @dev Returns positive spread bps paid by trader relative to oracle (`feeMultiplier = 10_000 - penaltyOrDiscount`),
    /// where `< 0` means the trader receives a skew discount relative to oracle mid `s`.
    function effectiveSpreadBps(
        bool zeroForOne,
        int24 qPre,
        int24 qPost,
        CurveParams memory params,
        uint256 varWad
    ) internal pure returns (int24 avgShift, uint16 halfSpread, int24 spreadFromOracleBps) {
        int24 shiftPre = reservationShiftBps(qPre, params, varWad);
        int24 shiftPost = reservationShiftBps(qPost, params, varWad);
        // Symmetric midpoint guarantees `(shift(qPre)+shift(qPost))/2` matches in both swap directions.
        avgShift = int24((int256(shiftPre) + int256(shiftPost)) / 2);
        halfSpread = halfSpreadBps(params, varWad);

        // When pool holds excess token0 (`avgShift > 0`), r is BELOW oracle:
        // - `zeroForOne == true` (trader sells MORE token0 to pool): trader gets penalized `+avgShift + halfSpread`.
        // - `zeroForOne == false` (trader BUYS excess token0): trader gets `-avgShift + halfSpread` (discount if avgShift > halfSpread!).
        int256 hs = int256(uint256(halfSpread));
        int256 net = zeroForOne ? hs + int256(avgShift) : hs - int256(avgShift);
        // Never quote past total spread sanity clamp [-maxShiftBps + 1, BPS - 1].
        if (net >= int256(BPS)) net = int256(BPS) - 1;
        if (net <= -int256(BPS)) net = -int256(BPS) + 1;
        spreadFromOracleBps = int24(net);
    }

    struct QuoteCtx {
        uint256 reserve0;
        uint256 reserve1;
        OraclePrice oracle;
        CurveParams params;
        uint256 varWad;
        int24 qPre;
        uint160 sqrtP;
        bool zeroForOne;
        uint256 specAmt;
        uint256 maxOut;
    }

    /// @notice Price either exact-input (`amountSpecified < 0`) or exact-output (`amountSpecified > 0`) swap.
    function quoteSwap(
        uint256 reserve0,
        uint256 reserve1,
        OraclePrice oracle,
        CurveParams memory params,
        uint64 sigmaBps,
        bool zeroForOne,
        int256 amountSpecified
    ) internal pure returns (QuoteResult memory qRes) {
        if (amountSpecified == 0) revert ZeroSwapAmount();

        bool exactInput = amountSpecified < 0;
        uint256 specAmt = exactInput ? uint256(-amountSpecified) : uint256(amountSpecified);
        uint256 outReserve = zeroForOne ? reserve1 : reserve0;
        if (outReserve == 0 || (reserve0 == 0 && !zeroForOne)) revert InsufficientReserves();

        uint256 maxOut = FullMath.mulDiv(outReserve, params.maxSwapFractionBps, BPS);
        if (!exactInput && specAmt > maxOut) revert SwapExceedsReserveCap(specAmt, maxOut);

        QuoteCtx memory ctx = QuoteCtx({
            reserve0: reserve0,
            reserve1: reserve1,
            oracle: oracle,
            params: params,
            varWad: varianceFactorWad(sigmaBps),
            qPre: inventorySkewBps(reserve0, reserve1, oracle, params.targetSkewBps),
            sqrtP: oracle.sqrtPriceX96(),
            zeroForOne: zeroForOne,
            specAmt: specAmt,
            maxOut: maxOut
        });

        qRes = exactInput ? _quoteExactIn(ctx) : _quoteExactOut(ctx);
    }

    function _quoteExactIn(QuoteCtx memory c) private pure returns (QuoteResult memory qRes) {
        (,, int24 initSpread) = effectiveSpreadBps(c.zeroForOne, c.qPre, c.qPre, c.params, c.varWad);
        uint256 approxOut = _applyOracleAndSpreadOut(c.specAmt, c.zeroForOne, c.sqrtP, initSpread);
        if (approxOut > c.maxOut) revert SwapExceedsReserveCap(approxOut, c.maxOut);

        int24 qMid = _postSkew(c.reserve0, c.reserve1, c.oracle, c.params.targetSkewBps, c.zeroForOne, c.specAmt, approxOut);
        (int24 avgShift, uint16 hSpread, int24 finalSpread) =
            effectiveSpreadBps(c.zeroForOne, c.qPre, qMid, c.params, c.varWad);

        uint256 finalOut = _applyOracleAndSpreadOut(c.specAmt, c.zeroForOne, c.sqrtP, finalSpread);
        if (finalOut == 0 || finalOut > c.maxOut) revert SwapExceedsReserveCap(finalOut, c.maxOut);

        qRes.amountIn = c.specAmt;
        qRes.amountOut = finalOut;
        qRes.reservationShiftBps = avgShift;
        qRes.halfSpreadBps = hSpread;
        qRes.effectiveSpreadBps = finalSpread;
        qRes.preSkewBps = c.qPre;
        qRes.postSkewBps =
            _postSkew(c.reserve0, c.reserve1, c.oracle, c.params.targetSkewBps, c.zeroForOne, c.specAmt, finalOut);
    }

    function _quoteExactOut(QuoteCtx memory c) private pure returns (QuoteResult memory qRes) {
        (,, int24 initSpread) = effectiveSpreadBps(c.zeroForOne, c.qPre, c.qPre, c.params, c.varWad);
        uint256 approxIn = _applyOracleAndSpreadIn(c.specAmt, c.zeroForOne, c.sqrtP, initSpread);

        int24 qMid = _postSkew(c.reserve0, c.reserve1, c.oracle, c.params.targetSkewBps, c.zeroForOne, approxIn, c.specAmt);
        (int24 avgShift, uint16 hSpread, int24 finalSpread) =
            effectiveSpreadBps(c.zeroForOne, c.qPre, qMid, c.params, c.varWad);

        uint256 finalIn = _applyOracleAndSpreadIn(c.specAmt, c.zeroForOne, c.sqrtP, finalSpread);
        if (finalIn == 0) revert UnbalancedQuote();

        qRes.amountIn = finalIn;
        qRes.amountOut = c.specAmt;
        qRes.reservationShiftBps = avgShift;
        qRes.halfSpreadBps = hSpread;
        qRes.effectiveSpreadBps = finalSpread;
        qRes.preSkewBps = c.qPre;
        qRes.postSkewBps =
            _postSkew(c.reserve0, c.reserve1, c.oracle, c.params.targetSkewBps, c.zeroForOne, finalIn, c.specAmt);
    }

    /// @notice Update single-slot EWMA volatility state using oracle tick jump over elapsed Flashblocks/blocks.
    function updateVolatility(VolState memory state, int24 currentTick, uint48 currentClock)
        internal
        pure
        returns (VolState memory next)
    {
        next = state;
        if (state.lastClock == 0) {
            next.sigmaBps = state.sigmaBps < MIN_VOL_BPS ? BASE_VOL_BPS : state.sigmaBps;
            next.lastClock = currentClock;
            next.lastTick = currentTick;
            return next;
        }

        uint256 dTick = currentTick >= state.lastTick
            ? uint256(int256(currentTick - state.lastTick))
            : uint256(int256(state.lastTick - currentTick));

        if (currentClock <= state.lastClock && dTick == 0) return next;

        uint256 dt = currentClock > state.lastClock ? uint256(currentClock - state.lastClock) : 1;
        uint256 sqrtDt = Math.sqrt(dt);
        uint256 instVol = MIN_VOL_BPS + FullMath.mulDiv(dTick * VOL_STEP_SCALE_BPS, 1, sqrtDt == 0 ? 1 : sqrtDt);
        if (instVol > MAX_VOL_BPS) instVol = MAX_VOL_BPS;

        uint256 blended =
            (uint256(state.sigmaBps) * (BPS - VOL_EWMA_ALPHA_BPS) + instVol * VOL_EWMA_ALPHA_BPS) / BPS;
        if (blended < MIN_VOL_BPS) blended = MIN_VOL_BPS;
        else if (blended > MAX_VOL_BPS) blended = MAX_VOL_BPS;

        next.sigmaBps = uint64(blended);
        if (currentClock > state.lastClock) next.lastClock = currentClock;
        next.lastTick = currentTick;
    }

    function _postSkew(
        uint256 reserve0,
        uint256 reserve1,
        OraclePrice oracle,
        int16 targetSkewBps,
        bool zeroForOne,
        uint256 amtIn,
        uint256 amtOut
    ) private pure returns (int24) {
        if (zeroForOne) {
            uint256 r1 = reserve1 > amtOut ? reserve1 - amtOut : 0;
            return inventorySkewBps(reserve0 + amtIn, r1, oracle, targetSkewBps);
        } else {
            uint256 r0 = reserve0 > amtOut ? reserve0 - amtOut : 0;
            return inventorySkewBps(r0, reserve1 + amtIn, oracle, targetSkewBps);
        }
    }

    /// @dev `out = fairOut(in) * (BPS - spreadBps) / BPS`, floored (favors LPs).
    function _applyOracleAndSpreadOut(uint256 amountIn, bool zeroForOne, uint160 sqrtP, int24 spreadBps)
        private
        pure
        returns (uint256)
    {
        uint256 fairOut = zeroForOne ? _mul0To1(amountIn, sqrtP, false) : _mul1To0(amountIn, sqrtP, false);
        uint256 factor = uint256(int256(BPS) - int256(spreadBps));
        return FullMath.mulDiv(fairOut, factor, BPS);
    }

    /// @dev `in = fairIn(out) * BPS / (BPS - spreadBps)`, ceiled (favors LPs).
    function _applyOracleAndSpreadIn(uint256 amountOut, bool zeroForOne, uint160 sqrtP, int24 spreadBps)
        private
        pure
        returns (uint256)
    {
        uint256 fairIn = zeroForOne ? _mul1To0(amountOut, sqrtP, true) : _mul0To1(amountOut, sqrtP, true);
        uint256 denom = uint256(int256(BPS) - int256(spreadBps));
        return FullMath.mulDivRoundingUp(fairIn, BPS, denom);
    }

    function _mul0To1(uint256 amount0, uint160 sqrtP, bool roundUp) private pure returns (uint256) {
        if (amount0 == 0) return 0;
        uint256 sp = uint256(sqrtP);
        if (sp <= type(uint128).max) {
            return roundUp
                ? FullMath.mulDivRoundingUp(amount0, sp * sp, Q192)
                : FullMath.mulDiv(amount0, sp * sp, Q192);
        }
        uint256 priceX128 = FullMath.mulDiv(sp, sp, 1 << 64);
        return roundUp
            ? FullMath.mulDivRoundingUp(amount0, priceX128, Q128)
            : FullMath.mulDiv(amount0, priceX128, Q128);
    }

    function _mul1To0(uint256 amount1, uint160 sqrtP, bool roundUp) private pure returns (uint256) {
        if (amount1 == 0) return 0;
        uint256 sp = uint256(sqrtP);
        if (sp <= type(uint128).max) {
            return roundUp
                ? FullMath.mulDivRoundingUp(amount1, Q192, sp * sp)
                : FullMath.mulDiv(amount1, Q192, sp * sp);
        }
        uint256 priceX128 = roundUp
            ? FullMath.mulDiv(sp, sp, 1 << 64)
            : FullMath.mulDivRoundingUp(sp, sp, 1 << 64);
        return roundUp
            ? FullMath.mulDivRoundingUp(amount1, Q128, priceX128)
            : FullMath.mulDiv(amount1, Q128, priceX128);
    }
}
