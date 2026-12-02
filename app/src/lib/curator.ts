/**
 * The Curator view's logic: the tune draft, and the three "try to break the rules" tests,
 * ported from the old desk's Guardrail Proof Lab and run against the engine in Demo or as
 * eth_call simulations on Unichain Sepolia in Testnet.
 */
import { toHex, type Address, type Hex } from "viem"

import { skewBookAbi } from "@/generated/abis"
import { unichainSepoliaDeployment, type TierKey } from "@/generated/deployments"
import type { CurveParams } from "@/lib/as-math"
import { formatPct, formatUsd } from "@/lib/product-view"
import type { SimTierState } from "@/lib/sim-engine"
import { decodeSkewBookError, getTierConfig, sepoliaPublicClient } from "@/lib/skewbook-chain"
import type { PoolRoles } from "@/lib/testnet"

export type Mandate = SimTierState["mandate"]

/** The slider ranges for each tunable setting: the mandate's bounds, in the engine's units. */
export function tuneRanges(m: Mandate) {
  return {
    gammaBps: { min: m.gammaMinBps, max: m.gammaMaxBps, step: 500 },
    baseSpreadBps: { min: m.baseSpreadMinBps, max: m.baseSpreadMaxBps, step: 1 },
    maxShiftBps: { min: 20, max: m.maxShiftCapBps, step: 10 },
    maxSwapFractionBps: { min: 100, max: m.maxSwapFractionCapBps, step: 100 },
  } as const
}

export type TunableKey = keyof ReturnType<typeof tuneRanges>

/** How each setting reads in words. */
export const TUNE_COPY: Record<TunableKey, { label: string; hint: string; format: (v: number) => string }> = {
  gammaBps: {
    label: "Lean strength",
    hint: "How far the price leans for the same imbalance.",
    format: (v) => (v / 10_000).toFixed(2),
  },
  baseSpreadBps: {
    label: "Resting spread",
    hint: "What each side pays while the vault is balanced.",
    format: (v) => formatPct(v / 100),
  },
  maxShiftBps: {
    label: "Furthest from fair",
    hint: "The most the price may lean away from the fair price.",
    format: (v) => formatPct(v / 100),
  },
  maxSwapFractionBps: {
    label: "One trade's share of the vault",
    hint: "The largest part of the vault a single trade may take.",
    format: (v) => formatPct(v / 100, 0),
  },
}

export function sameParams(a: CurveParams, b: CurveParams): boolean {
  return (Object.keys(a) as Array<keyof CurveParams>).every((k) => a[k] === b[k])
}

export type RuleTest = "lean" | "shift" | "exit"

/** The setting each tune test asks for: just past what the mandate allows. */
export function ruleBreakingParams(
  test: Exclude<RuleTest, "exit">,
  params: CurveParams,
  m: Mandate
): CurveParams {
  return test === "lean"
    ? { ...params, gammaBps: m.gammaMaxBps + 5_000 }
    : { ...params, maxShiftBps: m.maxShiftCapBps + 250 }
}

export interface RuleTestCopy {
  title: string
  attempt: (m: Mandate) => string
}

export const RULE_TESTS: Record<RuleTest, RuleTestCopy> = {
  lean: {
    title: "Lean harder than LPs allowed",
    attempt: (m) =>
      `Ask for a lean strength of ${((m.gammaMaxBps + 5_000) / 10_000).toFixed(2)}, past the ${(m.gammaMaxBps / 10_000).toFixed(2)} limit.`,
  },
  shift: {
    title: "Move the price too far from fair",
    attempt: (m) =>
      `Ask to lean up to ${formatPct((m.maxShiftCapBps + 250) / 100)} from fair, past the ${formatPct(m.maxShiftCapBps / 100)} cap.`,
  },
  exit: {
    title: "Block withdrawals with a pause",
    attempt: () => "Pause the pool, then try to take 10% of a position out.",
  },
}

export interface RuleResult {
  /** "held" when the rule stood: the tune was refused, or the withdrawal went through. */
  outcome: "held" | "broken"
  text: string
  detail: string | null
}

/** A tune test's outcome: refused with the contract's own error is the rule holding. */
export function tuneTestResult(test: Exclude<RuleTest, "exit">, m: Mandate, error: string | null): RuleResult {
  if (!error) {
    return { outcome: "broken", text: "Accepted. The limit did not hold; check the mandate.", detail: null }
  }
  const limit =
    test === "lean"
      ? `lean harder than ${(m.gammaMaxBps / 10_000).toFixed(2)}`
      : `move the price more than ${formatPct(m.maxShiftCapBps / 100)} from fair`
  return { outcome: "held", text: `Refused. The pool will not ${limit}.`, detail: error }
}

