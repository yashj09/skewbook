import { describe, expect, it } from "vitest"

import { epochSeries, formatUsdc, headlines } from "@/lib/backtest"

describe("backtest headline", () => {
  it("matches the table in the README and replay/BACKTEST.md", () => {
    const rows = headlines.map((row) => [
      row.key,
      formatUsdc(row.grossFeeIncome),
      formatUsdc(row.lpMinusHodl),
      formatUsdc(row.gross5pct),
      formatUsdc(row.shareHwm),
      formatUsdc(row.charterNet),
      formatUsdc(row.charterBeforeClawback),
      `${row.epochsRatioFell} of ${row.epochs}`,
    ])

    expect(rows).toEqual([
      ["wide", "7.19", "−4.26", "0.36", "1.69", "0.00", "0.21", "3 of 7"],
      ["narrow", "238.69", "−64.72", "11.93", "1.64", "0.00", "0.02", "4 of 7"],
      ["moderate", "53.04", "−9.81", "2.65", "2.14", "0.00", "1.58", "4 of 7"],
    ])
  })

  it("charts the day-2 Charter fee the README cites for the moderate vault", () => {
    const [day1, day2] = epochSeries("moderate")

    expect(formatUsdc(day2.charter - day1.charter)).toBe("1.06")
  })

  it("prints a negative that rounds to zero without a sign", () => {
    expect(formatUsdc(-0.001)).toBe("0.00")
  })
})
