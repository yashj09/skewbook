import { describe, expect, it } from "vitest"

import { buildProofFacts } from "@/components/landing/facts"
import { buildReplaySeries } from "@/components/landing/replay-series"

describe("buildReplaySeries", () => {
  it("ends each pool where the proof facts say it ends", () => {
    const facts = buildProofFacts()
    for (const week of buildReplaySeries()) {
      const last = week.days[week.days.length - 1]
      const fact = facts.weeks.find((w) => w.key === week.key)!
      expect(last.safe).toBeCloseTo(fact.poolVsHoldUsd.safe, 6)
      expect(last.balanced).toBeCloseTo(fact.poolVsHoldUsd.balanced, 6)
      expect(last.aggressive).toBeCloseTo(fact.poolVsHoldUsd.aggressive, 6)
      expect(last.widePassive).toBeCloseTo(fact.widePassiveVsHoldUsd, 6)
      expect(week.days[0]).toMatchObject({ safe: 0, balanced: 0, aggressive: 0, widePassive: 0 })
    }
  })
})
