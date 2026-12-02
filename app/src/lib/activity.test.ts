import { describe, expect, it } from "vitest"

import { buildActivityRows, describeTapeItem } from "@/lib/activity"
import {
  createInitialSimState,
  depositSimLiquidity,
  executeSimSwap,
  triggerSimScenario,
  tuneSimParams,
  withdrawSimLiquidity,
} from "@/lib/sim-engine"

/** Model terms that must not reach the table. */
const JARGON = /mWETH|mUSDC|γ|σ|sigma|gamma|bps|Pyth aged|TWAP|pause\(true\)/

describe("describeTapeItem", () => {
  it("puts every Demo event in plain words", () => {
    let sim = createInitialSimState(2000)
    sim = executeSimSwap(sim, "balanced", "sellEth", 1).state
    sim = executeSimSwap(sim, "balanced", "buyEth", 500).state
    sim = depositSimLiquidity(sim, "balanced", 2000, 1).state
    sim = triggerSimScenario(sim, "balanced", "toggle-pause")
    sim = withdrawSimLiquidity(sim, "balanced", 25).state
    sim = triggerSimScenario(sim, "balanced", "toggle-pause")
    sim = triggerSimScenario(sim, "balanced", "toggle-stale")
    sim = triggerSimScenario(sim, "balanced", "toggle-stale")
    sim = triggerSimScenario(sim, "balanced", "vol-spike")
    const params = { ...sim.tiers.balanced.curveParams, gammaBps: 12_000 }
    sim = tuneSimParams(sim, "balanced", params, true).state

    const rows = buildActivityRows({ mode: "demo", tape: sim.tape })
    expect(rows.map((r) => r.kind)).toEqual([
      "Tune",
      "Market",
      "Safety",
      "Safety",
      "Safety",
      "Withdrawal",
      "Safety",
      "Deposit",
      "Trade",
      "Trade",
      "Deposit",
    ])
    for (const row of rows) expect(row.summary).not.toMatch(JARGON)
    expect(rows[0].summary).toBe("Signed intent set the lean to 1.20 and the spread to 0.09%, at most 2.00% from fair")
    expect(rows[5].summary).toMatch(/^Took out 25%: .* ETH and \$.* USDC, while the pool was paused$/)
    expect(rows.at(-1)!.summary).toBe("Added 20.000 ETH and $40,000.00 USDC")
    expect(rows.every((r) => r.href === null)).toBe(true)
  })

  it("reads the on-chain tape's summaries and links each to Uniscan", () => {
    const rows = buildActivityRows({
      mode: "testnet",
      tape: [
        {
          id: "0xabc-1",
          kind: "Swap",
          tierKey: "safe",
          blockNumber: 69_205_990n,
          txHash: "0xabc",
          summary: "Buy 0.617 mWETH <-> 1000.00 mUSDC (-3 bps)",
        },
        {
          id: "0xdef-0",
          kind: "Tune",
          tierKey: "aggressive",
          blockNumber: 69_205_980n,
          txHash: "0xdef",
          summary: "Signed Intent tuned gamma=1.40, base=7 bps",
        },
      ],
    })
    expect(rows[0]).toMatchObject({
      kind: "Trade",
      pool: "Safe",
      block: 69_205_990,
      summary: "Bought 0.617 ETH for $1,000.00 USDC, 0.03% better than the fair price",
      href: "https://sepolia.uniscan.xyz/tx/0xabc",
    })
    expect(rows[1].summary).toBe("Signed intent set the lean to 1.40 and the spread to 0.07%")
  })

  it("falls back to the raw summary with token names cleaned up", () => {
    expect(describeTapeItem({ kind: "Deposit", summary: "Something new with mWETH" })).toEqual({
      kind: "Deposit",
      summary: "Something new with ETH",
    })
  })
})
