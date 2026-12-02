/**
 * Plain-language view models for the product UI, derived from the sim engine and the
 * generated replay data. Every number shown by `components/product/*` comes from here.
 */
import { replayDatasets, type ReplayRegimeKey } from "@/generated/backtest"
import type { TierKey } from "@/generated/deployments"
import {
  getSimMetrics,
  previewSimSwap,
  type SimState,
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

/**
 * Moves value between the vault's two tokens at the fair price, keeping its total value
 * constant, so the ETH share lands on `ethSharePct`.
 *
 * The engine's `adjustSimParamsLive` is meant to do this, but its reserve floor
 * (`Math.max(1e15, …)` before scaling to wei) pins the vault at a billion ETH for any
 * realistic size, so the reserves are set here instead. Quotes still come from the engine.
 */
export function setVaultEthShare(
  state: SimState,
  tierKey: TierKey,
  ethSharePct: number
): SimState {
  const tier = state.tiers[tierKey]
  const m = getSimMetrics(tier)
  const share =
    Math.min(MAX_ETH_SHARE_PCT, Math.max(MIN_ETH_SHARE_PCT, ethSharePct)) / 100
  const totalUsd = m.usdcReserveUsd + m.wethReserveEth * m.midUsd
  const eth = (totalUsd * share) / m.midUsd
  const usdc = totalUsd * (1 - share)

  return {
    ...state,
    tiers: {
      ...state.tiers,
      [tierKey]: {
        ...tier,
        reserve0: BigInt(Math.round(usdc * 1e6)),
        reserve1: BigInt(Math.round(eth * 1e6)) * 10n ** 12n,
      },
    },
  }
}

const LEAN_SENTENCE: Record<LeanState, string> = {
  balanced:
    "The vault is balanced, so buyers and sellers of ETH pay the same small spread around the fair price.",
  tooMuchEth:
    "The vault holds too much ETH, so buyers of ETH get a discount and sellers pay more.",
  tooMuchUsdc:
    "The vault holds too much USDC, so sellers of ETH get a better price and buyers pay more.",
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
    sentence: LEAN_SENTENCE[state],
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
