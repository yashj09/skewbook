import {
  BASE_VOL_BPS,
  buildQuoteLadder,
  halfSpreadBps,
  isqrt,
  quoteSwap,
  sqrtPriceX96FromUsd,
  updateVolatility,
  usdPerEthFromSqrtPrice,
  varianceFactorWad,
  type CurveParams,
} from "@/lib/as-math"
import type { TierKey } from "@/generated/deployments"

function pushTape(tape: SimTapeItem[], item: SimTapeItem): SimTapeItem[] {
  return [item, ...tape].slice(0, 30)
}

export interface SimTierState {
  key: TierKey
  label: string
  reserve0: bigint // mUSDC (6dp) -> currency0
  reserve1: bigint // mWETH (18dp) -> currency1
  totalSupply: bigint
  userShares: bigint
  oracleSqrtPriceX96: bigint
  truncatedTick: number
  oracleLive: boolean
  sigmaBps: number
  volClock: number
  paused: boolean
  curveParams: CurveParams
  mandate: {
    gammaMinBps: number
    gammaMaxBps: number
    baseSpreadMinBps: number
    baseSpreadMaxBps: number
    kappaMinBps: number
    kappaMaxBps: number
    targetSkewMinBps: number
    targetSkewMaxBps: number
    maxShiftCapBps: number
    maxSwapFractionCapBps: number
    oracleMaxAge: number
  }
}

export interface SimTapeItem {
  id: string
  kind: "Swap" | "Tune" | "Deposit" | "Withdraw" | "Guardrail"
  tierKey: TierKey
  flashblock: number
  summary: string
  spreadBps?: number
  sigmaBps?: number
  usedFallback?: boolean
}

export interface SimState {
  flashblock: number
  ethUsd: number
  userWeth: bigint
  userUsdc: bigint
  tiers: Record<TierKey, SimTierState>
  tape: SimTapeItem[]
}

const DEFAULT_MANDATE = {
  gammaMinBps: 500,
  gammaMaxBps: 20_000,
  baseSpreadMinBps: 3,
  baseSpreadMaxBps: 80,
  kappaMinBps: 1,
  kappaMaxBps: 50,
  targetSkewMinBps: -1_000,
  targetSkewMaxBps: 1_000,
  maxShiftCapBps: 350,
  maxSwapFractionCapBps: 2_500,
  oracleMaxAge: 180,
}

export const TIER_PRESETS: Record<TierKey, { label: string; params: CurveParams }> = {
  safe: {
    label: "Safe γ=0.60",
    params: {
      gammaBps: 6_000,
      baseSpreadBps: 12,
      kappaBps: 6,
      targetSkewBps: 0,
      maxShiftBps: 150,
      maxSwapFractionBps: 2_000,
    },
  },
  balanced: {
    label: "Balanced γ=1.00",
    params: {
      gammaBps: 10_000,
      baseSpreadBps: 9,
      kappaBps: 5,
      targetSkewBps: 0,
      maxShiftBps: 200,
      maxSwapFractionBps: 2_000,
    },
  },
  aggressive: {
    label: "Aggressive γ=1.40",
    params: {
      gammaBps: 14_000,
      baseSpreadBps: 7,
      kappaBps: 4,
      targetSkewBps: 0,
      maxShiftBps: 280,
      maxSwapFractionBps: 2_000,
    },
  },
}

function approxTickFromUsd(ethUsd: number): number {
  // currency0 = USDC (6dp), currency1 = WETH (18dp) -> tick ≈ ln(1e12 / ethUsd) / ln(1.0001)
  return Math.round(Math.log(1e12 / Math.max(1, ethUsd)) / Math.log(1.0001))
}

