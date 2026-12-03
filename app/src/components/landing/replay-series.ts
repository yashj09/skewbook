/** The replayed weeks as the landing chart draws them, built from the replay data. */
import type { ReplayRegimeKey } from "@/generated/backtest"
import { TIER_ORDER, buildProofWeek } from "@/lib/product-view"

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
