import { describe, expect, it } from "vitest"

import {
  buildLeanView,
  buildProofWeek,
  buildSwapQuote,
  describeVsFair,
  formatSignedUsd,
  skewBpsFromEthShare,
} from "@/lib/product-view"
import {
  adjustSimParamsLive,
  createInitialSimState,
  triggerSimScenario,
} from "@/lib/sim-engine"

describe("buildLeanView", () => {
  it("quotes a symmetric spread around the fair price when the vault is balanced", () => {
    const lean = buildLeanView(createInitialSimState(2000).tiers.balanced)
    expect(lean.state).toBe("balanced")
    expect(lean.ethSharePct).toBeCloseTo(50, 1)
    expect(lean.buyUsd).toBeGreaterThan(lean.fairUsd)
    expect(lean.sellUsd).toBeLessThan(lean.fairUsd)
    expect(lean.buyOffsetBps).toBe(-lean.sellOffsetBps)
  })

  it("discounts ETH buyers and charges ETH sellers after a sell-off", () => {
    const after = triggerSimScenario(createInitialSimState(2000), "balanced", "toxic-sell")
    const lean = buildLeanView(after.tiers.balanced)
    expect(lean.state).toBe("tooMuchEth")
    expect(lean.ethSharePct).toBeGreaterThan(60)
    expect(lean.buyOffsetBps).toBeLessThan(lean.restingSpreadBps)
    expect(lean.sellOffsetBps).toBeLessThan(-lean.restingSpreadBps)
    expect(lean.sentence).toContain("too much ETH")
  })

  it("only describes quotes the numbers show", () => {
    for (const share of [10, 30, 50, 70, 90]) {
      const base = createInitialSimState(2000)
      const tier = adjustSimParamsLive(base, "balanced", {
        targetSkewEthRatioBps: skewBpsFromEthShare(share),
      }).tiers.balanced
      const lean = buildLeanView(tier)
      expect(lean.sentence).toContain(describeVsFair(lean.buyOffsetBps))
      expect(lean.sentence).toContain(describeVsFair(lean.sellOffsetBps))
      // A quote above fair is never called a discount against fair.
      expect(lean.sentence).not.toContain("discount")
    }
  })

  it("follows the balance control in both directions", () => {
    const base = createInitialSimState(2000)
    const withShare = (pct: number) =>
      adjustSimParamsLive(base, "balanced", {
        targetSkewEthRatioBps: skewBpsFromEthShare(pct),
      }).tiers.balanced
    const usdcHeavy = buildLeanView(withShare(25))
    expect(usdcHeavy.state).toBe("tooMuchUsdc")
    expect(usdcHeavy.ethSharePct).toBeCloseTo(25, 1)
    expect(usdcHeavy.sellUsd).toBeGreaterThan(usdcHeavy.fairUsd)

    const ethHeavy = buildLeanView(withShare(80))
    expect(ethHeavy.state).toBe("tooMuchEth")
    expect(ethHeavy.ethSharePct).toBeCloseTo(80, 1)
    expect(ethHeavy.buyUsd).toBeLessThan(ethHeavy.fairUsd)
    // Total vault value is unchanged by moving the balance.
    expect(ethHeavy.usdcAmount + ethHeavy.ethAmount * ethHeavy.fairUsd).toBeCloseTo(80_000, 0)
  })
})

describe("buildSwapQuote", () => {
  it("is worse than a normal pool for a trade that unbalances the vault", () => {
    const tier = createInitialSimState(2000).tiers.balanced
    const quote = buildSwapQuote(tier, "sellEth", 1)
    expect(quote.ok).toBe(true)
    if (!quote.ok) return
    expect(quote.vsNormalPoolUsd).toBeLessThan(0)
    expect(quote.ethShareAfterPct).toBeGreaterThan(quote.ethShareBeforePct)
  })

  it("is better than a normal pool for a trade that rebalances the vault", () => {
    const after = triggerSimScenario(createInitialSimState(2000), "balanced", "toxic-sell")
    const quote = buildSwapQuote(after.tiers.balanced, "buyEth", 2000)
    expect(quote.ok).toBe(true)
    if (!quote.ok) return
    expect(quote.vsNormalPoolUsd).toBeGreaterThan(0)
    expect(quote.ethShareAfterPct).toBeLessThan(quote.ethShareBeforePct)
  })

  it("explains an oversized trade in plain words", () => {
    const tier = createInitialSimState(2000).tiers.balanced
    const quote = buildSwapQuote(tier, "sellEth", 15)
    expect(quote).toEqual({
      ok: false,
      message: "That is more than the pool will trade in one go. Try a smaller amount.",
    })
  })
})

describe("buildProofWeek", () => {
  it("shows SkewBook ahead of every passive position in the sell-off week", () => {
    const week = buildProofWeek("falling", "balanced")
    expect(week.points).toHaveLength(8)
    expect(week.ethMovePct).toBeLessThan(0)
    expect(week.skewbookVsHoldUsd).toBeCloseTo(-2.26, 2)
    expect(week.skewbookVsBestPassiveUsd).toBeGreaterThan(0)
    expect(week.skewbookRebalances).toBe(0)
  })

  it("shows the wide passive position winning the rally week", () => {
    const week = buildProofWeek("rising", "balanced")
    expect(week.bestPassive.isWide).toBe(true)
    expect(week.skewbookVsBestPassiveUsd).toBeLessThan(0)
    expect(week.widePassiveVsHoldUsd).toBeGreaterThan(0)
    expect(week.points.at(-1)?.skewbook).toBeCloseTo(week.skewbookVsHoldUsd, 2)
  })
})

describe("describeVsFair", () => {
  it("states direction and distance from the fair price", () => {
    expect(describeVsFair(0)).toBe("at the fair price")
    expect(describeVsFair(4)).toBe("0.04% above fair")
    expect(describeVsFair(-12.5)).toBe("0.13% below fair")
  })
})

describe("formatSignedUsd", () => {
  it("uses explicit signs", () => {
    expect(formatSignedUsd(1.2)).toBe("+$1.20")
    expect(formatSignedUsd(-2.2)).toBe("−$2.20")
    expect(formatSignedUsd(0.001)).toBe("$0.00")
  })
})