export function createInitialSimState(ethUsd = 2000): SimState {
  const sp = sqrtPriceX96FromUsd(ethUsd, false)
  const tick = approxTickFromUsd(ethUsd)
  const r1 = 20n * 10n ** 18n // 20 mWETH
  const r0 = BigInt(Math.round(20 * ethUsd)) * 10n ** 6n // $40k mUSDC
  const initSupply = isqrt(r0 * r1)
  const startFb = 117_000_000

  const makeTier = (key: TierKey): SimTierState => ({
    key,
    label: TIER_PRESETS[key].label,
    reserve0: r0,
    reserve1: r1,
    totalSupply: initSupply,
    userShares: (initSupply - 1_000n) / 4n,
    oracleSqrtPriceX96: sp,
    truncatedTick: tick,
    oracleLive: true,
    sigmaBps: Number(BASE_VOL_BPS),
    volClock: startFb,
    paused: false,
    curveParams: { ...TIER_PRESETS[key].params },
    mandate: { ...DEFAULT_MANDATE },
  })

  return {
    flashblock: startFb,
    ethUsd,
    userWeth: 25n * 10n ** 18n,
    userUsdc: 50_000n * 10n ** 6n,
    tiers: {
      safe: makeTier("safe"),
      balanced: makeTier("balanced"),
      aggressive: makeTier("aggressive"),
    },
    tape: [
      {
        id: "seed-1",
        kind: "Deposit",
        tierKey: "balanced",
        flashblock: startFb,
        summary: `Seeded 20.00 mWETH + $${(20 * ethUsd).toLocaleString()} mUSDC balanced at 50/50`,
        sigmaBps: Number(BASE_VOL_BPS),
      },
    ],
  }
}

export function getSimMetrics(t: SimTierState) {
  const ladder = buildQuoteLadder({
    reserve0: t.reserve0,
    reserve1: t.reserve1,
    sqrtPriceX96: t.oracleSqrtPriceX96,
    params: t.curveParams,
    sigmaBps: t.sigmaBps,
    wethIsCurrency0: false,
  })
  const varWad = varianceFactorWad(t.sigmaBps)
  return {
    ...ladder,
    halfSpreadBps: halfSpreadBps(t.curveParams, varWad),
    wethReserveEth: Number(t.reserve1) / 1e18,
    usdcReserveUsd: Number(t.reserve0) / 1e6,
    midUsd: usdPerEthFromSqrtPrice(t.oracleSqrtPriceX96, false),
  }
}

export function previewSimSwap(
  tier: SimTierState,
  side: "sellEth" | "buyEth",
  amountHuman: number
) {
  if (amountHuman <= 0 || !Number.isFinite(amountHuman)) {
    return { ok: false as const, error: "Enter a positive amount" }
  }
  if (tier.paused) {
    return { ok: false as const, error: "Paused()" }
  }
  // sellEth -> currency1 (WETH) -> currency0 (USDC), so zeroForOne = false!
  // buyEth -> currency0 (USDC) -> currency1 (WETH), so zeroForOne = true!
  const zeroForOne = side === "buyEth"
  const amtRaw =
    side === "sellEth"
      ? BigInt(Math.round(amountHuman * 1e6)) * 10n ** 12n
      : BigInt(Math.round(amountHuman * 1e6))

  try {
    const q = quoteSwap(
      tier.reserve0,
      tier.reserve1,
      tier.oracleSqrtPriceX96,
      tier.curveParams,
      tier.sigmaBps,
      zeroForOne,
      -amtRaw
    )
    return {
      ok: true as const,
      quote: q,
      zeroForOne,
      amountInHuman:
        side === "sellEth" ? Number(q.amountIn) / 1e18 : Number(q.amountIn) / 1e6,
      amountOutHuman:
        side === "sellEth" ? Number(q.amountOut) / 1e6 : Number(q.amountOut) / 1e18,
      ethSkewBefore: -q.preSkewBps,
      ethSkewAfter: -q.postSkewBps,
    }
  } catch (err) {
    return {
      ok: false as const,
      error: err instanceof Error ? err.message : "SwapExceedsReserveCap",
    }
  }
}

