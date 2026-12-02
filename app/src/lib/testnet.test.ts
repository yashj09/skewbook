import { ContractFunctionRevertedError, encodeErrorResult, maxUint256, type Address } from "viem"
import { describe, expect, it } from "vitest"

import { skewBookErrors } from "@/generated/abis"
import { unichainSepoliaDeployment } from "@/generated/deployments"
import { buildDepositQuote, buildLeanView, buildSwapQuote } from "@/lib/product-view"
import { createInitialSimState, triggerSimScenario, type SimTierState } from "@/lib/sim-engine"
import type { LiveTierSnapshot } from "@/lib/skewbook-chain"
import {
  MAX_SQRT_PRICE_LIMIT,
  MIN_SQRT_PRICE_LIMIT,
  buildDepositPlan,
  buildSwapPlan,
  deadlineFrom,
  depositStep,
  minAmountOut,
  parseTokenAmount,
  plainChainError,
  swapStep,
  tierFromSnapshot,
  walletRole,
  withdrawShares,
} from "@/lib/testnet"

/** A snapshot shaped like readAllLiveTelemetry's, built from an engine pool. */
function snapshotOf(tier: SimTierState): LiveTierSnapshot {
  const cfg = unichainSepoliaDeployment.tiers.find((t) => t.key === tier.key)!
  return {
    key: tier.key,
    label: cfg.label,
    hook: cfg.hook,
    poolId: cfg.poolId,
    poolKey: cfg.poolKey,
    reserve0: tier.reserve0,
    reserve1: tier.reserve1,
    wethReserve: tier.reserve1,
    usdcReserve: tier.reserve0,
    totalSupply: tier.totalSupply,
    oracleSqrtPriceX96: tier.oracleSqrtPriceX96,
    oracleUpdatedAt: 0,
    oracleLive: tier.oracleLive,
    truncatedTick: tier.truncatedTick,
    midUsd: 2000,
    ethSkewBps: 0,
    sigmaBps: tier.sigmaBps,
    volClock: tier.volClock,
    paused: tier.paused,
    curveParams: tier.curveParams,
    mandate: tier.mandate,
  }
}

const tilted = triggerSimScenario(createInitialSimState(2000), "balanced", "toxic-sell").tiers.balanced

describe("tierFromSnapshot", () => {
  it("gives the views the same lean and quotes as the engine pool it came from", () => {
    const live = tierFromSnapshot(snapshotOf(tilted), tilted.userShares)
    expect(buildLeanView(live)).toEqual(buildLeanView(tilted))
    expect(buildSwapQuote(live, "buyEth", 1000)).toEqual(buildSwapQuote(tilted, "buyEth", 1000))
  })

  it("carries the wallet's shares for the position", () => {
    expect(tierFromSnapshot(snapshotOf(tilted), 123n).userShares).toBe(123n)
  })
})

describe("parseTokenAmount", () => {
  it("parses plain decimals exactly", () => {
    expect(parseTokenAmount("1.5", 18)).toBe(1_500_000_000_000_000_000n)
    expect(parseTokenAmount(".25", 6)).toBe(250_000n)
    expect(parseTokenAmount("2000", 6)).toBe(2_000_000_000n)
  })

  it("drops digits past the token's decimals and rejects anything else", () => {
    expect(parseTokenAmount("1.1234567", 6)).toBe(1_123_456n)
    for (const bad of ["", "abc", "-1", "1e3", "1.2.3"]) expect(parseTokenAmount(bad, 18)).toBe(0n)
  })
})

describe("buildSwapPlan", () => {
  it("sells WETH (currency1) for USDC with the lowest price limit", () => {
    const plan = buildSwapPlan("sellEth", "1")
    expect(plan.zeroForOne).toBe(false)
    expect(plan.inToken).toBe(unichainSepoliaDeployment.demoWeth)
    expect(plan.params).toEqual({
      zeroForOne: false,
      amountSpecified: -(10n ** 18n),
      sqrtPriceLimitX96: MAX_SQRT_PRICE_LIMIT,
    })
  })

  it("buys WETH with USDC (currency0) as an exact input", () => {
    const plan = buildSwapPlan("buyEth", "2500")
    expect(plan.zeroForOne).toBe(true)
    expect(plan.inToken).toBe(unichainSepoliaDeployment.demoUsdc)
    expect(plan.amountIn).toBe(2_500_000_000n)
    expect(plan.params.sqrtPriceLimitX96).toBe(MIN_SQRT_PRICE_LIMIT)
  })

  it("accepts at most 1% less than quoted and expires after five minutes", () => {
    expect(minAmountOut(1_000_000n)).toBe(990_000n)
    expect(deadlineFrom(1_700_000_000_000)).toBe(1_700_000_300n)
  })
})

