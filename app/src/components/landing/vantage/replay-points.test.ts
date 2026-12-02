import { describe, expect, it } from "vitest"

import { replayDatasets } from "@/generated/backtest"

import data from "./replay-points.json"

describe("replay-points.json", () => {
  it("is a stride sample of exactly the swaps the backtest replays", () => {
    expect(data.weeks.map((w) => w.key)).toEqual(["falling", "rising"])
    for (const week of data.weeks) {
      const key = week.key as "falling" | "rising"
      expect(week.rows).toBe(replayDatasets[key].dataset.rows)
      expect(week.firstTs).toBeGreaterThanOrEqual(replayDatasets[key].dataset.fromTimestamp)
      expect(week.lastTs).toBeLessThanOrEqual(replayDatasets[key].dataset.toTimestamp)
      expect(week.points.length).toBe(Math.ceil(week.rows / data.stride))
    }
  })

  it("keeps prices inside the weeks' replayed range", () => {
    for (const week of data.weeks) {
      const prices = week.points.map((p) => p[1] / 100)
      expect(Math.min(...prices)).toBeGreaterThan(1500)
      expect(Math.max(...prices)).toBeLessThan(2500)
    }
  })
})
