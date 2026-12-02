import Link from "next/link"
import { ExternalLinkIcon } from "lucide-react"

import "./vantage.css"

import {
  SWAPS_FORMAT,
  buildContracts,
  buildHowItWorks,
  buildLimits,
  buildProofFacts,
  buildProofLines,
  HOW_LINES,
  SAFETY_FOOTNOTE,
  buildSafetyFacts,
  shortAddress,
  type ContractRow,
} from "@/components/landing/facts"
import { LandingHeader } from "@/components/landing/LandingHeader"
import { PointField } from "@/components/landing/vantage/PointField"
import { PriceLean } from "@/components/product/PriceLean"
import { ProofChart } from "@/components/product/ProofChart"
import { Button } from "@/components/ui/button"
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table"
import { WEEK_COPY, describeVsFair, formatPct, formatSignedUsd, formatUsd } from "@/lib/product-view"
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

function Hero() {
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
          <PriceLean />
        </div>
      </div>
      <div className="vl-hero__field">
        <PointField
          className="vl-field"
          labels={[WEEK_COPY.falling.label, WEEK_COPY.rising.label]}
        />
      </div>
    </section>
  )
}

function Measure({
  figure,
  unit,
  tolerance,
}: {
  figure: string
  unit: string
  tolerance: string
}) {
  return (
    <div className="vl-measure vl-ticks">
      <span className="vl-measure__fig">
        {figure}
        <span className="u">{unit}</span>
      </span>
      <span className="vl-measure__tol">{tolerance}</span>
    </div>
  )
}

function How() {
  const { vault, trade } = buildHowItWorks()
  return (
    <section aria-labelledby="vl-how-title" className="vl-band">
      <div className="vl-container">
        <div className="vl-head">
          <h2 id="vl-how-title">One vault, one trade</h2>
        </div>
        <ol>
          <li className="vl-step">
            <h3>The vault tilts</h3>
            <Measure
              figure={`${Math.round(vault.ethSharePct)}%`}
              unit="of the vault is ETH"
              tolerance={`${vault.ethAmount.toFixed(2)} ETH against ${formatUsd(vault.usdcAmount, 0)} of USDC`}
            />
            <p>{HOW_LINES.tilts}</p>
          </li>
          <li className="vl-step">
            <h3>The price leans</h3>
            <Measure
              figure={formatUsd(vault.buyUsd)}
              unit="to buy ETH"
              tolerance={`${describeVsFair(vault.buyOffsetBps)} of ${formatUsd(vault.fairUsd)}. Selling pays ${formatUsd(vault.sellUsd)}, ${describeVsFair(vault.sellOffsetBps)}.`}
            />
            <p>{HOW_LINES.leans}</p>
          </li>
          <li className="vl-step">
            <h3>Traders bring it back</h3>
            <Measure
              figure={`+${formatUsd(trade.beatsNormalPoolUsd)}`}
              unit="against a normal pool"
              tolerance={`A ${formatUsd(trade.payUsd, 0)} trade takes the vault from ${trade.shareBeforePct.toFixed(1)}% to ${trade.shareAfterPct.toFixed(1)}% ETH.`}
            />
            <p>{HOW_LINES.returns}</p>
          </li>
        </ol>
      </div>
    </section>
  )
}

function Proof() {
  const facts = buildProofFacts()
  const lines = buildProofLines(facts)
  const signed = (value: number) => (
    <span className={value < 0 ? "vl-below" : undefined}>{formatSignedUsd(value)}</span>
  )
  return (
    <section aria-labelledby="vl-proof-title" className="vl-band vl-band--2">
      <div className="vl-container">
        <div className="vl-head">
          <h2 id="vl-proof-title">Two real weeks, replayed</h2>
        </div>
        <div className="vl-proof">
          <ul className="vl-lines">
            {lines.map((line) => (
              <li key={line.figure + line.sentence}>
                <span className="vl-lines__fig">{line.figure}</span>
                <p>{line.sentence}</p>
              </li>
            ))}
          </ul>
          <ProofChart />
        </div>
        <div className="vl-log vl-table">
          <h3>Every pool, both weeks</h3>
          <p>
            Dollars ahead of or behind simply holding both tokens, per{" "}
            {formatUsd(facts.capitalUsd, 0)}.
          </p>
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
        </div>
      </div>
    </section>
  )
}

function Safety() {
  const facts = buildSafetyFacts()
  const limits = buildLimits()
  return (
    <section aria-labelledby="vl-safety-title" className="vl-band">
      <div className="vl-container">
        <div className="vl-head">
          <h2 id="vl-safety-title">What nobody can do to your deposit</h2>
        </div>
        <ul className="vl-safety">
          {facts.map((fact) => (
            <li key={fact.title} className="vl-ticks">
              <h3>{fact.title}</h3>
              <p>{fact.body}</p>
            </li>
          ))}
        </ul>
        <div className="vl-limits vl-table">
          <h3>Limits written into each pool</h3>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Setting</TableHead>
                <TableHead className="r">Allowed</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {limits.map((row) => (
                <TableRow key={row.label}>
                  <TableCell>{row.label}</TableCell>
                  <TableCell className="r">{row.range}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
          <p className="vl-foot">{SAFETY_FOOTNOTE}</p>
        </div>
      </div>
    </section>
  )
}

function ContractTable({ title, rows }: { title: string; rows: ContractRow[] }) {
  return (
    <div className="vl-table">
      <h3>{title}</h3>
      <Table>
        <TableHeader>
          <TableRow>
            <TableHead>Contract</TableHead>
            <TableHead className="max-md:hidden">What it does</TableHead>
            <TableHead className="r">Address</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {rows.map((row) => (
            <TableRow key={row.address}>
              <TableCell>{row.name}</TableCell>
              <TableCell className="max-md:hidden">{row.role}</TableCell>
              <TableCell className="r">
                <a
                  href={row.href}
                  target="_blank"
                  rel="noreferrer"
                  aria-label={`${row.name} on Uniscan: ${row.address}`}
                >
                  {shortAddress(row.address)}
                  <ExternalLinkIcon aria-hidden className="size-3.5" />
                </a>
              </TableCell>
            </TableRow>
          ))}
        </TableBody>
      </Table>
    </div>
  )
}

function Live() {
  const contracts = buildContracts()
  const facts = buildProofFacts()
  return (
    <section aria-labelledby="vl-live-title" className="vl-band vl-band--2">
      <div className="vl-container">
        <div className="vl-head">
          <h2 id="vl-live-title">Live on Unichain Sepolia</h2>
        </div>
        <div className="vl-live">
          <div className="vl-tables">
            <ContractTable title="The three pools" rows={contracts.pools} />
            <ContractTable title="Around them" rows={contracts.others} />
          </div>
          <div className="vl-statement vl-ticks">
            <span className="vl-measure__fig">
              {SWAPS_FORMAT(facts.swapsReplayed)} <span className="u">swaps</span>
            </span>
            <p>real swaps replayed across both weeks</p>
          </div>
        </div>
      </div>
    </section>
  )
}

function Close() {
  return (
    <section aria-labelledby="vl-close-title" className="vl-band">
      <div className="vl-container">
        <div className="vl-close vl-ticks">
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
    </div>
  )
}
