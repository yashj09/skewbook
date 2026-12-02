/**
 * Plain-language view models for the product UI, derived from the sim engine and the
 * generated replay data. Every number shown by `components/product/*` comes from here.
 */
import { replayDatasets, type ReplayRegimeKey } from "@/generated/backtest"
import type { TierKey } from "@/generated/deployments"
import {
  getSimMetrics,
  previewSimSwap,
  type SimTierState,
} from "@/lib/sim-engine"

export const TIER_ORDER: readonly TierKey[] = ["safe", "balanced", "aggressive"]

export const TIER_COPY: Record<TierKey, { name: string; meaning: string }> = {
  safe: {
    name: "Safe",
    meaning: "Leans the price gently and charges the widest spread. Trades least.",
  },
  balanced: {
    name: "Balanced",
    meaning: "The default. Leans the price in step with how lopsided the vault is.",
  },
  aggressive: {
    name: "Aggressive",
    meaning: "Leans the price hard and charges the tightest spread. Trades most.",
  },
}

export type SwapSide = "sellEth" | "buyEth"

/** A vault counts as balanced while neither token is more than 51% of its value. */
const BALANCED_BAND_BPS = 200

export type LeanState = "balanced" | "tooMuchEth" | "tooMuchUsdc"

export interface LeanView {
  fairUsd: number
  /** Price a trader pays to buy a small amount of ETH from the pool. */
  buyUsd: number
  /** Price a trader receives for selling a small amount of ETH to the pool. */
  sellUsd: number
  /** Signed distance of each quote from the fair price, in hundredths of a percent. */
  buyOffsetBps: number
  sellOffsetBps: number
  /** Spread the pool charges each side when the vault is balanced. */
  restingSpreadBps: number
  ethSharePct: number
  usdcSharePct: number
  ethAmount: number
  usdcAmount: number
  state: LeanState
  sentence: string
}

export function ethShareFromSkewBps(ethSkewBps: number): number {
  return (10_000 + ethSkewBps) / 200
}

export const MIN_ETH_SHARE_PCT = 10
export const MAX_ETH_SHARE_PCT = 90

/** Inverse of `ethShareFromSkewBps`, clamped to what the balance control offers. */
export function skewBpsFromEthShare(ethSharePct: number): number {
  const share = Math.min(MAX_ETH_SHARE_PCT, Math.max(MIN_ETH_SHARE_PCT, ethSharePct))
  return Math.round((share / 50 - 1) * 10_000)
}

/** How a quote compares with the fair price, in words: "0.04% above fair". */
export function describeVsFair(offsetBps: number): string {
  if (offsetBps === 0) return "at the fair price"
  return `${formatPct(Math.abs(offsetBps) / 100)} ${offsetBps > 0 ? "above" : "below"} fair`
}

/**
 * One sentence about the lean, built from the actual quotes so it never promises more than
 * the numbers show. "Cheaper" and "dearer" compare each quote with where it sits when the
 * vault is balanced; the distance from the fair price is always stated.
 */
function leanSentence(
  state: LeanState,
  buyOffsetBps: number,
  sellOffsetBps: number
): string {
  const buy = describeVsFair(buyOffsetBps)
  const sell = describeVsFair(sellOffsetBps)
  switch (state) {
    case "balanced":
      return `The vault is balanced, so you buy ETH ${buy} and sell it ${sell}. Both sides pay the same small spread.`
    case "tooMuchEth":
      return `The vault holds too much ETH, so it sells ETH cheaper than usual (${buy}) and pays less than usual when you sell it ETH (${sell}).`
    case "tooMuchUsdc":
      return `The vault holds too much USDC, so it pays more than usual when you sell it ETH (${sell}) and charges more than usual when you buy ETH (${buy}).`
  }
}

export function buildLeanView(tier: SimTierState): LeanView {
  const m = getSimMetrics(tier)
  // reservationShiftBps is positive when the vault holds excess ETH: both quotes move down.
  const buyOffsetBps = m.halfSpreadBps - m.reservationShiftBps
  const sellOffsetBps = -(m.halfSpreadBps + m.reservationShiftBps)
  const state: LeanState =
    Math.abs(m.ethSkewBps) < BALANCED_BAND_BPS
      ? "balanced"
      : m.ethSkewBps > 0
        ? "tooMuchEth"
        : "tooMuchUsdc"
  const ethSharePct = ethShareFromSkewBps(m.ethSkewBps)

  return {
    fairUsd: m.midUsd,
    buyUsd: m.midUsd * (1 + buyOffsetBps / 10_000),
    sellUsd: m.midUsd * (1 + sellOffsetBps / 10_000),
    buyOffsetBps,
    sellOffsetBps,
    restingSpreadBps: m.halfSpreadBps,
    ethSharePct,
    usdcSharePct: 100 - ethSharePct,
    ethAmount: m.wethReserveEth,
    usdcAmount: m.usdcReserveUsd,
    state,
    sentence: leanSentence(state, buyOffsetBps, sellOffsetBps),
  }
}

