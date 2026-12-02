import { describe, expect, it } from "vitest"

import { buildProofFacts } from "@/components/landing/facts"
import { buildPerformanceRows, buildReplayDays } from "@/lib/performance"

describe("buildReplayDays", () => {
  it("starts every position at $1,000 and runs seven days", () => {
    const days = buildReplayDays("falling", "balanced")
    expect(days).toHaveLength(8)
    expect(days[0]).toMatchObject({ day: 0, pool: 1000, holding: 1000, passiveNarrow: 1000 })
    expect(days.map((d) => d.day)).toEqual([0, 1, 2, 3, 4, 5, 6, 7])
  })

  it("ends where the replay summary ends and only ever adds up re-centres", () => {
    for (const week of ["falling", "rising"] as const) {
      const days = buildReplayDays(week, "safe")
      const last = days.at(-1)!
      const fact = buildProofFacts().weeks.find((w) => w.key === week)!
      expect(last.pool - last.holding).toBeCloseTo(fact.poolVsHoldUsd.safe, 6)
      for (let i = 1; i < days.length; i++) {
        expect(days[i].narrowRebalancesSoFar).toBeGreaterThanOrEqual(days[i - 1].narrowRebalancesSoFar)
      }
    }
  })
})

describe("buildPerformanceRows", () => {
  const rows = buildPerformanceRows()

  it("lists the three pools first, then the three passive positions", () => {
    expect(rows.map((r) => r.key)).toEqual([
      "skewbook_safe",
      "skewbook_balanced",
      "skewbook_aggressive",
      "passive_wide",
      "passive_moderate",
      "passive_narrow",
    ])
    expect(rows.filter((r) => r.isSkewBook)).toHaveLength(3)
  })

  it("agrees with the landing page's facts for both weeks", () => {
    const facts = buildProofFacts()
    for (const week of facts.weeks) {
      expect(rows[1].vsHoldUsd[week.key]).toBeCloseTo(week.poolVsHoldUsd.balanced, 6)
      expect(rows[3].vsHoldUsd[week.key]).toBeCloseTo(week.widePassiveVsHoldUsd, 6)
    }
  })

  it("shows that the pools never re-centre while the narrow passive position does", () => {
    for (const row of rows.filter((r) => r.isSkewBook)) expect(row.rebalances).toBe(0)
    expect(rows[5].rebalances).toBeGreaterThan(rows[4].rebalances)
  })
})
