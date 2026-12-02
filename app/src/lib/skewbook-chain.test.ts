import { describe, expect, it } from "vitest"

import { LOG_RANGE_LIMIT, blockWindows } from "@/lib/skewbook-chain"

describe("blockWindows", () => {
  it("covers the whole range in windows the public RPC accepts", () => {
    const windows = blockWindows(1_001n, 8_000n)
    expect(windows).toHaveLength(7)
    expect(windows[0]).toEqual({ fromBlock: 1_001n, toBlock: 2_000n })
    expect(windows.at(-1)).toEqual({ fromBlock: 7_001n, toBlock: 8_000n })
    for (const w of windows) expect(w.toBlock - w.fromBlock + 1n).toBeLessThanOrEqual(LOG_RANGE_LIMIT)
    for (let i = 1; i < windows.length; i++) expect(windows[i].fromBlock).toBe(windows[i - 1].toBlock + 1n)
  })

  it("keeps a short or single-block range whole", () => {
    expect(blockWindows(5n, 5n)).toEqual([{ fromBlock: 5n, toBlock: 5n }])
    expect(blockWindows(10n, 400n)).toEqual([{ fromBlock: 10n, toBlock: 400n }])
    expect(blockWindows(10n, 9n)).toEqual([])
  })
})
