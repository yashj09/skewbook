import { describe, expect, it } from "vitest"

import {
  buildTrackRecordSummary,
  computePositiveEpochs,
  formatBps,
  formatSignedTokenAmount,
  formatTokenAmount,
  formatWadRatio,
  shortAddress,
  WAD,
  ZERO,
  type EpochRecordTuple,
  type EscrowTrancheTuple,
} from "@/lib/track-record"

const CURATOR = "0x4cD4E157D78E7faDE3d977CcE800765300608fdB" as const
const OTHER = "0x1111111111111111111111111111111111111111" as const
const B = BigInt

describe("track record formatting", () => {
  it("formats signed and unsigned token values with adaptive precision and clean zero", () => {
    expect(formatTokenAmount(B("170000000000000000"))).toBe("0.17")
    expect(formatTokenAmount(B("27150000000000000"))).toBe("0.0272")
    expect(formatTokenAmount(B(100) * WAD)).toBe("100.00")

    expect(formatSignedTokenAmount(B("136000000000000000"))).toBe("+0.136")
    expect(formatSignedTokenAmount(B("-4260000000000000000"))).toBe("−4.26")
    expect(formatSignedTokenAmount(B("-1000000000000"))).toBe("0.00")
  })

  it("formats WAD ratios, basis points, and addresses cleanly", () => {
    expect(formatWadRatio(B("1000849000000000000"))).toBe("1.0008×")
    expect(formatBps(8.49)).toBe("+8.5 bps")
    expect(formatBps(-0.01)).toBe("0.0 bps")
    expect(formatBps(45, false, 0)).toBe("45 bps")
    expect(shortAddress(CURATOR)).toBe("0x4cD4…8fdB")
  })
})

describe("buildTrackRecordSummary", () => {
  it("aggregates Sepolia-shaped live epoch, tenure, aum cap, and escrow data", () => {
    const records: EpochRecordTuple[] = [
      {
        fees: B("170000000000000000"),
        navEnd: B("160136000000000000000"),
        hodlEnd: B("160000000000000000000"),
        alpha: B("136000000000000000"),
        ratioChange: B("849000000000000"),
        drawdown: 0,
        feePaid: B("27156920767243476"),
      },
    ]
    const escrow: EscrowTrancheTuple[] = [
      {
        curator: CURATOR,
        epoch: 0,
        vestsAt: 2,
        shares: B("13578460383621738"),
        m0: WAD,
        m1: B("1000679000000000000"),
      },
    ]

    const summary = buildTrackRecordSummary({
      curator: CURATOR,
      currentEpochIndex: 1,
      aumCap: B(150) * WAD,
      pay: {
        perfFeeBps: 2000,
        aumCapBase: B(100) * WAD,
        aumCapStep: B(50) * WAD,
        vestEpochs: 2,
        settlementGrace: 300,
      },
      tenure: {
        basket: { amount0: B(80) * WAD, amount1: B(80) * WAD, shares: B(100) * WAD },
        relativeHighWaterMark: B("1000679000000000000"),
        ratioAtOpen: B("1000679000000000000"),
      },
      escrow,
      records,
    })

    expect(summary.positiveEpochs).toBe(1)
    expect(summary.settledCount).toBe(1)
    expect(summary.cumulativeAlpha).toBe(B("136000000000000000"))
    expect(summary.escrowedShares).toBe(B("13578460383621738"))
    expect(summary.nextVestEpoch).toBe(2)
    expect(summary.rows[0]?.escrow).toEqual({
      kind: "escrowed",
      vestsAt: 2,
      shares: B("13578460383621738"),
    })
  })

  it("reads cumulative alpha from the final record rather than summing epochs and flags cleared vs multi-curator status", () => {
    const records: EpochRecordTuple[] = [
      {
        fees: WAD,
        navEnd: B(102) * WAD,
        hodlEnd: B(100) * WAD,
        alpha: B(2) * WAD,
        ratioChange: B("20000000000000000"),
        drawdown: 0,
        feePaid: B("400000000000000000"),
      },
      {
        fees: WAD,
        navEnd: B(99) * WAD,
        hodlEnd: B(100) * WAD,
        alpha: B(-1) * WAD,
        ratioChange: B("-30000000000000000"),
        drawdown: 100,
        feePaid: ZERO,
      },
    ]

    const singleCurator = buildTrackRecordSummary({
      curator: CURATOR,
      currentEpochIndex: 2,
      aumCap: B(100) * WAD,
      escrow: [
        {
          curator: OTHER,
          epoch: 0,
          vestsAt: 3,
          shares: WAD,
          m0: WAD,
          m1: WAD,
        },
      ],
      records,
    })

    expect(singleCurator.cumulativeAlpha).toBe(B(-1) * WAD)
    expect(singleCurator.totalFees).toBe(B(2) * WAD)
    expect(singleCurator.escrowedShares).toBe(ZERO)
    expect(singleCurator.nextVestEpoch).toBeNull()
    expect(singleCurator.rows[0]?.escrow).toEqual({ kind: "cleared" })
    expect(singleCurator.rows[1]?.escrow).toEqual({ kind: "none" })

    const multiCurator = buildTrackRecordSummary({
      curator: CURATOR,
      currentEpochIndex: 5,
      aumCap: B(100) * WAD,
      escrow: [],
      records,
    })
    expect(multiCurator.rows[0]?.escrow).toEqual({ kind: "unknown" })
  })

  it("falls back to positive ratioChange count when AUM cap step is zero", () => {
    const records: EpochRecordTuple[] = [
      { fees: ZERO, navEnd: ZERO, hodlEnd: ZERO, alpha: ZERO, ratioChange: B(1), drawdown: 0, feePaid: ZERO },
      { fees: ZERO, navEnd: ZERO, hodlEnd: ZERO, alpha: ZERO, ratioChange: B(-1), drawdown: 5, feePaid: ZERO },
    ]
    expect(
      computePositiveEpochs(
        B(50) * WAD,
        { perfFeeBps: 2000, aumCapBase: B(50) * WAD, aumCapStep: ZERO, vestEpochs: 2, settlementGrace: 300 },
        records
      )
    ).toBe(1)
  })
})