/** Fee of the reference "normal pool": a 0.05% pool trading at the fair price. */
export const NORMAL_POOL_FEE = 0.0005

export type SwapQuoteView =
  | { ok: false; message: string }
  | {
      ok: true
      payAmount: number
      receiveAmount: number
      /** Positive when SkewBook pays out more than the normal pool, in dollars. */
      vsNormalPoolUsd: number
      pricePerEthUsd: number
      /** Signed: positive means the trader does better than the fair price. */
      vsFairPct: number
      ethShareBeforePct: number
      ethShareAfterPct: number
    }

const SWAP_ERROR_COPY: Record<string, string> = {
  "Enter a positive amount": "Enter an amount above zero.",
  "Paused()": "Trading is paused for this pool. Withdrawals stay open.",
  SwapExceedsReserveCap:
    "That is more than the pool will trade in one go. Try a smaller amount.",
  InsufficientReserves: "The vault does not hold enough to fill this trade.",
  "Insufficient mWETH balance in simulator wallet":
    "The demo wallet does not hold that much ETH.",
  "Insufficient mUSDC balance in simulator wallet":
    "The demo wallet does not hold that much USDC.",
}

export function plainSwapError(raw: string): string {
  return SWAP_ERROR_COPY[raw] ?? "This trade cannot be quoted right now."
}

const LIQUIDITY_ERROR_COPY: Record<string, string> = {
  "Paused()": "This pool is paused. New deposits wait; withdrawals stay open.",
  "ZeroAmount()": "Enter an amount above zero.",
  "ZeroShares()": "That amount is too small to deposit.",
  "Insufficient simulator wallet balances":
    "The demo wallet does not hold enough ETH and USDC for that deposit.",
  "InsufficientShares()": "There is nothing left to withdraw from this pool.",
}

export function plainLiquidityError(raw: string): string {
  return LIQUIDITY_ERROR_COPY[raw] ?? "This could not be completed right now."
}

export function buildSwapQuote(
  tier: SimTierState,
  side: SwapSide,
  amount: number
): SwapQuoteView {
  const preview = previewSimSwap(tier, side, amount)
  if (!preview.ok) return { ok: false, message: plainSwapError(preview.error) }

  const fairUsd = getSimMetrics(tier).midUsd
  const { amountInHuman: pay, amountOutHuman: receive } = preview
  const pricePerEthUsd = side === "sellEth" ? receive / pay : pay / receive
  const normalReceive =
    side === "sellEth"
      ? pay * fairUsd * (1 - NORMAL_POOL_FEE)
      : (pay / fairUsd) * (1 - NORMAL_POOL_FEE)
  const vsNormal = receive - normalReceive
  const vsFair =
    side === "sellEth" ? pricePerEthUsd / fairUsd - 1 : 1 - pricePerEthUsd / fairUsd

  return {
    ok: true,
    payAmount: pay,
    receiveAmount: receive,
    vsNormalPoolUsd: side === "sellEth" ? vsNormal : vsNormal * fairUsd,
    pricePerEthUsd,
    vsFairPct: vsFair * 100,
    ethShareBeforePct: ethShareFromSkewBps(preview.ethSkewBefore),
    ethShareAfterPct: ethShareFromSkewBps(preview.ethSkewAfter),
  }
}

/** What the person holds in one pool: their share of it and what that share is worth. */
export interface PositionView {
  hasPosition: boolean
  sharePct: number
  valueUsd: number
  eth: number
  usdc: number
}

export function buildPosition(tier: SimTierState): PositionView {
  const m = getSimMetrics(tier)
  const fraction =
    tier.totalSupply > 0n ? Number(tier.userShares) / Number(tier.totalSupply) : 0
  const eth = m.wethReserveEth * fraction
  const usdc = m.usdcReserveUsd * fraction
  return {
    hasPosition: tier.userShares > 0n,
    sharePct: fraction * 100,
    valueUsd: usdc + eth * m.midUsd,
    eth,
    usdc,
  }
}

