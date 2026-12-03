/**
 * Everything the landing page and the product state as fact, derived in one place from the
 * generated replay data and the generated deployment. The pages choose how to show these;
 * none of them types a number of its own.
 */
import { replayDatasets, type ReplayRegimeKey } from "@/generated/backtest"
import { unichainSepoliaDeployment, type TierKey } from "@/generated/deployments"
import { addressUrl } from "@/lib/chain"
import { TIER_COPY, TIER_ORDER, buildProofWeek } from "@/lib/product-view"

/** `0xe1673D…2Ac8`: enough to recognise, with the full address one click away. */
export function shortAddress(address: string): string {
  return `${address.slice(0, 8)}…${address.slice(-6)}`
}

/** One short caption per step of the mechanism. */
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
  const rebalancing = (["passive_moderate", "passive_narrow"] as const).map((key) =>
    (["falling", "rising"] as const).reduce(
      (sum, week) => sum + replayDatasets[week].summary[key].totalRecentres,
      0
    )
  )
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
    href: addressUrl(address),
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