describe("buildDepositPlan", () => {
  const tier = createInitialSimState(2000).tiers.balanced

  it("adds USDC in the pool's ratio, matching the quote the form shows", () => {
    const plan = buildDepositPlan(tier, 1)!
    const quote = buildDepositQuote(tier, 1)
    if (!quote.ok) throw new Error("quote failed")
    expect(plan.wethRaw).toBe(10n ** 18n)
    expect(Number(plan.usdcRaw) / 1e6).toBeCloseTo(quote.usdcAmount, 6)
    expect(plan.amount0Desired).toBe(plan.usdcRaw)
    expect(plan.amount1Desired).toBe(plan.wethRaw)
  })

  it("asks for at least 95% of the shares the ratio implies", () => {
    const plan = buildDepositPlan(tier, 2)!
    expect(plan.expectedShares).toBe((plan.wethRaw * tier.totalSupply) / tier.reserve1)
    expect(plan.minShares).toBe((plan.expectedShares * 95n) / 100n)
  })

  it("returns nothing for zero", () => {
    expect(buildDepositPlan(tier, 0)).toBeNull()
  })
})

describe("withdrawShares", () => {
  it("burns the chosen share of the position, clamped to 0..100%", () => {
    expect(withdrawShares(400n, 25)).toBe(100n)
    expect(withdrawShares(400n, 100)).toBe(400n)
    expect(withdrawShares(400n, 150)).toBe(400n)
    expect(withdrawShares(400n, -5)).toBe(0n)
  })
})

describe("form steps", () => {
  const ready = { connected: true, rightChain: true }

  it("walks a swap from connect to approve to swap", () => {
    const funds = { amountIn: 10n, balance: 100n, allowance: 0n }
    expect(swapStep({ connected: false, rightChain: false }, funds)).toBe("connect")
    expect(swapStep({ connected: true, rightChain: false }, funds)).toBe("switch-network")
    expect(swapStep(ready, { ...funds, balance: 5n })).toBe("no-funds")
    expect(swapStep(ready, funds)).toBe("approve")
    expect(swapStep(ready, { ...funds, allowance: maxUint256 })).toBe("swap")
  })

  it("approves ETH, then USDC, then deposits, and stops while paused", () => {
    const plan = buildDepositPlan(createInitialSimState(2000).tiers.balanced, 1)!
    const wallet = {
      plan,
      paused: false,
      wethBalance: 10n ** 20n,
      usdcBalance: 10n ** 12n,
      wethAllowance: 0n,
      usdcAllowance: 0n,
    }
    expect(depositStep(ready, wallet)).toBe("approve-eth")
    expect(depositStep(ready, { ...wallet, wethAllowance: maxUint256 })).toBe("approve-usdc")
    expect(
      depositStep(ready, { ...wallet, wethAllowance: maxUint256, usdcAllowance: maxUint256 })
    ).toBe("deposit")
    expect(depositStep(ready, { ...wallet, paused: true })).toBe("paused")
    expect(depositStep(ready, { ...wallet, usdcBalance: 0n })).toBe("no-funds")
  })
})

describe("walletRole", () => {
  const roles = {
    admin: "0x00000000000000000000000000000000000000aa" as Address,
    curator: "0x00000000000000000000000000000000000000Bb" as Address,
    guardian: "0x00000000000000000000000000000000000000cc" as Address,
  }

  it("matches addresses without regard to case", () => {
    expect(walletRole("0x00000000000000000000000000000000000000bb", roles)).toEqual({
      canTune: true,
      canPause: false,
      label: "Curator",
    })
    expect(walletRole(roles.guardian, roles).label).toBe("Guardian")
    expect(walletRole(roles.admin, roles)).toEqual({ canTune: true, canPause: true, label: "Admin" })
    const deployer = { admin: roles.admin, curator: roles.admin, guardian: roles.admin }
    expect(walletRole(roles.admin, deployer).label).toBe("Admin, curator and guardian")
  })

  it("is view only without a wallet or roles", () => {
    expect(walletRole(undefined, roles).label).toBe("View only")
    expect(walletRole(roles.admin, null).canTune).toBe(false)
  })
})

describe("plainChainError", () => {
  it("turns a decoded contract error into a sentence and keeps the error itself", () => {
    const err = new ContractFunctionRevertedError({
      abi: skewBookErrors,
      data: encodeErrorResult({ abi: skewBookErrors, errorName: "Paused" }),
      functionName: "swap",
    })
    expect(plainChainError(err)).toEqual({
      message: "Trading and new deposits are paused for this pool. Withdrawals stay open.",
      detail: "Paused()",
    })
  })

  it("decodes the demo tokens' own errors", () => {
    const err = new ContractFunctionRevertedError({
      abi: [],
      data: "0xfb8f41b2000000000000000000000000b1ab6a2ca035ecd56e8b2074b91541835b838c0300000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000de0b6b3a7640000",
      functionName: "swap",
    })
    expect(plainChainError(err)).toEqual({
      message: "Approve the token first. The pool is not allowed to move it yet.",
      detail: "ERC20InsufficientAllowance()",
    })
  })

  it("explains wallet refusals and unknown failures in plain words", () => {
    expect(plainChainError(new Error("User rejected the request.")).message).toBe(
      "You cancelled the request in your wallet."
    )
    expect(plainChainError(new Error("insufficient funds for gas * price + value")).message).toBe(
      "The wallet has no Unichain Sepolia ETH to pay for gas."
    )
    expect(plainChainError("boom")).toEqual({
      message: "The transaction did not go through.",
      detail: "boom",
    })
  })
})
