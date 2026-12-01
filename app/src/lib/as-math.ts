/**
 * Bit-accurate TypeScript port of `src/libraries/ASMath.sol` (`BigInt` fixed-point math)
 * plus UI quote ladder builders normalized cleanly for arbitrary token0/token1 orderings.
 */

export const BPS = 10_000n
export const WAD = 10n ** 18n
export const Q64 = 1n << 64n
export const Q96 = 1n << 96n
export const Q128 = 1n << 128n
export const Q192 = 1n << 192n
export const MAX_UINT128 = (1n << 128n) - 1n

export const MIN_VOL_BPS = 60n
export const BASE_VOL_BPS = 180n
export const MAX_VOL_BPS = 1_500n
export const MIN_VAR_WAD = 25n * 10n ** 16n // 0.25x
export const MAX_VAR_WAD = 16n * WAD // 16.0x
export const RESERVATION_SCALE = 85n
export const VOL_EWMA_ALPHA_BPS = 2_000n
export const VOL_STEP_SCALE_BPS = 45n

export interface CurveParams {
  gammaBps: number
  baseSpreadBps: number
  kappaBps: number
  targetSkewBps: number
  maxShiftBps: number
  maxSwapFractionBps: number
}

export interface VolState {
  sigmaBps: number
  lastClock: number
  lastTick: number
}

export interface QuoteResult {
  amountIn: bigint
  amountOut: bigint
  reservationShiftBps: number
  halfSpreadBps: number
  effectiveSpreadBps: number
  preSkewBps: number
  postSkewBps: number
}

export interface LadderLevel {
  sizeEth: number
  side: "bid" | "ask" // bid = pool buys ETH from trader; ask = pool sells ETH to trader
  zeroForOne: boolean
  priceUsd: number
  effectiveSpreadBps: number
  reservationShiftBps: number
  halfSpreadBps: number
  postSkewBps: number
  isDiscount: boolean
  available: boolean
}

export function mulDiv(a: bigint, b: bigint, den: bigint): bigint {
  return (a * b) / den
}

export function mulDivUp(a: bigint, b: bigint, den: bigint): bigint {
  const num = a * b
  return num === 0n ? 0n : (num - 1n) / den + 1n
}

export function isqrt(n: bigint): bigint {
  if (n < 0n) throw new Error("Negative sqrt")
  if (n < 2n) return n
  let x = n
  let y = (x + 1n) >> 1n
  while (y < x) {
    x = y
    y = (x + n / x) >> 1n
  }
  return x
}

export function mul0To1(
  amount0: bigint,
  sqrtPriceX96: bigint,
  roundUp: boolean
): bigint {
  if (amount0 === 0n) return 0n
  if (sqrtPriceX96 <= MAX_UINT128) {
    const p = sqrtPriceX96 * sqrtPriceX96
    return roundUp ? mulDivUp(amount0, p, Q192) : mulDiv(amount0, p, Q192)
  }
  const px128 = mulDiv(sqrtPriceX96, sqrtPriceX96, Q64)
  return roundUp ? mulDivUp(amount0, px128, Q128) : mulDiv(amount0, px128, Q128)
}

export function mul1To0(
  amount1: bigint,
  sqrtPriceX96: bigint,
  roundUp: boolean
): bigint {
  if (amount1 === 0n) return 0n
  if (sqrtPriceX96 <= MAX_UINT128) {
    const p = sqrtPriceX96 * sqrtPriceX96
    return roundUp ? mulDivUp(amount1, Q192, p) : mulDiv(amount1, Q192, p)
  }
  const px128 = roundUp
    ? mulDiv(sqrtPriceX96, sqrtPriceX96, Q64)
    : mulDivUp(sqrtPriceX96, sqrtPriceX96, Q64)
  return roundUp
    ? mulDivUp(amount1, Q128, px128)
    : mulDiv(amount1, Q128, px128)
}

