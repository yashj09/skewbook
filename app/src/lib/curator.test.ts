import { describe, expect, it } from "vitest"

import {
  exitTestResult,
  ruleBreakingParams,
  sameParams,
  tuneRanges,
  tuneTestResult,
  withPausedFlag,
} from "@/lib/curator"
import { createInitialSimState, triggerSimScenario, tuneSimParams, withdrawSimLiquidity } from "@/lib/sim-engine"

const tier = createInitialSimState(2000).tiers.balanced
const m = tier.mandate

describe("tune ranges", () => {
  it("lets the sliders reach exactly the mandate's bounds and the pool's current setting", () => {
    const r = tuneRanges(m)
    expect([r.gammaBps.min, r.gammaBps.max]).toEqual([m.gammaMinBps, m.gammaMaxBps])
    expect(r.maxShiftBps.max).toBe(m.maxShiftCapBps)
    expect(r.maxSwapFractionBps.max).toBe(m.maxSwapFractionCapBps)
    const p = tier.curveParams
    expect(p.gammaBps).toBeGreaterThanOrEqual(r.gammaBps.min)
    expect(p.baseSpreadBps).toBeLessThanOrEqual(r.baseSpreadBps.max)
  })

  it("compares drafts field by field", () => {
    expect(sameParams(tier.curveParams, { ...tier.curveParams })).toBe(true)
    expect(sameParams(tier.curveParams, { ...tier.curveParams, kappaBps: 9 })).toBe(false)
  })
})

describe("try to break the rules", () => {
  it("asks for settings just past the mandate, which the engine refuses with the contract's errors", () => {
    let sim = createInitialSimState(2000)
    const lean = tuneSimParams(sim, "balanced", ruleBreakingParams("lean", tier.curveParams, m))
    const shift = tuneSimParams(sim, "balanced", ruleBreakingParams("shift", tier.curveParams, m))
    expect(lean.error).toMatch(/^GammaOutOfBounds\(/)
    expect(shift.error).toMatch(/^MaxShiftExceedsCap\(/)
    expect(tuneTestResult("lean", m, lean.error!)).toEqual({
      outcome: "held",
      text: "Refused. The pool will not lean harder than 2.00.",
      detail: lean.error,
    })
    expect(tuneTestResult("shift", m, null).outcome).toBe("broken")

    sim = triggerSimScenario(sim, "balanced", "toggle-pause")
    const exit = withdrawSimLiquidity(sim, "balanced", 10)
    expect(sim.tiers.balanced.paused).toBe(true)
    expect(exit.error).toBeUndefined()
    const result = exitTestResult({ eth: 0.5, usdc: 1000 }, null, "With the pool paused,")
    expect(result).toMatchObject({ outcome: "held" })
    expect(result.text).toBe("Allowed. With the pool paused, a 10% withdrawal still returned 0.500 ETH and $1,000.00 USDC.")
  })

  it("sets only the paused byte of the packed storage slot", () => {
    // _initialized (byte 0) = 1, paused (byte 1) = 0
    expect(withPausedFlag("0x0000000000000000000000000000000000000000000000000000000000000001")).toBe(
      "0x0000000000000000000000000000000000000000000000000000000000000101"
    )
    expect(withPausedFlag("0x")).toBe("0x0000000000000000000000000000000000000000000000000000000000000100")
  })
})
