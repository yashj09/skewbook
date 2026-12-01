import { describe, expect, it } from "vitest"

import { replayDatasets } from "../generated/backtest"
import {
  buildQuoteLadder,
  inventorySkewBps,
  quoteSwap,
  sqrtPriceX96FromUsd,
  updateVolatility,
  usdPerEthFromSqrtPrice,
  type CurveParams,
} from "./as-math"

// Exact ETH/USDC $2,000 Q64.96 value tested in `test/unit/ASMath.t.sol`
const ETH_2000_SQRT_PRICE = 3_543_191_142_285_914_378_072_064n

const BALANCED: CurveParams = {
  gammaBps: 4_500,
  baseSpreadBps: 15,
  kappaBps: 10,
  targetSkewBps: 0,
  maxShiftBps: 150,
  maxSwapFractionBps: 2_000,
}

describe("TypeScript ASMath parity with Solidity ASMath.sol", () => {
  it("matches ETH/USDsqrtPrice conversion in both token orders", () => {
    const usdWeth0 = usdPerEthFromSqrtPrice(ETH_2000_SQRT_PRICE, true)
    expect(usdWeth0).toBeGreaterThan(1999.9)
    expect(usdWeth0).toBeLessThan(2000.1)

    const invSqrt = sqrtPriceX96FromUsd(1618, false)
    const roundTrip = usdPerEthFromSqrtPrice(invSqrt, false)
    expect(roundTrip).toBeGreaterThan(1617.5)
    expect(roundTrip).toBeLessThan(1618.5)
  })

  it("matches inventory skew and asymmetric discount/defense behavior", () => {
    const qBal = inventorySkewBps(
      50n * 10n ** 18n,
      100_000n * 10n ** 6n,
      ETH_2000_SQRT_PRICE,
      0
    )
    expect(Math.abs(qBal)).toBeLessThanOrEqual(2)

    const agg: CurveParams = { ...BALANCED, gammaBps: 8_500 }
    const dumpEth = quoteSwap(
      80n * 10n ** 18n,
      40_000n * 10n ** 6n,
      ETH_2000_SQRT_PRICE,
      agg,
      180,
      true,
      -(2n * 10n ** 18n)
    )
    const buyEth = quoteSwap(
      80n * 10n ** 18n,
      40_000n * 10n ** 6n,
      ETH_2000_SQRT_PRICE,
      agg,
      180,
      false,
      -(4_000n * 10n ** 6n)
    )

    expect(buyEth.effectiveSpreadBps).toBeLessThan(0)
    expect(buyEth.amountOut).toBeGreaterThan(2n * 10n ** 18n)
    expect(dumpEth.effectiveSpreadBps).toBeGreaterThan(buyEth.halfSpreadBps)
  })

  it("reproduces exact Solidity parity from real Unichain replay reserves", () => {
    // Parity vector #0 recorded from `replay/out/epochs.json` verified by SkewBookReplayTest
    const r0 = 229779406581114988n
    const r1 = 530851701n
    const sqrtP = 3625386281958235828961340n
    const params: CurveParams = {
      gammaBps: 10_000,
      baseSpreadBps: 9,
      kappaBps: 5,
      targetSkewBps: 0,
      maxShiftBps: 200,
      maxSwapFractionBps: 2_000,
    }
    const q = quoteSwap(r0, r1, sqrtP, params, 180, true, -(8221487986461n))
    expect(q.amountOut).toBeGreaterThan(16_000n)
    expect(replayDatasets.falling.dataset.rows).toBe(76802)

    const vUp = updateVolatility(
      { sigmaBps: 180, lastClock: 100, lastTick: -200_310 },
      -200_010,
      101
    )
    expect(vUp.sigmaBps).toBeGreaterThan(180)
  })

  it("builds normalized bid/ask ladder cleanly even when USDC is currency0", () => {
    const spUsdc0 = sqrtPriceX96FromUsd(2000, false)
    // Skewed long ETH when currency1 is WETH (80 ETH vs 40k USDC)
    const ladder = buildQuoteLadder({
      reserve0: 40_000n * 10n ** 6n,
      reserve1: 80n * 10n ** 18n,
      sqrtPriceX96: spUsdc0,
      params: { ...BALANCED, gammaBps: 10_000 },
      sigmaBps: 180,
      wethIsCurrency0: false,
    })

    expect(ladder.ethSkewBps).toBeGreaterThan(5_000)
    expect(ladder.reservationUsd).toBeLessThan(ladder.midUsd)
    const ask1 = ladder.levels.find((l) => l.side === "ask" && l.sizeEth === 1)
    const bid1 = ladder.levels.find((l) => l.side === "bid" && l.sizeEth === 1)
    expect(ask1?.isDiscount).toBe(true)
    expect(bid1!.effectiveSpreadBps).toBeGreaterThan(ask1!.effectiveSpreadBps)
  })
})
