import { describe, expect, it } from "vitest"

import {
  buildDepositQuote,
  buildLeanView,
  buildPosition,
  buildProofWeek,
  buildReplayNote,
  buildSwapQuote,
  buildTierReplay,
  buildWithdrawQuote,
  explainSwapPrice,
  describeVsFair,
  formatSignedUsd,
  skewBpsFromEthShare,
} from "@/lib/product-view"
import {
  adjustSimParamsLive,
  createInitialSimState,
  depositSimLiquidity,
  triggerSimScenario,
  withdrawSimLiquidity,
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

describe("position, deposit and withdraw views", () => {
  it("starts with a quarter of each pool and tracks a deposit and a withdrawal", () => {
    const start = createInitialSimState(2000)
    const before = buildPosition(start.tiers.balanced)
    expect(before.sharePct).toBeCloseTo(25, 1)
    expect(before.valueUsd).toBeCloseTo(20_000, 0)

    const quote = buildDepositQuote(start.tiers.balanced, 1)
    expect(quote).toMatchObject({ ok: true, ethAmount: 1 })
    if (!quote.ok) return
    // Proportional: 1 ETH in a 20 ETH / $40,000 pool brings $2,000.
    expect(quote.usdcAmount).toBeCloseTo(2000, 2)

    const deposited = depositSimLiquidity(start, "balanced", quote.usdcAmount, quote.ethAmount)
    expect(deposited.error).toBeUndefined()
    const after = buildPosition(deposited.state.tiers.balanced)
    expect(after.valueUsd).toBeCloseTo(before.valueUsd + 4000, 0)
    expect(after.sharePct).toBeGreaterThan(before.sharePct)

    const wd = buildWithdrawQuote(deposited.state.tiers.balanced, 50)
    const withdrawn = withdrawSimLiquidity(deposited.state, "balanced", 50)
    expect(withdrawn.error).toBeUndefined()
    const left = buildPosition(withdrawn.state.tiers.balanced)
    expect(left.valueUsd).toBeCloseTo(after.valueUsd - wd.valueUsd, 0)
    expect(wd.valueUsd).toBeCloseTo(after.valueUsd / 2, 0)
  })

  it("rejects an empty deposit in plain words", () => {
    const tier = createInitialSimState(2000).tiers.balanced
    expect(buildDepositQuote(tier, 0)).toEqual({ ok: false, message: "Enter an amount above zero." })
  })
})

describe("replay summaries", () => {
  it("reports each pool against holding and the honest facts behind the note", () => {
    const balanced = buildTierReplay("balanced")
    expect(balanced.selloffVsHoldUsd).toBeCloseTo(buildProofWeek("falling", "balanced").skewbookVsHoldUsd, 6)
    expect(balanced.manualRebalances).toBe(0)

    const note = buildReplayNote()
    const worst = Math.max(
      ...["safe", "balanced", "aggressive"].flatMap((k) => {
        const r = buildTierReplay(k as "safe")
        return [-r.selloffVsHoldUsd, -r.rallyVsHoldUsd]
      })
    )
    expect(note.largestShortfallUsd).toBeCloseTo(Math.max(0, worst), 6)
    expect(note.widePassiveRallyVsHoldUsd).toBeGreaterThan(0)
  })
})

describe("explainSwapPrice", () => {
  it("says whether a trade moves the vault toward or away from balance", () => {
    const base = createInitialSimState(2000).tiers.balanced
    const away = buildSwapQuote(base, "sellEth", 1)
    if (!away.ok) throw new Error("expected a quote")
    expect(explainSwapPrice(away)).toContain("further from balance")

    const after = triggerSimScenario(createInitialSimState(2000), "balanced", "toxic-sell")
    const toward = buildSwapQuote(after.tiers.balanced, "buyEth", 2000)
    if (!toward.ok) throw new Error("expected a quote")
    expect(explainSwapPrice(toward)).toContain("toward balance")
  })
})
