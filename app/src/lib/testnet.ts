/**
 * Testnet mode, as pure functions: live pool snapshots in the shape the product views already
 * read, the exact arguments each transaction sends, which step a form is on, and what a failed
 * call means in plain words. Ported from the old desk's SwapTab, VaultTab and CuratorTab.
 */
import { decodeErrorResult, parseAbi, type Address, type Hex } from "viem"

import { unichainSepoliaDeployment } from "@/generated/deployments"
import type { SimTierState } from "@/lib/sim-engine"
import { decodeSkewBookError, type LiveTierSnapshot } from "@/lib/skewbook-chain"
import type { SwapSide } from "@/lib/product-view"

/** The product views assume currency0 is USDC and currency1 is WETH, as on Unichain Sepolia. */
const WETH_IS_CURRENCY0: boolean = unichainSepoliaDeployment.wethIsCurrency0
if (WETH_IS_CURRENCY0) {
  throw new Error("Testnet views expect currency0 = USDC and currency1 = WETH")
}

/** A live pool in the engine's shape, so quotes, the lean and positions use one code path. */
export function tierFromSnapshot(snapshot: LiveTierSnapshot, userShares: bigint): SimTierState {
  return {
    key: snapshot.key,
    label: snapshot.label,
    reserve0: snapshot.reserve0,
    reserve1: snapshot.reserve1,
    totalSupply: snapshot.totalSupply,
    userShares,
    oracleSqrtPriceX96: snapshot.oracleSqrtPriceX96,
    truncatedTick: snapshot.truncatedTick,
    oracleLive: snapshot.oracleLive,
    sigmaBps: snapshot.sigmaBps,
    volClock: snapshot.volClock,
    paused: snapshot.paused,
    curveParams: { ...snapshot.curveParams },
    mandate: { ...snapshot.mandate },
  }
}

export const ETH_DECIMALS = 18
export const USDC_DECIMALS = 6

/** "1.5" with 18 decimals is 1.5e18. Anything that is not a plain positive decimal is zero. */
export function parseTokenAmount(input: string, decimals: number): bigint {
  const clean = input.trim()
  if (!/^\d+(\.\d+)?$/.test(clean) && !/^\.\d+$/.test(clean)) return 0n
  const [whole, frac = ""] = clean.split(".")
  const fracPadded = (frac + "0".repeat(decimals)).slice(0, decimals)
  return BigInt(whole || "0") * 10n ** BigInt(decimals) + BigInt(fracPadded || "0")
}

// v4-core TickMath bounds, one step inside: a swap may move the price as far as it needs.
export const MIN_SQRT_PRICE_LIMIT = 4295128740n
export const MAX_SQRT_PRICE_LIMIT = 1461446703485210103287273052203988822378723970341n

/** A swap accepts up to 1% less than the quote it was shown. */
export const SWAP_SLIPPAGE_PCT = 1n
export const SWAP_DEADLINE_SECONDS = 300

export interface SwapPlan {
  zeroForOne: boolean
  amountIn: bigint
  inToken: Address
  inDecimals: number
  outDecimals: number
  params: { zeroForOne: boolean; amountSpecified: bigint; sqrtPriceLimitX96: bigint }
}

/** Selling ETH sends WETH (currency1) for USDC; buying ETH sends USDC (currency0) for WETH. */
export function buildSwapPlan(side: SwapSide, amountInput: string): SwapPlan {
  const sell = side === "sellEth"
  const zeroForOne = sell ? WETH_IS_CURRENCY0 : !WETH_IS_CURRENCY0
  const inDecimals = sell ? ETH_DECIMALS : USDC_DECIMALS
  const amountIn = parseTokenAmount(amountInput, inDecimals)
  return {
    zeroForOne,
    amountIn,
    inToken: sell ? unichainSepoliaDeployment.demoWeth : unichainSepoliaDeployment.demoUsdc,
    inDecimals,
    outDecimals: sell ? USDC_DECIMALS : ETH_DECIMALS,
    params: {
      zeroForOne,
      amountSpecified: -amountIn,
      sqrtPriceLimitX96: zeroForOne ? MIN_SQRT_PRICE_LIMIT : MAX_SQRT_PRICE_LIMIT,
    },
  }
}

export function minAmountOut(quotedOut: bigint): bigint {
  return (quotedOut * (100n - SWAP_SLIPPAGE_PCT)) / 100n
}

export function deadlineFrom(nowMs: number, seconds = SWAP_DEADLINE_SECONDS): bigint {
  return BigInt(Math.floor(nowMs / 1000) + seconds)
}

