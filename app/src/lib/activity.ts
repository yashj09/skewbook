/**
 * The Activity table: Demo executions or the on-chain tape, as rows in plain words.
 * Ported from the old desk's LiveSkewTape, which showed the engine's own summaries.
 */
import type { TierKey } from "@/generated/deployments"
import { txUrl } from "@/lib/chain"
import { TIER_COPY, formatPct, formatUsd } from "@/lib/product-view"
import type { SimTapeItem } from "@/lib/sim-engine"
import type { OnChainTapeItem } from "@/lib/skewbook-chain"

export type ActivityKind = "Trade" | "Deposit" | "Withdrawal" | "Tune" | "Safety" | "Market"

export interface ActivityRow {
  id: string
  kind: ActivityKind
  tierKey: TierKey
  pool: string
  summary: string
  block: number
  /** Uniscan link for on-chain events; Demo events have none. */
  href: string | null
}

const num = (s: string) => Number(s.replace(/[$,]/g, ""))
const eth = (s: string) => `${num(s).toFixed(3)} ETH`
const usd = (s: string) => `${formatUsd(num(s))} USDC`

/** "+12 bps" of effective spread, as how the trader's price compared with fair. */
function spreadWords(bps: number): string {
  if (bps === 0) return "at the fair price"
  return bps > 0
    ? `paying ${formatPct(bps / 100)} over the fair price`
    : `${formatPct(-bps / 100)} better than the fair price`
}

const PATTERNS: Array<[RegExp, ActivityKind, (m: RegExpMatchArray) => string]> = [
  [
    /^(Sold|Bought|Sell|Buy) ([\d.]+) mWETH <-> ([\d.,]+) mUSDC \(([+-]?\d+) bps\)/,
    "Trade",
    (m) =>
      `${m[1].startsWith("S") ? "Sold" : "Bought"} ${eth(m[2])} for ${usd(m[3])}, ${spreadWords(Number(m[4]))}`,
  ],
  [
    /^Flash vol shock \(-([\d.]+)% move\) -> sigma widened to (\d+) bps/,
    "Market",
    (m) => `ETH fell ${m[1]}% in one step; measured volatility rose to ${formatPct(Number(m[2]) / 100)}`,
  ],
  [
    /^(EIP-712 Intent|Signed Intent|Curator) tuned (?:γ|gamma)=([\d.]+), (?:spread|base)=(\d+) bps(?:, maxShift=(\d+) bps)?/,
    "Tune",
    (m) =>
      `${m[1] === "Curator" ? "Curator" : "Signed intent"} set the lean to ${m[2]} and the spread to ${formatPct(Number(m[3]) / 100)}${m[4] ? `, at most ${formatPct(Number(m[4]) / 100)} from fair` : ""}`,
  ],
  [
    /^(?:Proportional deposit:|LP Deposit|Seeded) ([\d.,]+) mWETH \+ \$?([\d.,]+) mUSDC/,
    "Deposit",
    (m) => `Added ${eth(m[1])} and ${usd(m[2])}`,
  ],
  [
    /^Ungated exit \((\d+)%\)( while PAUSED)?: \+([\d.,]+) mWETH \+ \$([\d.,]+)/,
    "Withdrawal",
    (m) => `Took out ${m[1]}%: ${eth(m[3])} and ${usd(m[4])}${m[2] ? ", while the pool was paused" : ""}`,
  ],
  [
    /^LP Exit ([\d.,]+) mWETH \+ ([\d.,]+) mUSDC/,
    "Withdrawal",
    (m) => `Took out ${eth(m[1])} and ${usd(m[2])}`,
  ],
  [/^Guardian called pause\(true\)/, "Safety", () => "Guardian paused trading. Withdrawals stay open"],
  [/^Admin unpaused pool/, "Safety", () => "Trading resumed"],
  [
    /^Pyth aged past/,
    "Safety",
    () => "The price feed went stale; the pool fell back to its own price record",
  ],
  [/^Pyth feed restored/, "Safety", () => "The price feed is fresh again"],
]

const KIND_BY_TAPE: Record<SimTapeItem["kind"], ActivityKind> = {
  Swap: "Trade",
  Deposit: "Deposit",
  Withdraw: "Withdrawal",
  Tune: "Tune",
  Guardrail: "Safety",
}

/** One tape entry in plain words, whichever engine or contract event wrote it. */
export function describeTapeItem(item: { kind: SimTapeItem["kind"]; summary: string }): {
  kind: ActivityKind
  summary: string
} {
  for (const [pattern, kind, words] of PATTERNS) {
    const match = item.summary.match(pattern)
    if (match) return { kind, summary: words(match) }
  }
  return {
    kind: KIND_BY_TAPE[item.kind],
    summary: item.summary.replace(/mWETH/g, "ETH").replace(/mUSDC/g, "USDC"),
  }
}

export function buildActivityRows(
  source: { mode: "demo"; tape: SimTapeItem[] } | { mode: "testnet"; tape: OnChainTapeItem[] }
): ActivityRow[] {
  if (source.mode === "demo") {
    return source.tape.map((item) => ({
      id: item.id,
      ...describeTapeItem(item),
      tierKey: item.tierKey,
      pool: TIER_COPY[item.tierKey].name,
      block: item.flashblock,
      href: null,
    }))
  }
  return source.tape.map((item) => ({
    id: item.id,
    ...describeTapeItem(item),
    tierKey: item.tierKey,
    pool: TIER_COPY[item.tierKey].name,
    block: Number(item.blockNumber),
    href: txUrl(item.txHash),
  }))
}
