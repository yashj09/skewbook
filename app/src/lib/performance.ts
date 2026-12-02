/**
 * The Performance view's numbers, from the generated replay of two real Unichain weeks.
 * The day-by-day points are ported from the old desk's ReplayScrubber.
 */
import { replayDatasets, type ReplayRegimeKey } from "@/generated/backtest"
import type { TierKey } from "@/generated/deployments"
import { TIER_COPY, TIER_ORDER } from "@/lib/product-view"

export const WEEKS: readonly ReplayRegimeKey[] = ["falling", "rising"]

/** One day of one replayed week: every position's value on $1,000, and what the market did. */
export interface ReplayDayPoint {
  /** 0 is the start of the week, 1..7 the end of each day. */
  day: number
  label: string
  ethPrice: number
  pool: number
  passiveModerate: number
  passiveNarrow: number
  holding: number
  /** Re-centres the ±1% position needed so far that week. */
  narrowRebalancesSoFar: number
  /** Re-centres the pool needed so far that week. */
  poolRebalancesSoFar: number
  /** Trades the pool filled at a better-than-fair price so far that week. */
  discountFillsSoFar: number
  /** Volatility the pool measured that day, in hundredths of a percent. */
  avgSigmaBps: number
}

/** The week day by day for one pool, with the two re-centring passive positions and holding. */
export function buildReplayDays(week: ReplayRegimeKey, tierKey: TierKey): ReplayDayPoint[] {
  const ds = replayDatasets[week]
  const rows = ds.strategies[`skewbook_${tierKey}`]
  const moderate = ds.strategies.passive_moderate
  const narrow = ds.strategies.passive_narrow
  const capital = ds.dataset.capitalUsdc

  const points: ReplayDayPoint[] = [
    {
      day: 0,
      label: "Start",
      ethPrice: Number(rows[0].openPrice),
      pool: capital,
      passiveModerate: capital,
      passiveNarrow: capital,
      holding: capital,
      narrowRebalancesSoFar: 0,
      poolRebalancesSoFar: 0,
      discountFillsSoFar: 0,
      avgSigmaBps: rows[0].avgSigmaBps,
    },
  ]
  let narrowRebalances = 0
  let poolRebalances = 0
  let discountFills = 0
  rows.forEach((row, i) => {
    narrowRebalances += narrow[i].recentres
    poolRebalances += row.recentres
    discountFills += row.discountFills
    points.push({
      day: i + 1,
      label: `Day ${i + 1}`,
      ethPrice: Number(row.closePrice),
      pool: Number(row.nav) / 1e6,
      passiveModerate: Number(moderate[i].nav) / 1e6,
      passiveNarrow: Number(narrow[i].nav) / 1e6,
      holding: Number(row.hodlValue) / 1e6,
      narrowRebalancesSoFar: narrowRebalances,
      poolRebalancesSoFar: poolRebalances,
      discountFillsSoFar: discountFills,
      avgSigmaBps: row.avgSigmaBps,
    })
  })
  return points
}

export type StrategyKey =
  | `skewbook_${TierKey}`
  | "passive_wide"
  | "passive_moderate"
  | "passive_narrow"

/** One row of the per-pool table: both weeks against holding, and the work it took. */
export interface PerformanceRow {
  key: StrategyKey
  name: string
  description: string
  isSkewBook: boolean
  /** Dollars ahead of (positive) or behind holding, per $1,000, in each week. */
  vsHoldUsd: Record<ReplayRegimeKey, number>
  /** Manual re-centres over both weeks. */
  rebalances: number
  /** Fees earned over both weeks, per $1,000. */
  feesUsd: number
}

const PASSIVE_ROWS = [
  { key: "passive_wide", name: "Wide passive", description: "A wide range, never rebalanced" },
  { key: "passive_moderate", name: "±5% passive", description: "Re-centred once a day" },
  { key: "passive_narrow", name: "±1% passive", description: "Re-centred whenever price leaves it" },
] as const

/** The three pools, then the three passive Uniswap positions they are compared with. */
export function buildPerformanceRows(): PerformanceRow[] {
  const row = (key: StrategyKey, name: string, description: string, isSkewBook: boolean) => {
    const summaries = WEEKS.map((week) => replayDatasets[week].summary[key])
    return {
      key,
      name,
      description,
      isSkewBook,
      vsHoldUsd: Object.fromEntries(
        WEEKS.map((week, i) => [
          week,
          Number(summaries[i].finalNavUsdc) - Number(summaries[i].finalHodlUsdc),
        ])
      ) as Record<ReplayRegimeKey, number>,
      rebalances: summaries.reduce((sum, s) => sum + s.totalRecentres, 0),
      feesUsd: summaries.reduce((sum, s) => sum + Number(s.totalFeesUsdc), 0),
    }
  }
  return [
    ...TIER_ORDER.map((tier) =>
      row(`skewbook_${tier}`, `${TIER_COPY[tier].name} pool`, TIER_COPY[tier].meaning, true)
    ),
    ...PASSIVE_ROWS.map((p) => row(p.key, p.name, p.description, false)),
  ]
}