export interface DepositPlan {
  wethRaw: bigint
  usdcRaw: bigint
  amount0Desired: bigint
  amount1Desired: bigint
  /** Shares the deposit should mint at the pool's current ratio. */
  expectedShares: bigint
  /** The deposit reverts if it would mint fewer than 95% of the expected shares. */
  minShares: bigint
}

/** A proportional deposit: the USDC follows from the ETH typed, at the pool's current ratio. */
export function buildDepositPlan(tier: SimTierState, ethAmount: number): DepositPlan | null {
  const wethRaw = BigInt(Math.round(Math.max(0, ethAmount) * 1e6)) * 10n ** 12n
  const poolWeth = tier.reserve1
  const poolUsdc = tier.reserve0
  if (wethRaw <= 0n || poolWeth <= 0n || poolUsdc <= 0n || tier.totalSupply <= 0n) return null
  const usdcRaw = (wethRaw * poolUsdc) / poolWeth + 1n
  const fromWeth = (wethRaw * tier.totalSupply) / poolWeth
  const fromUsdc = (usdcRaw * tier.totalSupply) / poolUsdc
  const expectedShares = fromWeth < fromUsdc ? fromWeth : fromUsdc
  return {
    wethRaw,
    usdcRaw,
    amount0Desired: usdcRaw,
    amount1Desired: wethRaw,
    expectedShares,
    minShares: (expectedShares * 95n) / 100n,
  }
}

/** The shares a withdrawal of `pct` percent burns. */
export function withdrawShares(userShares: bigint, pct: number): bigint {
  const whole = BigInt(Math.max(0, Math.min(100, Math.round(pct))))
  return (userShares * whole) / 100n
}

export interface WalletState {
  connected: boolean
  rightChain: boolean
}

export type SwapStep = "connect" | "switch-network" | "no-funds" | "approve" | "swap"

/** Which button the swap form shows. */
export function swapStep(
  wallet: WalletState,
  { amountIn, balance, allowance }: { amountIn: bigint; balance: bigint; allowance: bigint }
): SwapStep {
  if (!wallet.connected) return "connect"
  if (!wallet.rightChain) return "switch-network"
  if (amountIn > balance) return "no-funds"
  if (allowance < amountIn) return "approve"
  return "swap"
}

export type DepositStep =
  | "connect"
  | "switch-network"
  | "paused"
  | "no-funds"
  | "approve-eth"
  | "approve-usdc"
  | "deposit"

/** Which button the deposit form shows. */
export function depositStep(
  wallet: WalletState,
  {
    plan,
    paused,
    wethBalance,
    usdcBalance,
    wethAllowance,
    usdcAllowance,
  }: {
    plan: DepositPlan
    paused: boolean
    wethBalance: bigint
    usdcBalance: bigint
    wethAllowance: bigint
    usdcAllowance: bigint
  }
): DepositStep {
  if (!wallet.connected) return "connect"
  if (!wallet.rightChain) return "switch-network"
  if (paused) return "paused"
  if (plan.wethRaw > wethBalance || plan.usdcRaw > usdcBalance) return "no-funds"
  if (wethAllowance < plan.wethRaw) return "approve-eth"
  if (usdcAllowance < plan.usdcRaw) return "approve-usdc"
  return "deposit"
}

export interface PoolRoles {
  admin: Address
  curator: Address
  guardian: Address
}

export interface WalletRole {
  canTune: boolean
  canPause: boolean
  /** "Admin, curator and guardian", "Guardian", "View only"… */
  label: string
}

/** What the connected wallet may do on a pool. The admin may do both. */
export function walletRole(address: Address | undefined, roles: PoolRoles | null): WalletRole {
  if (!address || !roles) return { canTune: false, canPause: false, label: "View only" }
  const me = address.toLowerCase()
  const admin = me === roles.admin.toLowerCase()
  const curator = me === roles.curator.toLowerCase()
  const guardian = me === roles.guardian.toLowerCase()
  const canTune = admin || curator
  const canPause = admin || guardian
  const held = [admin && "admin", curator && "curator", guardian && "guardian"].filter(
    (part): part is string => Boolean(part)
  )
  const words = held.length > 1 ? `${held.slice(0, -1).join(", ")} and ${held.at(-1)}` : held[0]
  const label = words ? words[0].toUpperCase() + words.slice(1) : "View only"
  return { canTune, canPause, label }
}

