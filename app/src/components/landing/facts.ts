/**
 * Everything the three landing pages state as fact, derived in one place from the
 * generated replay data, the generated deployment and the pricing engine. The pages
 * choose how to show these; none of them types a number of its own.
 */
import { replayDatasets, type ReplayRegimeKey } from "@/generated/backtest"
import { unichainSepoliaDeployment, type TierKey } from "@/generated/deployments"
import {
  TIER_COPY,
  TIER_ORDER,
  buildLeanView,
  buildProofWeek,
  buildSwapQuote,
  formatPct,
  formatUsd,
  skewBpsFromEthShare,
  type LeanView,
} from "@/lib/product-view"
import { adjustSimParamsLive, createInitialSimState } from "@/lib/sim-engine"

export const UNISCAN_BASE = "https://sepolia.uniscan.xyz"

export function uniscanAddress(address: string): string {
  return `${UNISCAN_BASE}/address/${address}`
}

/** `0xe1673D…2Ac8`: enough to recognise, with the full address one click away. */
export function shortAddress(address: string): string {
  return `${address.slice(0, 8)}…${address.slice(-6)}`
}

/** The vault the "how it works" figures use: 70% ETH, so it holds too much ETH. */
const STORY_ETH_SHARE_PCT = 70
const STORY_TRADE_USDC = 2000

export interface HowItWorksFigures {
  vault: LeanView
  trade: {
    payUsd: number
    receiveEth: number
    /** Dollars more than a normal pool would have paid out for the same trade. */
    beatsNormalPoolUsd: number
    shareBeforePct: number
    shareAfterPct: number
  }
}

/** Three connected states of one demo pool: the vault tilts, the quotes lean, a trade rebalances it. */
export function buildHowItWorks(): HowItWorksFigures {
  const sim = adjustSimParamsLive(createInitialSimState(2000), "balanced", {
    targetSkewEthRatioBps: skewBpsFromEthShare(STORY_ETH_SHARE_PCT),
  })
  const tier = sim.tiers.balanced
  const quote = buildSwapQuote(tier, "buyEth", STORY_TRADE_USDC)
  if (!quote.ok) throw new Error(`How-it-works trade could not be quoted: ${quote.message}`)
  return {
    vault: buildLeanView(tier),
    trade: {
      payUsd: quote.payAmount,
      receiveEth: quote.receiveAmount,
      beatsNormalPoolUsd: quote.vsNormalPoolUsd,
      shareBeforePct: quote.ethShareBeforePct,
      shareAfterPct: quote.ethShareAfterPct,
    },
  }
}

/** One short caption per step, the same on every landing page. */
export const HOW_LINES = {
  tilts: "A sell-off leaves too much ETH.",
  leans: "ETH is cheap to buy, poor to sell.",
  returns: "That price makes trading worthwhile.",
} as const

export interface WeekFacts {
  key: ReplayRegimeKey
  label: string
  ethMovePct: number
  swaps: number
  /** Dollars against simply holding, per $1,000, for each SkewBook pool. */
  poolVsHoldUsd: Record<TierKey, number>
  widePassiveVsHoldUsd: number
  widePassiveBeatEveryPool: boolean
}

export interface ProofFacts {
  swapsReplayed: number
  capitalUsd: number
  weeks: WeekFacts[]
  /** True when simply holding beat every pool in both weeks. */
  holdingBeatEveryPool: boolean
  worstShortfallUsd: number
  skewbookRebalancesMax: number
  /** Manual re-centres of the two passive positions that re-centre, over both weeks. */
  passiveRebalances: { min: number; max: number }
}

const WEEK_LABEL: Record<ReplayRegimeKey, string> = {
  falling: "the sell-off week",
  rising: "the rally week",
}

export function buildProofFacts(): ProofFacts {
  const weeks: WeekFacts[] = (["falling", "rising"] as const).map((key) => {
    const perTier = TIER_ORDER.map((tier) => buildProofWeek(key, tier))
    const poolVsHoldUsd = Object.fromEntries(
      TIER_ORDER.map((tier, i) => [tier, perTier[i].skewbookVsHoldUsd])
    ) as Record<TierKey, number>
    return {
      key,
      label: WEEK_LABEL[key],
      ethMovePct: perTier[0].ethMovePct,
      swaps: perTier[0].swapsReplayed,
      poolVsHoldUsd,
      widePassiveVsHoldUsd: perTier[0].widePassiveVsHoldUsd,
      widePassiveBeatEveryPool: perTier.every(
        (w) => w.bestPassive.isWide && w.skewbookVsBestPassiveUsd < 0
      ),
    }
  })

  const allVsHold = weeks.flatMap((w) => Object.values(w.poolVsHoldUsd))
  const rebalancing = (["falling", "rising"] as const).flatMap((key) => {
    const summary = replayDatasets[key].summary
    return [summary.passive_moderate.totalRecentres, summary.passive_narrow.totalRecentres]
  })
  const skewbookRebalances = (["falling", "rising"] as const).flatMap((key) =>
    TIER_ORDER.map((tier) => replayDatasets[key].summary[`skewbook_${tier}`].totalRecentres)
  )

  return {
    swapsReplayed: weeks.reduce((sum, w) => sum + w.swaps, 0),
    capitalUsd: replayDatasets.falling.dataset.capitalUsdc,
    weeks,
    holdingBeatEveryPool: allVsHold.every((v) => v < 0),
    worstShortfallUsd: Math.max(0, ...allVsHold.map((v) => -v)),
    skewbookRebalancesMax: Math.max(...skewbookRebalances),
    passiveRebalances: { min: Math.min(...rebalancing), max: Math.max(...rebalancing) },
  }
}