export function executeSimSwap(
  state: SimState,
  tierKey: TierKey,
  side: "sellEth" | "buyEth",
  amountHuman: number
): { state: SimState; error?: string } {
  const tier = state.tiers[tierKey]
  const preview = previewSimSwap(tier, side, amountHuman)
  if (!preview.ok) return { state, error: preview.error }

  const { quote, zeroForOne } = preview
  if (side === "sellEth" && state.userWeth < quote.amountIn) {
    return { state, error: "Insufficient mWETH balance in simulator wallet" }
  }
  if (side === "buyEth" && state.userUsdc < quote.amountIn) {
    return { state, error: "Insufficient mUSDC balance in simulator wallet" }
  }

  const nextFb = state.flashblock + 1
  const curTick = approxTickFromUsd(state.ethUsd)
  const vPost = updateVolatility(
    { sigmaBps: tier.sigmaBps, lastClock: tier.volClock, lastTick: tier.truncatedTick },
    tier.oracleLive ? curTick : tier.truncatedTick,
    nextFb
  )

  const nextTier: SimTierState = {
    ...tier,
    reserve0: zeroForOne
      ? tier.reserve0 + quote.amountIn
      : tier.reserve0 - quote.amountOut,
    reserve1: zeroForOne
      ? tier.reserve1 - quote.amountOut
      : tier.reserve1 + quote.amountIn,
    sigmaBps: vPost.sigmaBps,
    volClock: vPost.lastClock,
    truncatedTick: vPost.lastTick,
  }

  const nextUserWeth =
    side === "sellEth"
      ? state.userWeth - quote.amountIn
      : state.userWeth + quote.amountOut
  const nextUserUsdc =
    side === "sellEth"
      ? state.userUsdc + quote.amountOut
      : state.userUsdc - quote.amountIn

  const ethAmt =
    side === "sellEth" ? Number(quote.amountIn) / 1e18 : Number(quote.amountOut) / 1e18
  const usdcAmt =
    side === "sellEth" ? Number(quote.amountOut) / 1e6 : Number(quote.amountIn) / 1e6

  const item: SimTapeItem = {
    id: `sim-${nextFb}-${state.tape.length}`,
    kind: "Swap",
    tierKey,
    flashblock: nextFb,
    spreadBps: quote.effectiveSpreadBps,
    sigmaBps: vPost.sigmaBps,
    usedFallback: !tier.oracleLive,
    summary: `${side === "sellEth" ? "Sold" : "Bought"} ${ethAmt.toFixed(3)} mWETH <-> ${usdcAmt.toFixed(2)} mUSDC (${quote.effectiveSpreadBps >= 0 ? "+" : ""}${quote.effectiveSpreadBps} bps)`,
  }

  return {
    state: {
      ...state,
      flashblock: nextFb,
      userWeth: nextUserWeth,
      userUsdc: nextUserUsdc,
      tiers: { ...state.tiers, [tierKey]: nextTier },
      tape: [item, ...state.tape].slice(0, 30),
    },
  }
}

export function triggerSimScenario(
  state: SimState,
  tierKey: TierKey,
  scenario:
    | "toxic-sell"
    | "vol-spike"
    | "mean-revert"
    | "toggle-stale"
    | "toggle-pause"
    | "reset"
): SimState {
  if (scenario === "reset") {
    return createInitialSimState(2000)
  }

  const tier = state.tiers[tierKey]
  const nextFb = state.flashblock + 1

  if (scenario === "toggle-pause") {
    const paused = !tier.paused
    return {
      ...state,
      flashblock: nextFb,
      tiers: { ...state.tiers, [tierKey]: { ...tier, paused } },
      tape: pushTape(state.tape, {
        id: `sim-pause-${nextFb}`,
        kind: "Guardrail",
        tierKey,
        flashblock: nextFb,
        summary: paused
          ? "Guardian called pause(true) — swaps blocked, LP exit remains ungated"
          : "Admin unpaused pool — quoting active",
      }),
    }
  }

  if (scenario === "toggle-stale") {
    const oracleLive = !tier.oracleLive
    return {
      ...state,
      flashblock: nextFb,
      tiers: { ...state.tiers, [tierKey]: { ...tier, oracleLive } },
      tape: pushTape(state.tape, {
        id: `sim-stale-${nextFb}`,
        kind: "Guardrail",
        tierKey,
        flashblock: nextFb,
        usedFallback: !oracleLive,
        summary: oracleLive
          ? "Pyth feed restored — quoting live oracle"
          : "Pyth aged past 180s — SkewOracle truncated TWAP fallback active",
      }),
    }
  }

  if (scenario === "vol-spike") {
    const newUsd = Math.max(800, Number((state.ethUsd * 0.96).toFixed(2)))
    const nextSp = sqrtPriceX96FromUsd(newUsd, false)
    const nextTick = approxTickFromUsd(newUsd)
    const vPost = updateVolatility(
      { sigmaBps: tier.sigmaBps, lastClock: tier.volClock, lastTick: tier.truncatedTick },
      nextTick,
      nextFb
    )
    const nextTier: SimTierState = {
      ...tier,
      oracleSqrtPriceX96: nextSp,
      sigmaBps: Math.max(vPost.sigmaBps, 420),
      volClock: nextFb,
      truncatedTick: tier.truncatedTick - 150, // step-clamped at maxStepTicks = 150
    }
    return {
      ...state,
      flashblock: nextFb,
      ethUsd: newUsd,
      tiers: { ...state.tiers, [tierKey]: nextTier },
      tape: pushTape(state.tape, {
        id: `sim-vol-${nextFb}`,
        kind: "Swap",
        tierKey,
        flashblock: nextFb,
        sigmaBps: nextTier.sigmaBps,
        summary: `Flash vol shock (-4.0% move) -> sigma widened to ${nextTier.sigmaBps} bps`,
      }),
    }
  }

  if (scenario === "toxic-sell") {
    let cur = state
    for (let i = 0; i < 3; i++) {
      const res = executeSimSwap(cur, tierKey, "sellEth", 2.0)
      if (!res.error) cur = res.state
    }
    return cur
  }

  // mean-revert: buy ETH back toward balanced skew capturing discount
  const mid = usdPerEthFromSqrtPrice(tier.oracleSqrtPriceX96, false)
  const usdcNeed = Math.min(Number(state.userUsdc) / 1e6, 2.5 * mid)
  return executeSimSwap(state, tierKey, "buyEth", Math.max(100, Math.round(usdcNeed))).state
}