/** Plain words for each contract error a person can run into, keyed by its name. */
const ERROR_COPY: Record<string, string> = {
  Paused: "Trading and new deposits are paused for this pool. Withdrawals stay open.",
  SwapExceedsReserveCap: "That is more than the pool will trade in one go. Try a smaller amount.",
  InsufficientReserves: "The pool does not hold enough to fill this trade.",
  NotEnoughLiquidity: "The pool does not hold enough to fill this trade.",
  SlippageExceeded: "The price moved before the trade landed. Try again.",
  ExpiredDeadline: "The trade took too long to confirm. Try again.",
  ExpiredIntent: "The signed intent expired before it was sent. Sign it again.",
  InsufficientPythFee: "The price update fee was not covered. Try again.",
  StaleOracle: "The price feed is too old for this pool to trade.",
  InvalidOraclePrice: "The price feed returned a price the pool will not use.",
  ZeroAmount: "Enter an amount above zero.",
  ZeroSwapAmount: "Enter an amount above zero.",
  ZeroShares: "That amount is too small to change your position.",
  InsufficientShares: "You do not hold that many shares in this pool.",
  InsufficientBalance: "The wallet does not hold enough of that token.",
  CooldownActive: "The faucet already sent tokens to this wallet recently. Try again later.",
  Unauthorized: "This wallet does not have the role this needs.",
  GammaOutOfBounds: "That lean strength is outside the limits LPs approved.",
  BaseSpreadOutOfBounds: "That spread is outside the limits LPs approved.",
  KappaOutOfBounds: "That volatility charge is outside the limits LPs approved.",
  TargetSkewOutOfBounds: "That target balance is outside the limits LPs approved.",
  MaxShiftExceedsCap: "That distance from the fair price is past the cap LPs approved.",
  SwapFractionExceedsCap: "That trade size limit is past the cap LPs approved.",
  InvalidSignature: "The signature did not come from this pool's curator.",
  InvalidNonce: "That intent was already used. Sign a new one.",
  NotStrictlyDefensive: "The guardian may only tighten the limits, never loosen them.",
  TimelockActive: "Loosening the limits waits a day. Try again after the timelock.",
}

const WALLET_COPY: Array<[RegExp, string]> = [
  [/user (rejected|denied)|rejected the request|denied transaction/i, "You cancelled the request in your wallet."],
  [/insufficient funds/i, "The wallet has no Unichain Sepolia ETH to pay for gas."],
  [/chain mismatch|does not match the target chain|switch chain/i, "The wallet is on another network. Switch to Unichain Sepolia."],
  [/connector not connected|not connected/i, "Connect a wallet first."],
  [/fetch failed|network request failed|failed to fetch|timed? ?out|HTTP request failed/i, "Unichain Sepolia did not answer. Check the connection and try again."],
]

/** OpenZeppelin ERC20 errors the demo tokens raise; they are not in the SkewBook ABI. */
const TOKEN_ERRORS = parseAbi([
  "error ERC20InsufficientAllowance(address spender, uint256 allowance, uint256 needed)",
  "error ERC20InsufficientBalance(address sender, uint256 balance, uint256 needed)",
])

const TOKEN_ERROR_COPY: Record<string, string> = {
  ERC20InsufficientAllowance: "Approve the token first. The pool is not allowed to move it yet.",
  ERC20InsufficientBalance: "The wallet does not hold enough of that token.",
}

function decodeTokenError(raw: string): string | null {
  if (!/^0x[0-9a-fA-F]{8,}$/.test(raw)) return null
  try {
    return decodeErrorResult({ abi: TOKEN_ERRORS, data: raw as Hex }).errorName
  } catch {
    return null
  }
}

export interface PlainError {
  /** One sentence a person can act on. */
  message: string
  /** The decoded contract error or wallet message, for anyone who wants it. */
  detail: string
}

/** A failed call as one plain sentence plus the decoded error behind it. */
export function plainChainError(err: unknown): PlainError {
  const { errorName, detail } = decodeSkewBookError(err)
  const name = errorName.replace(/\(.*$/, "")
  const known = ERROR_COPY[name]
  if (known) return { message: known, detail }
  const tokenError = decodeTokenError(detail)
  if (tokenError) return { message: TOKEN_ERROR_COPY[tokenError], detail: `${tokenError}()` }
  for (const [pattern, message] of WALLET_COPY) {
    if (pattern.test(detail)) return { message, detail: firstLine(detail) }
  }
  return { message: "The transaction did not go through.", detail: firstLine(detail) }
}

function firstLine(text: string): string {
  const line = text.split("\n")[0].trim()
  return line.length > 180 ? `${line.slice(0, 177)}…` : line
}
