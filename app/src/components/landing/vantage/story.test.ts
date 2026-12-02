import { describe, expect, it } from "vitest"

import { buildProofFacts } from "@/components/landing/facts"
import {
  buildLimitRanges,
  buildMechanismStory,
  buildReplaySeries,
} from "@/components/landing/vantage/story"

describe("buildMechanismStory", () => {
  const story = buildMechanismStory()
  const [balanced, tilted, traded] = story.steps.map((s) => s.lean)

  it("tilts the vault toward ETH and lets the trade bring part of it back", () => {
    expect(balanced.ethSharePct).toBe(50)
    expect(tilted.ethSharePct).toBe(70)
    expect(traded.ethSharePct).toBeLessThan(tilted.ethSharePct)
    expect(traded.ethSharePct).toBeGreaterThan(balanced.ethSharePct)
  })

  it("leans both quotes down while the vault holds too much ETH, and less after the trade", () => {
    expect(tilted.buyUsd).toBeLessThan(balanced.buyUsd)
    expect(tilted.sellUsd).toBeLessThan(balanced.sellUsd)
    expect(traded.buyUsd).toBeGreaterThan(tilted.buyUsd)
    expect(traded.buyUsd).toBeLessThan(balanced.buyUsd)
  })

  it("pays the trader more than a normal pool and draws every quote inside the track", () => {
    expect(story.trade.beatsNormalPoolUsd).toBeGreaterThan(0)
    for (const { lean } of story.steps) {
      expect(Math.abs(lean.buyOffsetBps)).toBeLessThan(story.trackHalfRangeBps)
      expect(Math.abs(lean.sellOffsetBps)).toBeLessThan(story.trackHalfRangeBps)
    }
  })
})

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

describe("buildLimitRanges", () => {
  it("draws the Balanced pool inside every range it has a setting for", () => {
    for (const row of buildLimitRanges()) {
      expect(row.from).toBeGreaterThanOrEqual(0)
      expect(row.to).toBeLessThanOrEqual(1)
      if (row.balanced !== null) {
        expect(row.balanced).toBeGreaterThanOrEqual(row.from)
        expect(row.balanced).toBeLessThanOrEqual(row.to)
      }
    }
  })
})