export type DepositQuoteView =
  | { ok: false; message: string }
  | { ok: true; ethAmount: number; usdcAmount: number }

/** A deposit is proportional: the USDC to add follows from the ETH typed, at the pool's current ratio. */
export function buildDepositQuote(tier: SimTierState, ethAmount: number): DepositQuoteView {
  const wantWeth = BigInt(Math.round(ethAmount * 1e6)) * 10n ** 12n
  if (!(ethAmount > 0) || wantWeth <= 0n || tier.reserve1 <= 0n) {
    return { ok: false, message: "Enter an amount above zero." }
  }
  const wantUsdc = (wantWeth * tier.reserve0) / tier.reserve1 + 1n
  return { ok: true, ethAmount, usdcAmount: Number(wantUsdc) / 1e6 }
}

export interface WithdrawQuoteView {
  eth: number
  usdc: number
  valueUsd: number
}

/** What withdrawing `fractionPct` of the person's shares would hand back at the pool's current prices. */
export function buildWithdrawQuote(tier: SimTierState, fractionPct: number): WithdrawQuoteView {
  const shares = (tier.userShares * BigInt(Math.round(fractionPct))) / 100n
  const out0 = tier.totalSupply > 0n ? (shares * tier.reserve0) / tier.totalSupply : 0n
  const out1 = tier.totalSupply > 0n ? (shares * tier.reserve1) / tier.totalSupply : 0n
  const eth = Number(out1) / 1e18
  const usdc = Number(out0) / 1e6
  return { eth, usdc, valueUsd: usdc + eth * getSimMetrics(tier).midUsd }
}

export const WEEK_COPY: Record<ReplayRegimeKey, { label: string; short: string }> = {
  falling: { label: "Nov 10–17, sell-off", short: "Sell-off week" },
  rising: { label: "Nov 21–28, rally", short: "Rally week" },
}

const PASSIVE_KEYS = ["passive_wide", "passive_moderate", "passive_narrow"] as const

const PASSIVE_COPY: Record<(typeof PASSIVE_KEYS)[number], string> = {
  passive_wide: "a wide range that is never rebalanced",
  passive_moderate: "a ±5% range re-centred daily",
  passive_narrow: "a ±1% range re-centred on every exit",
}

export interface ProofPoint {
  day: string
  /** Dollars ahead of (positive) or behind (negative) simply holding, on $1,000. */
  skewbook: number
  widePassive: number
}

export interface ProofWeek {
  regime: ReplayRegimeKey
  capitalUsd: number
  swapsReplayed: number
  ethMovePct: number
  points: ProofPoint[]
  skewbookEndUsd: number
  holdEndUsd: number
  skewbookVsHoldUsd: number
  bestPassive: { description: string; endUsd: number; isWide: boolean }
  skewbookVsBestPassiveUsd: number
  widePassiveVsHoldUsd: number
  skewbookRebalances: number
  /** The most manual re-centres any passive position needed that week. */
  passiveMaxRebalances: number
  skewbookTrades: number
  skewbookFeesUsd: number
}

export function buildProofWeek(regime: ReplayRegimeKey, tierKey: TierKey): ProofWeek {
  const ds = replayDatasets[regime]
  const key = `skewbook_${tierKey}` as const
  const sb = ds.summary[key]
  const sbEpochs = ds.strategies[key]
  const wideEpochs = ds.strategies.passive_wide

  const points: ProofPoint[] = [
    { day: "Start", skewbook: 0, widePassive: 0 },
    ...sbEpochs.map((e, i) => ({
      day: `Day ${e.epoch + 1}`,
      skewbook: (Number(e.nav) - Number(e.hodlValue)) / 1e6,
      widePassive: (Number(wideEpochs[i].nav) - Number(wideEpochs[i].hodlValue)) / 1e6,
    })),
  ]

  const open = Number(sbEpochs[0].openPrice)
  const close = Number(sbEpochs[sbEpochs.length - 1].closePrice)
  const skewbookEndUsd = Number(sb.finalNavUsdc)
  const holdEndUsd = Number(sb.finalHodlUsdc)

  const bestKey = PASSIVE_KEYS.reduce((best, k) =>
    Number(ds.summary[k].finalNavUsdc) > Number(ds.summary[best].finalNavUsdc) ? k : best
  )
  const bestEndUsd = Number(ds.summary[bestKey].finalNavUsdc)

  return {
    regime,
    capitalUsd: ds.dataset.capitalUsdc,
    swapsReplayed: ds.dataset.rows,
    ethMovePct: (close / open - 1) * 100,
    points,
    skewbookEndUsd,
    holdEndUsd,
    skewbookVsHoldUsd: skewbookEndUsd - holdEndUsd,
    bestPassive: {
      description: PASSIVE_COPY[bestKey],
      endUsd: bestEndUsd,
      isWide: bestKey === "passive_wide",
    },
    skewbookVsBestPassiveUsd: skewbookEndUsd - bestEndUsd,
    widePassiveVsHoldUsd: Number(ds.summary.passive_wide.finalNavUsdc) - holdEndUsd,
    skewbookRebalances: sb.totalRecentres,
    passiveMaxRebalances: Math.max(...PASSIVE_KEYS.map((k) => ds.summary[k].totalRecentres)),
    skewbookTrades: sb.totalSwaps,
    skewbookFeesUsd: Number(sb.totalFeesUsdc),
  }
}