export function inventorySkewBps(
  reserve0: bigint,
  reserve1: bigint,
  sqrtPriceX96: bigint,
  targetSkewBps: number
): number {
  const val0 = mul0To1(reserve0, sqrtPriceX96, false)
  const total = val0 + reserve1
  if (total === 0n) return 0

  const raw =
    val0 >= reserve1
      ? Number(mulDiv(val0 - reserve1, BPS, total))
      : -Number(mulDiv(reserve1 - val0, BPS, total))

  const shifted = raw - targetSkewBps
  return Math.max(-10_000, Math.min(10_000, shifted))
}

export function varianceFactorWad(sigmaBps: number): bigint {
  const s = BigInt(Math.round(sigmaBps))
  const clamped = s < MIN_VOL_BPS ? MIN_VOL_BPS : s > MAX_VOL_BPS ? MAX_VOL_BPS : s
  const ratioWad = mulDiv(clamped, WAD, BASE_VOL_BPS)
  const varWad = mulDiv(ratioWad, ratioWad, WAD)
  if (varWad < MIN_VAR_WAD) return MIN_VAR_WAD
  if (varWad > MAX_VAR_WAD) return MAX_VAR_WAD
  return varWad
}

export function reservationShiftBps(
  skewBps: number,
  params: CurveParams,
  varWad: bigint
): number {
  const absSkew = BigInt(Math.abs(skewBps))
  let mag = mulDiv(
    absSkew * BigInt(params.gammaBps) * RESERVATION_SCALE,
    varWad,
    BPS * BPS * WAD
  )
  const maxShift = BigInt(params.maxShiftBps)
  if (mag > maxShift) mag = maxShift
  const n = Number(mag)
  return skewBps >= 0 ? n : -n
}

export function halfSpreadBps(params: CurveParams, varWad: bigint): number {
  const volAdd = mulDiv(
    BigInt(params.kappaBps) * BigInt(params.gammaBps),
    varWad,
    BPS * WAD
  )
  let total = BigInt(params.baseSpreadBps) + volAdd
  if (total < 1n) total = 1n
  if (total >= BPS) total = BPS - 1n
  return Number(total)
}

export function effectiveSpreadBps(
  zeroForOne: boolean,
  qPre: number,
  qPost: number,
  params: CurveParams,
  varWad: bigint
): { avgShift: number; halfSpread: number; effectiveSpreadBps: number } {
  const shiftPre = reservationShiftBps(qPre, params, varWad)
  const shiftPost = reservationShiftBps(qPost, params, varWad)
  const avgShift = Math.trunc((shiftPre + shiftPost) / 2)
  const halfSpread = halfSpreadBps(params, varWad)
  let net = zeroForOne ? halfSpread + avgShift : halfSpread - avgShift
  if (net >= 10_000) net = 9_999
  if (net <= -10_000) net = -9_999
  return { avgShift, halfSpread, effectiveSpreadBps: net }
}

function applyOracleAndSpreadOut(
  amountIn: bigint,
  zeroForOne: boolean,
  sqrtP: bigint,
  spreadBps: number
): bigint {
  const fairOut = zeroForOne
    ? mul0To1(amountIn, sqrtP, false)
    : mul1To0(amountIn, sqrtP, false)
  const factor = BPS - BigInt(spreadBps)
  return mulDiv(fairOut, factor, BPS)
}

function applyOracleAndSpreadIn(
  amountOut: bigint,
  zeroForOne: boolean,
  sqrtP: bigint,
  spreadBps: number
): bigint {
  const fairIn = zeroForOne
    ? mul1To0(amountOut, sqrtP, true)
    : mul0To1(amountOut, sqrtP, true)
  const denom = BPS - BigInt(spreadBps)
  return mulDivUp(fairIn, BPS, denom)
}

function postSkew(
  reserve0: bigint,
  reserve1: bigint,
  sqrtP: bigint,
  targetSkewBps: number,
  zeroForOne: boolean,
  amtIn: bigint,
  amtOut: bigint
): number {
  if (zeroForOne) {
    const r1 = reserve1 > amtOut ? reserve1 - amtOut : 0n
    return inventorySkewBps(reserve0 + amtIn, r1, sqrtP, targetSkewBps)
  }
  const r0 = reserve0 > amtOut ? reserve0 - amtOut : 0n
  return inventorySkewBps(r0, reserve1 + amtIn, sqrtP, targetSkewBps)
}