export function depositSimLiquidity(
  state: SimState,
  tierKey: TierKey,
  usdcAmtHuman: number,
  wethAmtHuman: number
): { state: SimState; error?: string } {
  const tier = state.tiers[tierKey]
  if (tier.paused) return { state, error: "Paused()" }

  const want0 = BigInt(Math.round(usdcAmtHuman * 1e6))
  const want1 = BigInt(Math.round(wethAmtHuman * 1e6)) * 10n ** 12n
  if (want0 <= 0n || want1 <= 0n) return { state, error: "ZeroAmount()" }

  const s0 = (want0 * tier.totalSupply) / tier.reserve0
  const s1 = (want1 * tier.totalSupply) / tier.reserve1
  const shares = s0 < s1 ? s0 : s1
  if (shares <= 0n) return { state, error: "ZeroShares()" }

  const used0 = (shares * tier.reserve0) / tier.totalSupply + 1n
  const used1 = (shares * tier.reserve1) / tier.totalSupply + 1n
  if (used0 > state.userUsdc || used1 > state.userWeth) {
    return { state, error: "Insufficient simulator wallet balances" }
  }

  const nextFb = state.flashblock + 1
  return {
    state: {
      ...state,
      flashblock: nextFb,
      userUsdc: state.userUsdc - used0,
      userWeth: state.userWeth - used1,
      tiers: {
        ...state.tiers,
        [tierKey]: {
          ...tier,
          reserve0: tier.reserve0 + used0,
          reserve1: tier.reserve1 + used1,
          totalSupply: tier.totalSupply + shares,
          userShares: tier.userShares + shares,
        },
      },
      tape: pushTape(state.tape, {
        id: `sim-dep-${nextFb}`,
        kind: "Deposit",
        tierKey,
        flashblock: nextFb,
        summary: `Proportional deposit: ${(Number(used1) / 1e18).toFixed(3)} mWETH + $${(Number(used0) / 1e6).toFixed(0)} mUSDC`,
      }),
    },
  }
}

export function withdrawSimLiquidity(
  state: SimState,
  tierKey: TierKey,
  fractionPct: number
): { state: SimState; error?: string } {
  const tier = state.tiers[tierKey]
  const pct = Math.max(1, Math.min(100, Math.round(fractionPct)))
  const shares = (tier.userShares * BigInt(pct)) / 100n
  if (shares <= 0n) return { state, error: "InsufficientShares()" }

  const out0 = (shares * tier.reserve0) / tier.totalSupply
  const out1 = (shares * tier.reserve1) / tier.totalSupply
  const nextFb = state.flashblock + 1

  return {
    state: {
      ...state,
      flashblock: nextFb,
      userUsdc: state.userUsdc + out0,
      userWeth: state.userWeth + out1,
      tiers: {
        ...state.tiers,
        [tierKey]: {
          ...tier,
          reserve0: tier.reserve0 - out0,
          reserve1: tier.reserve1 - out1,
          totalSupply: tier.totalSupply - shares,
          userShares: tier.userShares - shares,
        },
      },
      tape: pushTape(state.tape, {
        id: `sim-wd-${nextFb}`,
        kind: "Withdraw",
        tierKey,
        flashblock: nextFb,
        summary: `Ungated exit (${pct}%)${tier.paused ? " while PAUSED" : ""}: +${(Number(out1) / 1e18).toFixed(3)} mWETH + $${(Number(out0) / 1e6).toFixed(0)}`,
      }),
    },
  }
}

