import { describe, expect, it } from "vitest"
import { getAddress } from "viem"

import {
  demoTokenAbi,
  pythOracleAbi,
  skewBookAbi,
  skewBookErrors,
  skewBookFactoryAbi,
  skewBookFaucetAbi,
  skewBookRouterAbi,
  v4QuoterAbi,
} from "../generated/abis"
import { replayDatasets } from "../generated/backtest"
import { unichainSepoliaDeployment } from "../generated/deployments"

describe("generated SkewBook artifacts", () => {
  it("exports valid Unichain Sepolia 3-tier deployment metadata", () => {
    expect(unichainSepoliaDeployment.chainId).toBe(1301)
    expect(unichainSepoliaDeployment.tiers).toHaveLength(3)

    for (const tier of unichainSepoliaDeployment.tiers) {
      expect(getAddress(tier.hook)).toBe(tier.hook)
      expect(tier.poolKey.hooks).toBe(tier.hook)
      // All SkewBook hook addresses encode exact 0x2AC8 permission bits in bottom 14 bits.
      expect(BigInt(tier.hook) & BigInt(0x3fff)).toBe(BigInt(0x2ac8))
    }
  })

  it("includes merged Solidity error ABIs and 160,472 replay rows", () => {
    expect(skewBookErrors.length).toBeGreaterThan(15)
    expect(skewBookAbi.length).toBeGreaterThan(20)
    expect(skewBookRouterAbi.length).toBeGreaterThan(5)
    expect(skewBookFactoryAbi.length).toBeGreaterThan(4)
    expect(skewBookFaucetAbi.length).toBeGreaterThan(3)
    expect(demoTokenAbi.length).toBeGreaterThan(10)
    expect(pythOracleAbi.length).toBeGreaterThan(4)
    expect(v4QuoterAbi.length).toBeGreaterThan(3)

    const totalSwaps = replayDatasets.falling.dataset.rows + replayDatasets.rising.dataset.rows
    expect(totalSwaps).toBe(160472)
  })
})