export interface ProofLine {
  /** The figure, set large. */
  figure: string
  /** What it measures, in a plain sentence. */
  sentence: string
}

/** The three honest headline numbers of the replay, in plain sentences. */
export function buildProofLines(facts: ProofFacts): ProofLine[] {
  const rally = facts.weeks.find((w) => w.key === "rising")
  const lines: ProofLine[] = []

  lines.push({
    figure: formatUsd(facts.worstShortfallUsd),
    sentence: facts.holdingBeatEveryPool
      ? `The most any pool trailed holding both tokens, in either week, per ${formatUsd(facts.capitalUsd, 0)}.`
      : `The most any pool trailed holding both tokens, per ${formatUsd(facts.capitalUsd, 0)}.`,
  })

  lines.push({
    figure:
      facts.skewbookRebalancesMax === 0
        ? "0"
        : `Up to ${facts.skewbookRebalancesMax}`,
    sentence: `Manual rebalances. Passive positions needed ${facts.passiveRebalances.min} to ${facts.passiveRebalances.max}.`,
  })

  if (rally?.widePassiveBeatEveryPool) {
    lines.push({
      figure: formatUsd(rally.widePassiveVsHoldUsd),
      sentence: `A wide passive position ended ahead of holding and beat all three pools in ${rally.label}.`,
    })
  }
  return lines
}

export interface LimitRow {
  label: string
  range: string
}

/** The mandate the pools run under, read from the engine's copy of the deployed mandate. */
export function buildLimits(): LimitRow[] {
  const m = createInitialSimState(2000).tiers.balanced.mandate
  const gamma = (bps: number) => (bps / 10_000).toFixed(2)
  const pct = (bps: number) => formatPct(bps / 100, 2)
  return [
    {
      label: "How hard the price may lean",
      range: `${gamma(m.gammaMinBps)} to ${gamma(m.gammaMaxBps)}`,
    },
    {
      label: "Resting spread on each side",
      range: `${pct(m.baseSpreadMinBps)} to ${pct(m.baseSpreadMaxBps)}`,
    },
    {
      label: "Furthest the price may move from fair",
      range: `up to ${pct(m.maxShiftCapBps)}`,
    },
    {
      label: "Most of the vault one trade may take",
      range: `up to ${formatPct(m.maxSwapFractionCapBps / 100, 0)}`,
    },
    {
      label: "Oldest price feed the pool will trust",
      range: `${m.oracleMaxAge} seconds`,
    },
  ]
}

export interface SafetyFact {
  title: string
  body: string
  /** The title and body as one short sentence, for pages that show a single line. */
  line: string
}

/** Four guarantees, each checked against `src/SkewBook.sol`. */
export function buildSafetyFacts(): SafetyFact[] {
  return [
    {
      title: "Curators stay inside written limits",
      body: "Every curator change is checked against the mandate.",
      line: "Curators can only tune inside written limits",
    },
    {
      title: "The guardian can only make it safer",
      body: "It can pause or tighten, never loosen.",
      line: "The guardian can pause or tighten, never loosen",
    },
    {
      title: "Withdrawals are always open",
      body: "A pause or a stale price cannot block your exit.",
      line: "A pause or a stale price never blocks a withdrawal",
    },
    {
      title: "Loosening the limits takes a day",
      body: "Tightening is instant. Loosening waits a day.",
      line: "Tightening is instant, loosening waits a day",
    },
  ]
}

/** What the testnet deployment does not demonstrate, stated plainly beside the guarantees. */
export const SAFETY_FOOTNOTE =
  "Enforced in src/SkewBook.sol. On testnet one deployer holds every role."

export interface ContractRow {
  name: string
  role: string
  address: string
  href: string
}

/** The deployed Unichain Sepolia contracts, three pools first. */
export function buildContracts(): { chainId: number; pools: ContractRow[]; others: ContractRow[] } {
  const d = unichainSepoliaDeployment
  const row = (name: string, role: string, address: string): ContractRow => ({
    name,
    role,
    address,
    href: uniscanAddress(address),
  })
  return {
    chainId: d.chainId,
    pools: d.tiers.map((tier) =>
      row(
        `${TIER_COPY[tier.key].name} pool`,
        `Pool hook, ${tier.label.replace(/^SkewBook \w+ /, "")}`,
        tier.hook
      )
    ),
    others: [
      row("Factory", "Deploys the pools", d.factory),
      row("Router", "Swaps through a pool", d.router),
      row("Faucet", "Hands out demo tokens", d.faucet),
      row("Demo WETH", "Test token", d.demoWeth),
      row("Demo USDC", "Test token", d.demoUsdc),
      row("Uniswap v4 PoolManager", "Uniswap's contract, not ours", d.poolManager),
    ],
  }
}

export const SWAPS_FORMAT = (n: number) => n.toLocaleString("en-US")
