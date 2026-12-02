import { describe, expect, it } from "vitest"

import { buildLeanView, ethShareFromSkewBps } from "@/lib/product-view"
import {
  adjustSimParamsLive,
  createInitialSimState,
  getSimMetrics,
  previewSimSwap,
} from "@/lib/sim-engine"

/** The skew that puts the vault at `ethSharePct` ETH by value, as the balance control sends it. */
const skewFor = (ethSharePct: number) => Math.round((ethSharePct / 50 - 1) * 10_000)

function withEthShare(ethSharePct: number) {
  const base = createInitialSimState(2000)
  return adjustSimParamsLive(base, "balanced", { targetSkewEthRatioBps: skewFor(ethSharePct) })
    .tiers.balanced
}

describe("adjustSimParamsLive balance control", () => {
  it("sets a realistic vault, not a billion ETH, at 30/70 and 70/30", () => {
    const base = createInitialSimState(2000).tiers.balanced
    const baseValue = getSimMetrics(base).usdcReserveUsd + getSimMetrics(base).wethReserveEth * 2000

    for (const share of [30, 70]) {
      const m = getSimMetrics(withEthShare(share))
      expect(ethShareFromSkewBps(m.ethSkewBps)).toBeCloseTo(share, 1)
      expect(m.wethReserveEth).toBeCloseTo((baseValue * (share / 100)) / 2000, 3)
      expect(m.usdcReserveUsd + m.wethReserveEth * 2000).toBeCloseTo(baseValue, 0)
    }
  })

  it("makes the quotes respond in both directions", () => {
    const usdcHeavy = buildLeanView(withEthShare(30))
    const balanced = buildLeanView(withEthShare(50))
    const ethHeavy = buildLeanView(withEthShare(70))

    // Too much ETH: the vault sells ETH cheaper and pays less for it.
    expect(ethHeavy.buyUsd).toBeLessThan(balanced.buyUsd)
    expect(ethHeavy.sellUsd).toBeLessThan(balanced.sellUsd)
    // Too much USDC: the vault pays more for ETH and sells it dearer.
    expect(usdcHeavy.sellUsd).toBeGreaterThan(balanced.sellUsd)
    expect(usdcHeavy.buyUsd).toBeGreaterThan(balanced.buyUsd)

    const sellOne = (tier: ReturnType<typeof withEthShare>) => {
      const preview = previewSimSwap(tier, "sellEth", 1)
      if (!preview.ok) throw new Error(preview.error)
      return preview.amountOutHuman
    }
    expect(sellOne(withEthShare(30))).toBeGreaterThan(sellOne(withEthShare(70)))
  })

  it("clamps an extreme request to a small share, not to a billion ETH", () => {
    const tier = adjustSimParamsLive(createInitialSimState(2000), "balanced", {
      targetSkewEthRatioBps: -10_000,
    }).tiers.balanced
    // The control caps the skew at 85%, which is 7.5% ETH of an $80,000 vault: 3 ETH.
    expect(Number(tier.reserve1) / 1e18).toBeCloseTo(3, 2)
  })
})