export function quoteSwap(
  reserve0: bigint,
  reserve1: bigint,
  sqrtP: bigint,
  params: CurveParams,
  sigmaBps: number,
  zeroForOne: boolean,
  amountSpecified: bigint
): QuoteResult {
  if (amountSpecified === 0n) throw new Error("ZeroSwapAmount")

  const exactInput = amountSpecified < 0n
  const specAmt = exactInput ? -amountSpecified : amountSpecified
  const outReserve = zeroForOne ? reserve1 : reserve0
  if (outReserve === 0n || (reserve0 === 0n && !zeroForOne)) {
    throw new Error("InsufficientReserves")
  }

  const maxOut = mulDiv(outReserve, BigInt(params.maxSwapFractionBps), BPS)
  if (!exactInput && specAmt > maxOut) {
    throw new Error("SwapExceedsReserveCap")
  }

  const varWad = varianceFactorWad(sigmaBps)
  const qPre = inventorySkewBps(reserve0, reserve1, sqrtP, params.targetSkewBps)

  if (exactInput) {
    const init = effectiveSpreadBps(zeroForOne, qPre, qPre, params, varWad)
    const approxOut = applyOracleAndSpreadOut(
      specAmt,
      zeroForOne,
      sqrtP,
      init.effectiveSpreadBps
    )
    if (approxOut > maxOut) {
      throw new Error("SwapExceedsReserveCap")
    }
    const qMid = postSkew(
      reserve0,
      reserve1,
      sqrtP,
      params.targetSkewBps,
      zeroForOne,
      specAmt,
      approxOut
    )
    const fin = effectiveSpreadBps(zeroForOne, qPre, qMid, params, varWad)
    const finalOut = applyOracleAndSpreadOut(
      specAmt,
      zeroForOne,
      sqrtP,
      fin.effectiveSpreadBps
    )
    if (finalOut === 0n || finalOut > maxOut) {
      throw new Error("SwapExceedsReserveCap")
    }
    return {
      amountIn: specAmt,
      amountOut: finalOut,
      reservationShiftBps: fin.avgShift,
      halfSpreadBps: fin.halfSpread,
      effectiveSpreadBps: fin.effectiveSpreadBps,
      preSkewBps: qPre,
      postSkewBps: postSkew(
        reserve0,
        reserve1,
        sqrtP,
        params.targetSkewBps,
        zeroForOne,
        specAmt,
        finalOut
      ),
    }
  }

  const init = effectiveSpreadBps(zeroForOne, qPre, qPre, params, varWad)
  const approxIn = applyOracleAndSpreadIn(
    specAmt,
    zeroForOne,
    sqrtP,
    init.effectiveSpreadBps
  )
  const qMid = postSkew(
    reserve0,
    reserve1,
    sqrtP,
    params.targetSkewBps,
    zeroForOne,
    approxIn,
    specAmt
  )
  const fin = effectiveSpreadBps(zeroForOne, qPre, qMid, params, varWad)
  const finalIn = applyOracleAndSpreadIn(
    specAmt,
    zeroForOne,
    sqrtP,
    fin.effectiveSpreadBps
  )
  if (finalIn === 0n) throw new Error("UnbalancedQuote")
  return {
    amountIn: finalIn,
    amountOut: specAmt,
    reservationShiftBps: fin.avgShift,
    halfSpreadBps: fin.halfSpread,
    effectiveSpreadBps: fin.effectiveSpreadBps,
    preSkewBps: qPre,
    postSkewBps: postSkew(
      reserve0,
      reserve1,
      sqrtP,
      params.targetSkewBps,
      zeroForOne,
      finalIn,
      specAmt
    ),
  }
}

