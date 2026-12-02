/**
 * The numbers the Vantage landing draws, built from the engine, the replay data and the
 * engine's copy of the deployed mandate. Nothing here is typed by hand.
 */
import type { ReplayRegimeKey } from "@/generated/backtest"
import type { TierKey } from "@/generated/deployments"
import {
  TIER_ORDER,
  buildLeanView,
  buildProofWeek,
  buildSwapQuote,
  formatPct,
  skewBpsFromEthShare,
  type LeanView,
} from "@/lib/product-view"
import {
  adjustSimParamsLive,
  createInitialSimState,
  executeSimSwap,
  type SimTierState,
} from "@/lib/sim-engine"

const STORY_TIER: TierKey = "balanced"
const STORY_ETH_SHARE_PCT = 70
const STORY_TRADE_USDC = 2000

export type MechanismStepKey = "balanced" | "tilted" | "traded"

export interface MechanismStep {
  key: MechanismStepKey
  lean: LeanView
}

export interface MechanismStory {
  steps: [MechanismStep, MechanismStep, MechanismStep]
  trade: {
    payUsd: number
    receiveEth: number
    /** Dollars more than a 0.05% pool at the fair price would have paid out. */
    beatsNormalPoolUsd: number
  }
  /** Half the width of the drawn price track, in hundredths of a percent either side of fair. */
  trackHalfRangeBps: number
}

/**
 * One demo pool in three states: balanced, tilted to 70% ETH by a sell-off, and after one
 * trader buys ETH with $2,000 of USDC at the leaning price. Every state is the engine's own.
 */
export function buildMechanismStory(): MechanismStory {
  const start = createInitialSimState(2000)
  const tilted = adjustSimParamsLive(start, STORY_TIER, {
    targetSkewEthRatioBps: skewBpsFromEthShare(STORY_ETH_SHARE_PCT),
  })
  const quote = buildSwapQuote(tilted.tiers[STORY_TIER], "buyEth", STORY_TRADE_USDC)
  if (!quote.ok) throw new Error(`Story trade could not be quoted: ${quote.message}`)
  const traded = executeSimSwap(tilted, STORY_TIER, "buyEth", STORY_TRADE_USDC)
  if (traded.error) throw new Error(`Story trade failed: ${traded.error}`)

  const steps: MechanismStory["steps"] = [
    { key: "balanced", lean: buildLeanView(start.tiers[STORY_TIER]) },
    { key: "tilted", lean: buildLeanView(tilted.tiers[STORY_TIER]) },
    { key: "traded", lean: buildLeanView(traded.state.tiers[STORY_TIER]) },
  ]
  const widest = Math.max(
    ...steps.flatMap((s) => [Math.abs(s.lean.buyOffsetBps), Math.abs(s.lean.sellOffsetBps)])
  )
  return {
    steps,
    trade: {
      payUsd: quote.payAmount,
      receiveEth: quote.receiveAmount,
      beatsNormalPoolUsd: quote.vsNormalPoolUsd,
    },
    // Round the track out to the next tenth of a percent past the widest quote.
    trackHalfRangeBps: Math.ceil((widest + 1) / 10) * 10,
  }
}

export interface ReplayDay {
  day: string
  safe: number
  balanced: number
  aggressive: number
  widePassive: number
}

export interface ReplayWeekSeries {
  key: ReplayRegimeKey
  ethMovePct: number
  swaps: number
  days: ReplayDay[]
}

/** Every pool and the wide passive position, day by day, in dollars against holding, per $1,000. */
export function buildReplaySeries(): ReplayWeekSeries[] {
  return (["falling", "rising"] as const).map((key) => {
    const weeks = TIER_ORDER.map((tier) => buildProofWeek(key, tier))
    return {
      key,
      ethMovePct: weeks[0].ethMovePct,
      swaps: weeks[0].swapsReplayed,
      days: weeks[0].points.map((point, i) => ({
        day: point.day === "Start" ? "0" : point.day.replace("Day ", ""),
        safe: weeks[0].points[i].skewbook,
        balanced: weeks[1].points[i].skewbook,
        aggressive: weeks[2].points[i].skewbook,
        widePassive: point.widePassive,
      })),
    }
  })
}

export interface LimitRange {
  /** The rule in full, for screen readers. */
  label: string
  /** The rule in two or three words, as drawn. */
  short: string
  /** The allowed range as words, e.g. "0.05 to 2.00". */
  range: string
  /** Allowed range and the pool's current setting, as shares 0..1 of the drawn scale. */
  from: number
  to: number
  current: number | null
  /** The pool's current setting, as words. */
  currentText: string | null
}

/** The mandate drawn as ranges on a scale from zero, with where the Balanced pool sits today. */
export function buildLimitRanges(): LimitRange[] {
  return limitRangesFor(createInitialSimState(2000).tiers[STORY_TIER])
}

/** Any pool's mandate drawn as ranges, with a dot where that pool is set now. */
export function limitRangesFor(tier: SimTierState): LimitRange[] {
  const m = tier.mandate
  const p = tier.curveParams
  const gamma = (bps: number) => (bps / 10_000).toFixed(2)
  const pct = (bps: number, digits = 2) => formatPct(bps / 100, digits)
  return [
    {
      label: "How hard the price may lean",
      short: "Lean",
      range: `${gamma(m.gammaMinBps)} to ${gamma(m.gammaMaxBps)}`,
      from: m.gammaMinBps / m.gammaMaxBps,
      to: 1,
      current: p.gammaBps / m.gammaMaxBps,
      currentText: gamma(p.gammaBps),
    },
    {
      label: "Resting spread on each side",
      short: "Resting spread",
      range: `${pct(m.baseSpreadMinBps)} to ${pct(m.baseSpreadMaxBps)}`,
      from: m.baseSpreadMinBps / m.baseSpreadMaxBps,
      to: 1,
      current: p.baseSpreadBps / m.baseSpreadMaxBps,
      currentText: pct(p.baseSpreadBps),
    },
    {
      label: "Furthest the price may move from fair",
      short: "Distance from fair",
      range: `max ${pct(m.maxShiftCapBps)}`,
      from: 0,
      to: 1,
      current: p.maxShiftBps / m.maxShiftCapBps,
      currentText: pct(p.maxShiftBps),
    },
    {
      label: "Most of the vault one trade may take",
      short: "One trade's share of the vault",
      range: `max ${pct(m.maxSwapFractionCapBps, 0)}`,
      from: 0,
      to: 1,
      current: p.maxSwapFractionBps / m.maxSwapFractionCapBps,
      currentText: pct(p.maxSwapFractionBps, 0),
    },
    {
      label: "Oldest price feed the pool will trust",
      short: "Price feed age",
      range: `max ${m.oracleMaxAge} s`,
      from: 0,
      to: 1,
      current: null,
      currentText: null,
    },
  ]
}
