import Link from "next/link"
import { ChevronDownIcon, ExternalLinkIcon } from "lucide-react"

import "./vantage.css"

import {
  SAFETY_FOOTNOTE,
  SWAPS_FORMAT,
  buildContracts,
  buildProofFacts,
  buildSafetyFacts,
  shortAddress,
  type ContractRow,
} from "@/components/landing/facts"
import { LandingHeader } from "@/components/landing/LandingHeader"
import { Mechanism } from "@/components/landing/vantage/Mechanism"
import { RiseOnView, UsdCount } from "@/components/landing/vantage/motion"
import { PointField } from "@/components/landing/vantage/PointField"
import { ReplayChart } from "@/components/landing/vantage/ReplayChart"
import replayPoints from "@/components/landing/vantage/replay-points.json"
import {
  buildLimitRanges,
  buildMechanismStory,
  buildReplaySeries,
} from "@/components/landing/vantage/story"
import { PriceLean } from "@/components/product/PriceLean"
import { Button } from "@/components/ui/button"
import { Collapsible, CollapsibleContent, CollapsibleTrigger } from "@/components/ui/collapsible"
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table"
import type { TierKey } from "@/generated/deployments"
import {
  TIER_ORDER,
  WEEK_COPY,
  formatPct,
  formatSignedUsd,
  formatUsd,
} from "@/lib/product-view"
import { createInitialSimState } from "@/lib/sim-engine"
import { themePath } from "@/lib/themes"

const THEME = "vantage" as const

function Actions() {
  return (
    <div className="vl-actions">
      <Button asChild size="lg">
        <Link href={themePath(THEME, "trade")}>Open the app</Link>
      </Button>
      <Button asChild size="lg" variant="outline">
        <Link href={themePath(THEME, "earn")}>Earn as an LP</Link>
      </Button>
    </div>
  )
}

function Disclosure({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <Collapsible className="vl-disclosure">
      <CollapsibleTrigger asChild>
        <Button variant="ghost" size="sm">
          {label}
          <ChevronDownIcon data-icon="inline-end" />
        </Button>
      </CollapsibleTrigger>
      <CollapsibleContent className="vl-disclosure__body">{children}</CollapsibleContent>
    </Collapsible>
  )
}

function Hero() {
  const facts = buildProofFacts()
  return (
    <section aria-labelledby="vl-hero-title" className="vl-hero">
      <div className="vl-container">
        <div className="vl-hero__grid">
          <div className="vl-hero__copy">
            <h1 id="vl-hero-title">A Uniswap v4 pool that rebalances itself</h1>
            <p className="vl-hero__lede">
              Its price leans away from whichever token the vault holds too much of, so traders
              rebalance it and nobody re-centres liquidity by hand.
            </p>
            <Actions />
          </div>
          <PriceLean className="vl-hero__lean" />
        </div>
        <PointField
          className="vl-field"
          weeks={facts.weeks.map((week) => ({
            label: WEEK_COPY[week.key].label,
            detail: `ETH ${week.ethMovePct < 0 ? "−" : "+"}${formatPct(week.ethMovePct, 1)}`,
          }))}
          total={`Every ${replayPoints.stride}th of ${SWAPS_FORMAT(facts.swapsReplayed)} real Unichain swaps`}
        />
      </div>
    </section>
  )
}

function How() {
  return (
    <section aria-labelledby="vl-how-title" className="vl-band">
      <div className="vl-container" data-rise>
        <Mechanism story={buildMechanismStory()} titleId="vl-how-title" />
      </div>
    </section>
  )
}

function Proof() {
  const facts = buildProofFacts()
  const rally = facts.weeks.find((w) => w.key === "rising")
  const signed = (value: number) => (
    <span className={value < 0 ? "vl-below" : undefined}>{formatSignedUsd(value)}</span>
  )
  return (
    <section aria-labelledby="vl-proof-title" className="vl-band vl-band--2">
      <div className="vl-container">
        <div className="vl-proof__head" data-rise>
          <div className="vl-proof__title">
            <h2 id="vl-proof-title">Two real weeks, replayed</h2>
          </div>
          <dl className="vl-proof__figs">
            <div>
              <dt>
                Most any pool trailed holding, per {formatUsd(facts.capitalUsd, 0)}, either week
              </dt>
              <dd className="vl-fig num">
                <UsdCount value={facts.worstShortfallUsd} />
              </dd>
            </div>
            <div>
              <dt>
                Manual rebalances. Passive needed {facts.passiveRebalances.min} to{" "}
                {facts.passiveRebalances.max}
              </dt>
              <dd className="vl-fig num">{facts.skewbookRebalancesMax}</dd>
            </div>
          </dl>
        </div>
        <div className="vl-rise-2" data-rise>
          <ReplayChart series={buildReplaySeries()} />
          <div className="vl-proof__foot">
            {rally?.widePassiveBeatEveryPool && (
              <p>
                In the rally week a wide passive position, never rebalanced, ended{" "}
                {formatSignedUsd(rally.widePassiveVsHoldUsd)} and beat all three pools.
              </p>
            )}
            <Disclosure label="Every pool, both weeks">
              <div className="vl-table">
                <Table>
                  <TableHeader>
                    <TableRow>
                      <TableHead>Week</TableHead>
                      <TableHead className="r">ETH moved</TableHead>
                      <TableHead className="r">Swaps</TableHead>
                      <TableHead className="r">Safe</TableHead>
                      <TableHead className="r">Balanced</TableHead>
                      <TableHead className="r">Aggressive</TableHead>
                      <TableHead className="r">Wide passive</TableHead>
                    </TableRow>
                  </TableHeader>
                  <TableBody>
                    {facts.weeks.map((week) => (
                      <TableRow key={week.key}>
                        <TableCell>{WEEK_COPY[week.key].label}</TableCell>
                        <TableCell className="r">
                          {week.ethMovePct < 0 ? "−" : "+"}
                          {formatPct(week.ethMovePct, 1)}
                        </TableCell>
                        <TableCell className="r">{SWAPS_FORMAT(week.swaps)}</TableCell>
                        <TableCell className="r">{signed(week.poolVsHoldUsd.safe)}</TableCell>
                        <TableCell className="r">{signed(week.poolVsHoldUsd.balanced)}</TableCell>
                        <TableCell className="r">{signed(week.poolVsHoldUsd.aggressive)}</TableCell>
                        <TableCell className="r">{signed(week.widePassiveVsHoldUsd)}</TableCell>
                      </TableRow>
                    ))}
                  </TableBody>
                </Table>
                <p className="vl-table__note">
                  Dollars ahead of or behind simply holding both tokens, per{" "}
                  {formatUsd(facts.capitalUsd, 0)}.
                </p>
              </div>
            </Disclosure>
          </div>
        </div>
      </div>
    </section>
  )
}