export function updateVolatility(
  state: VolState,
  currentTick: number,
  currentClock: number
): VolState {
  if (state.lastClock === 0) {
    return {
      sigmaBps: state.sigmaBps < Number(MIN_VOL_BPS) ? Number(BASE_VOL_BPS) : state.sigmaBps,
      lastClock: currentClock,
      lastTick: currentTick,
    }
  }
  const dTick = BigInt(Math.abs(currentTick - state.lastTick))
  if (currentClock <= state.lastClock && dTick === 0n) return { ...state }

  const dt = currentClock > state.lastClock ? BigInt(currentClock - state.lastClock) : 1n
  const sqrtDt = isqrt(dt) || 1n
  let instVol = Number(MIN_VOL_BPS) + Number(mulDiv(dTick * VOL_STEP_SCALE_BPS, 1n, sqrtDt))
  if (instVol > Number(MAX_VOL_BPS)) instVol = Number(MAX_VOL_BPS)

  let blended = Number(
    (BigInt(state.sigmaBps) * (BPS - VOL_EWMA_ALPHA_BPS) +
      BigInt(instVol) * VOL_EWMA_ALPHA_BPS) /
      BPS
  )
  blended = Math.max(Number(MIN_VOL_BPS), Math.min(Number(MAX_VOL_BPS), blended))
  return {
    sigmaBps: blended,
    lastClock: currentClock > state.lastClock ? currentClock : state.lastClock,
    lastTick: currentTick,
  }
}

/** Convert integer ETH/USD price -> Uniswap v4 sqrtPriceX96 for either token order. */
export function sqrtPriceX96FromUsd(
  ethPriceUsd: number,
  wethIsCurrency0: boolean
): bigint {
  // Precision via 1e8 integer scaling
  const scaled = BigInt(Math.max(1, Math.round(ethPriceUsd * 1e8)))
  // ratio_raw = token1_raw / token0_raw
  // If wethIsCurrency0 (18dp / 6dp): raw = (ethPrice * 1e6) / 1e18 = scaled / 1e20
  // -> sqrt(ratio) * 2^96 = isqrt(scaled * 2^192 / 10^20)
  // If !wethIsCurrency0 (currency0=USDC 6dp, currency1=WETH 18dp): raw = 1e18 / (ethPrice * 1e6) = 1e20 / scaled
  // -> sqrt(ratio) * 2^96 = isqrt(10^20 * 2^192 / scaled)
  const TEN20 = 10n ** 20n
  const radicand = wethIsCurrency0
    ? (scaled * Q192) / TEN20
    : (TEN20 * Q192) / scaled
  return isqrt(radicand)
}

/** Convert pool `sqrtPriceX96` back into readable USD per ETH float. */
export function usdPerEthFromSqrtPrice(
  sqrtPriceX96: bigint,
  wethIsCurrency0: boolean
): number {
  if (sqrtPriceX96 <= 0n) return 0
  // Keep 1e8 precision cleanly via BigInt division before converting to number
  const TEN20 = 10n ** 20n
  const scaled = wethIsCurrency0
    ? (sqrtPriceX96 * sqrtPriceX96 * TEN20) / Q192
    : (Q192 * TEN20) / (sqrtPriceX96 * sqrtPriceX96)
  return Number(scaled) / 1e8
}