export function tuneSimParams(
  state: SimState,
  tierKey: TierKey,
  next: CurveParams,
  viaIntent = false
): { state: SimState; error?: string } {
  const tier = state.tiers[tierKey]
  const m = tier.mandate

  if (next.gammaBps < m.gammaMinBps || next.gammaBps > m.gammaMaxBps) {
    return {
      state,
      error: `GammaOutOfBounds(${next.gammaBps}, ${m.gammaMinBps}, ${m.gammaMaxBps})`,
    }
  }
  if (next.baseSpreadBps < m.baseSpreadMinBps || next.baseSpreadBps > m.baseSpreadMaxBps) {
    return {
      state,
      error: `BaseSpreadOutOfBounds(${next.baseSpreadBps}, ${m.baseSpreadMinBps}, ${m.baseSpreadMaxBps})`,
    }
  }
  if (next.kappaBps < m.kappaMinBps || next.kappaBps > m.kappaMaxBps) {
    return {
      state,
      error: `KappaOutOfBounds(${next.kappaBps}, ${m.kappaMinBps}, ${m.kappaMaxBps})`,
    }
  }
  if (next.maxShiftBps > m.maxShiftCapBps) {
    return {
      state,
      error: `MaxShiftExceedsCap(${next.maxShiftBps}, ${m.maxShiftCapBps})`,
    }
  }
  if (next.maxSwapFractionBps <= 0 || next.maxSwapFractionBps > m.maxSwapFractionCapBps) {
    return {
      state,
      error: `SwapFractionExceedsCap(${next.maxSwapFractionBps}, ${m.maxSwapFractionCapBps})`,
    }
  }

  const nextFb = state.flashblock + 1
  return {
    state: {
      ...state,
      flashblock: nextFb,
      tiers: {
        ...state.tiers,
        [tierKey]: { ...tier, curveParams: { ...next } },
      },
      tape: pushTape(state.tape, {
        id: `sim-tune-${nextFb}`,
        kind: "Tune",
        tierKey,
        flashblock: nextFb,
        summary: `${viaIntent ? "EIP-712 Intent" : "Curator"} tuned γ=${(next.gammaBps / 10_000).toFixed(2)}, spread=${next.baseSpreadBps} bps, maxShift=${next.maxShiftBps} bps`,
      }),
    },
  }
}

export function adjustSimParamsLive(
  state: SimState,
  tierKey: TierKey,
  patch: Partial<CurveParams> & { sigmaBps?: number; targetSkewEthRatioBps?: number }
): SimState {
  const tier = state.tiers[tierKey]
  let nextReserve0 = tier.reserve0
  let nextReserve1 = tier.reserve1

  if (patch.targetSkewEthRatioBps !== undefined) {
    // Rebalance simulated reserves cleanly keeping total USD value constant while setting desired ETH inventory ratio
    const midUsd = usdPerEthFromSqrtPrice(tier.oracleSqrtPriceX96, false)
    const totalUsd = Number(tier.reserve0) / 1e6 + (Number(tier.reserve1) / 1e18) * midUsd
    const fracDiff = Math.max(-0.85, Math.min(0.85, patch.targetSkewEthRatioBps / 10_000))
    const ethShare = (1 + fracDiff) / 2
    const usdcShare = 1 - ethShare
    const ethUsdVal = totalUsd * ethShare
    nextReserve1 = BigInt(Math.max(1e15, Math.round((ethUsdVal / midUsd) * 1e6))) * 10n ** 12n
    nextReserve0 = BigInt(Math.max(1e6, Math.round(totalUsd * usdcShare * 1e6)))
  }

  const nextCurve: CurveParams = {
    ...tier.curveParams,
    ...(patch.gammaBps !== undefined ? { gammaBps: patch.gammaBps } : {}),
    ...(patch.baseSpreadBps !== undefined ? { baseSpreadBps: patch.baseSpreadBps } : {}),
    ...(patch.kappaBps !== undefined ? { kappaBps: patch.kappaBps } : {}),
    ...(patch.maxShiftBps !== undefined ? { maxShiftBps: patch.maxShiftBps } : {}),
  }

  return {
    ...state,
    tiers: {
      ...state.tiers,
      [tierKey]: {
        ...tier,
        reserve0: nextReserve0,
        reserve1: nextReserve1,
        sigmaBps: patch.sigmaBps ?? tier.sigmaBps,
        curveParams: nextCurve,
      },
    },
  }
}