/** How one pool did against simply holding, over each replayed week, on $1,000. */
export interface TierReplay {
  selloffVsHoldUsd: number
  rallyVsHoldUsd: number
  manualRebalances: number
}

export function buildTierReplay(tierKey: TierKey): TierReplay {
  const selloff = buildProofWeek("falling", tierKey)
  const rally = buildProofWeek("rising", tierKey)
  return {
    selloffVsHoldUsd: selloff.skewbookVsHoldUsd,
    rallyVsHoldUsd: rally.skewbookVsHoldUsd,
    manualRebalances: selloff.skewbookRebalances + rally.skewbookRebalances,
  }
}

/** The facts behind the one honest sentence under the pool picker, taken from every pool and both weeks. */
export interface ReplayNote {
  /** True when holding both tokens beat every pool in both weeks. */
  holdingBeatEveryPool: boolean
  /** Largest shortfall against holding across all pools and weeks (zero if none fell behind). */
  largestShortfallUsd: number
  widePassiveSelloffVsHoldUsd: number
  widePassiveRallyVsHoldUsd: number
  /** True when the wide passive position beat every pool in the rally week. */
  widePassiveBeatEveryPoolInRally: boolean
}

export function buildReplayNote(): ReplayNote {
  const replays = TIER_ORDER.map(buildTierReplay)
  const vsHold = replays.flatMap((r) => [r.selloffVsHoldUsd, r.rallyVsHoldUsd])
  const selloff = buildProofWeek("falling", "balanced")
  const rally = TIER_ORDER.map((key) => buildProofWeek("rising", key))
  return {
    holdingBeatEveryPool: vsHold.every((v) => v < 0),
    largestShortfallUsd: Math.max(0, ...vsHold.map((v) => -v)),
    widePassiveSelloffVsHoldUsd: selloff.widePassiveVsHoldUsd,
    widePassiveRallyVsHoldUsd: rally[0].widePassiveVsHoldUsd,
    widePassiveBeatEveryPoolInRally: rally.every(
      (w) => w.bestPassive.isWide && w.skewbookVsBestPassiveUsd < 0
    ),
  }
}

/** Why a swap got the price it did, in words, from how it moves the vault's balance. */
export function explainSwapPrice(quote: Extract<SwapQuoteView, { ok: true }>): string {
  const before = quote.ethShareBeforePct
  const after = quote.ethShareAfterPct
  const towardBalance = Math.abs(after - 50) < Math.abs(before - 50)
  const move = `${before.toFixed(1)}% to ${after.toFixed(1)}% ETH`
  return towardBalance
    ? `This trade moves the vault toward balance (${move}), so the pool pays a better price than a normal pool.`
    : `This trade pushes the vault further from balance (${move}), so the pool charges more than a normal pool.`
}

export function formatUsd(value: number, digits = 2): string {
  return value.toLocaleString("en-US", {
    style: "currency",
    currency: "USD",
    minimumFractionDigits: digits,
    maximumFractionDigits: digits,
  })
}

/** Dollar difference with an explicit sign, using a real minus sign. */
export function formatSignedUsd(value: number, digits = 2): string {
  const abs = formatUsd(Math.abs(value), digits)
  if (Math.abs(value) < 0.5 / 10 ** digits) return abs
  return value > 0 ? `+${abs}` : `−${abs}`
}

export function formatPct(value: number, digits = 2): string {
  return `${Math.abs(value).toFixed(digits)}%`
}