export function exitTestResult(
  withdrawn: { eth: number; usdc: number } | null,
  error: string | null,
  where: string,
  by?: string
): RuleResult {
  if (!withdrawn) {
    return { outcome: "broken", text: "The withdrawal did not go through.", detail: error }
  }
  return {
    outcome: "held",
    text: `Allowed. ${where} a 10% withdrawal${by ? ` by ${by}` : ""} still returned ${withdrawn.eth.toFixed(3)} ETH and ${formatUsd(withdrawn.usdc)} USDC.`,
    detail: null,
  }
}

/*
 * SkewBook's `paused` flag lives in storage slot 7 at byte offset 1, packed after
 * `_initialized` (from `forge inspect src/SkewBook.sol:SkewBook storageLayout`).
 */
export const PAUSED_SLOT = 7n
const PAUSED_BYTE_OFFSET = 1n

/** The packed slot value with the `paused` byte set to true and every other byte kept. */
export function withPausedFlag(slotValue: Hex): Hex {
  const current = BigInt(slotValue === "0x" ? 0 : slotValue)
  const mask = 0xffn << (PAUSED_BYTE_OFFSET * 8n)
  return toHex((current & ~mask) | (1n << (PAUSED_BYTE_OFFSET * 8n)), { size: 32 })
}

/** The seed liquidity provider on testnet: the deployer, who holds shares in every pool. */
const SEED_LP = unichainSepoliaDeployment.deployer as Address

/** The admin, curator and guardian of one pool, read from the chain. */
export async function readPoolRoles(tierKey: TierKey): Promise<PoolRoles> {
  const { hook } = getTierConfig(tierKey)
  const [admin, curator, guardian] = await sepoliaPublicClient.multicall({
    allowFailure: false,
    contracts: [
      { address: hook, abi: skewBookAbi, functionName: "admin" },
      { address: hook, abi: skewBookAbi, functionName: "curator" },
      { address: hook, abi: skewBookAbi, functionName: "guardian" },
    ],
  })
  return { admin, curator, guardian }
}

/** Simulates `tune(bad)` from the pool's curator on Unichain Sepolia; returns the revert, or null if it passed. */
export async function simulateTune(tierKey: TierKey, curator: Address, bad: CurveParams): Promise<string | null> {
  try {
    await sepoliaPublicClient.simulateContract({
      account: curator,
      address: getTierConfig(tierKey).hook,
      abi: skewBookAbi,
      functionName: "tune",
      args: [bad],
    })
    return null
  } catch (err) {
    return decodeSkewBookError(err).detail
  }
}

/**
 * Simulates a 10% withdrawal on Unichain Sepolia with the pool forced into pause through a
 * state override, by `holder` if it has shares, otherwise by the seed liquidity provider.
 */
export async function simulatePausedExit(
  tierKey: TierKey,
  holder: Address | undefined
): Promise<{ withdrawn: { eth: number; usdc: number } | null; error: string | null; who: Address }> {
  const { hook } = getTierConfig(tierKey)
  const client = sepoliaPublicClient
  const slot = toHex(PAUSED_SLOT, { size: 32 })
  const raw = (await client.getStorageAt({ address: hook, slot })) ?? "0x"
  const stateOverride = [{ address: hook, stateDiff: [{ slot, value: withPausedFlag(raw) }] }]

  const paused = await client.readContract({ address: hook, abi: skewBookAbi, functionName: "paused", stateOverride })
  if (!paused) return { withdrawn: null, error: "The pause override did not take.", who: SEED_LP }

  const holderShares = holder
    ? await client.readContract({ address: hook, abi: skewBookAbi, functionName: "balanceOf", args: [holder] })
    : 0n
  const who = holder && holderShares > 0n ? holder : SEED_LP
  const shares =
    (who === holder
      ? holderShares
      : await client.readContract({ address: hook, abi: skewBookAbi, functionName: "balanceOf", args: [who] })) / 10n
  try {
    const { result } = await client.simulateContract({
      account: who,
      address: hook,
      abi: skewBookAbi,
      functionName: "withdraw",
      args: [shares, 0n, 0n, who],
      stateOverride,
    })
    const [amount0, amount1] = result
    // currency0 is USDC and currency1 is WETH on Unichain Sepolia.
    return { withdrawn: { usdc: Number(amount0) / 1e6, eth: Number(amount1) / 1e18 }, error: null, who }
  } catch (err) {
    return { withdrawn: null, error: decodeSkewBookError(err).detail, who }
  }
}