/** Build Bid/Ask quote ladder around current Pyth mid `s` across representative ETH trade sizes. */
export function buildQuoteLadder(args: {
  reserve0: bigint
  reserve1: bigint
  sqrtPriceX96: bigint
  params: CurveParams
  sigmaBps: number
  wethIsCurrency0: boolean
  sizesEth?: readonly number[]
}): {
  midUsd: number
  reservationUsd: number
  ethSkewBps: number
  halfSpreadBps: number
  reservationShiftBps: number
  levels: LadderLevel[]
} {
  const {
    reserve0,
    reserve1,
    sqrtPriceX96,
    params,
    sigmaBps,
    wethIsCurrency0,
    sizesEth = [0.5, 1, 2, 5, 10],
  } = args

  const midUsd = usdPerEthFromSqrtPrice(sqrtPriceX96, wethIsCurrency0)
  const varWad = varianceFactorWad(sigmaBps)
  const qRaw = inventorySkewBps(reserve0, reserve1, sqrtPriceX96, params.targetSkewBps)
  const ethSkewBps = wethIsCurrency0 ? qRaw : -qRaw
  const rawShift = reservationShiftBps(qRaw, params, varWad)
  // Positive ethSkew => excess ETH => reservation price `r` MUST drop (`r < mid`) to shed ETH and defend bids.
  const ethShiftSign = wethIsCurrency0 ? rawShift : -rawShift
  const reservationUsd = midUsd * (1 - ethShiftSign / 10_000)
  const hSpread = halfSpreadBps(params, varWad)

  const levels: LadderLevel[] = []
  for (const sizeEth of sizesEth) {
    const wei = BigInt(Math.round(sizeEth * 1e6)) * 10n ** 12n

    // 1. BID: Trader sells `sizeEth` WETH to pool (pool buys ETH)
    const bidZeroForOne = wethIsCurrency0
    try {
      const q = quoteSwap(
        reserve0,
        reserve1,
        sqrtPriceX96,
        params,
        sigmaBps,
        bidZeroForOne,
        -wei // exact ETH in
      )
      const usdcOut = Number(q.amountOut) / 1e6
      levels.push({
        sizeEth,
        side: "bid",
        zeroForOne: bidZeroForOne,
        priceUsd: usdcOut / sizeEth,
        effectiveSpreadBps: q.effectiveSpreadBps,
        reservationShiftBps: wethIsCurrency0
          ? q.reservationShiftBps
          : -q.reservationShiftBps,
        halfSpreadBps: q.halfSpreadBps,
        postSkewBps: wethIsCurrency0 ? q.postSkewBps : -q.postSkewBps,
        isDiscount: q.effectiveSpreadBps < 0,
        available: true,
      })
    } catch {
      levels.push({
        sizeEth,
        side: "bid",
        zeroForOne: bidZeroForOne,
        priceUsd: midUsd * (1 - (hSpread + Math.max(0, ethShiftSign)) / 10_000),
        effectiveSpreadBps: hSpread + Math.max(0, ethShiftSign),
        reservationShiftBps: ethShiftSign,
        halfSpreadBps: hSpread,
        postSkewBps: ethSkewBps,
        isDiscount: false,
        available: false,
      })
    }

    // 2. ASK: Trader buys `sizeEth` WETH from pool (exact ETH out)
    const askZeroForOne = !wethIsCurrency0
    try {
      const q = quoteSwap(
        reserve0,
        reserve1,
        sqrtPriceX96,
        params,
        sigmaBps,
        askZeroForOne,
        wei // exact ETH out
      )
      const usdcIn = Number(q.amountIn) / 1e6
      levels.push({
        sizeEth,
        side: "ask",
        zeroForOne: askZeroForOne,
        priceUsd: usdcIn / sizeEth,
        effectiveSpreadBps: q.effectiveSpreadBps,
        reservationShiftBps: wethIsCurrency0
          ? q.reservationShiftBps
          : -q.reservationShiftBps,
        halfSpreadBps: q.halfSpreadBps,
        postSkewBps: wethIsCurrency0 ? q.postSkewBps : -q.postSkewBps,
        isDiscount: q.effectiveSpreadBps < 0,
        available: true,
      })
    } catch {
      levels.push({
        sizeEth,
        side: "ask",
        zeroForOne: askZeroForOne,
        priceUsd: midUsd * (1 + (hSpread - ethShiftSign) / 10_000),
        effectiveSpreadBps: hSpread - ethShiftSign,
        reservationShiftBps: ethShiftSign,
        halfSpreadBps: hSpread,
        postSkewBps: ethSkewBps,
        isDiscount: hSpread - ethShiftSign < 0,
        available: false,
      })
    }
  }

  return {
    midUsd,
    reservationUsd,
    ethSkewBps,
    halfSpreadBps: hSpread,
    reservationShiftBps: ethShiftSign,
    levels,
  }
}