function Safety() {
  const facts = buildSafetyFacts()
  const ranges = buildLimitRanges()
  return (
    <section aria-labelledby="vl-safety-title" className="vl-band">
      <div className="vl-container vl-safety">
        <div className="vl-safety__rules" data-rise>
          <h2 id="vl-safety-title">What nobody can do to your deposit</h2>
          <ul className="vl-rules">
            {facts.map((fact) => (
              <li key={fact.title}>{fact.line}</li>
            ))}
          </ul>
        </div>
        <div className="vl-limits vl-ticks vl-rise-2" data-rise>
          <div className="vl-limits__head">
            <h3>Limits written into each pool</h3>
            <p className="vl-legend" aria-hidden>
              <span>
                <span className="vl-legend__bar" />
                Allowed
              </span>
              <span>
                <span className="vl-legend__dot" />
                Balanced pool today
              </span>
            </p>
          </div>
          <ul className="vl-ranges">
            {ranges.map((row) => (
              <li key={row.label} className="vl-range">
                <span className="vl-range__label" aria-hidden>
                  {row.short}
                </span>
                <span className="vl-range__value num" aria-hidden>
                  {row.range}
                </span>
                <span
                  className="vl-range__track"
                  role="img"
                  aria-label={`${row.label}: ${row.range}.${
                    row.balancedText ? ` The Balanced pool is set to ${row.balancedText}.` : ""
                  }`}
                  style={
                    {
                      "--from": row.from,
                      "--span": row.to - row.from,
                      "--at": row.balanced ?? 0,
                    } as React.CSSProperties
                  }
                >
                  <span className="vl-range__bar" />
                  {row.balanced !== null && (
                    <span className="vl-range__dot">
                      <span />
                    </span>
                  )}
                </span>
              </li>
            ))}
          </ul>
          <p className="vl-foot">{SAFETY_FOOTNOTE}</p>
        </div>
      </div>
    </section>
  )
}

function ContractLink({ row }: { row: ContractRow }) {
  return (
    <a
      href={row.href}
      target="_blank"
      rel="noreferrer"
      aria-label={`${row.name} on Uniscan: ${row.address}`}
      className="vl-contract"
    >
      <span className="vl-contract__name">{row.name}</span>
      <span className="vl-contract__role">{row.role}</span>
      <span className="vl-contract__addr num">
        {shortAddress(row.address)}
        <ExternalLinkIcon aria-hidden />
      </span>
    </a>
  )
}

/** "Lean 0.60, spread 0.12%": each pool's live setting, in the words the limits use. */
function poolSetting(key: TierKey): string {
  const p = createInitialSimState(2000).tiers[key].curveParams
  return `Lean ${(p.gammaBps / 10_000).toFixed(2)}, spread ${formatPct(p.baseSpreadBps / 100)}`
}

function Live() {
  const contracts = buildContracts()
  const pools = contracts.pools.map((row, i) => ({ ...row, role: poolSetting(TIER_ORDER[i]) }))
  return (
    <section aria-labelledby="vl-live-title" className="vl-band vl-band--tight">
      <div className="vl-container vl-live" data-rise>
        <h2 id="vl-live-title" className="vl-h2--quiet">
          Live on Unichain Sepolia
        </h2>
        <div className="vl-live__body">
          <ul className="vl-contracts">
            {pools.map((row) => (
              <li key={row.address}>
                <ContractLink row={row} />
              </li>
            ))}
          </ul>
          <Disclosure label="All contracts">
            <ul className="vl-contracts vl-contracts--all">
              {contracts.others.map((row) => (
                <li key={row.address}>
                  <ContractLink row={row} />
                </li>
              ))}
            </ul>
          </Disclosure>
        </div>
      </div>
    </section>
  )
}

function Close() {
  return (
    <section aria-labelledby="vl-close-title" className="vl-band vl-band--close">
      <div className="vl-container">
        <div className="vl-close vl-ticks" data-rise>
          <div className="vl-close__copy">
            <h2 id="vl-close-title">Tilt the vault yourself, then make the trade that fixes it</h2>
            <p>Demo mode needs no wallet and uses simulated funds.</p>
          </div>
          <Actions />
        </div>
      </div>
    </section>
  )
}

export function VantageLanding() {
  return (
    <div className="vl">
      <LandingHeader theme={THEME} className="vl-header" />
      <main>
        <Hero />
        <How />
        <Proof />
        <Safety />
        <Live />
        <Close />
      </main>
      <RiseOnView />
    </div>
  )
}
