import Link from "next/link"
import { ExternalLinkIcon } from "lucide-react"

import "./hybrid.css"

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
import { describeVsFair, formatUsd } from "@/lib/product-view"
import { themePath } from "@/lib/themes"

const THEME = "hybrid" as const

function Cta({ size = "lg" }: { size?: "lg" | "default" }) {
  return (
    <div className="flex flex-wrap gap-3">
      <Button asChild size={size}>
        <Link href={themePath(THEME, "trade")}>Open the app</Link>
      </Button>
      <Button asChild size={size} variant="outline">
        <Link href={themePath(THEME, "earn")}>Earn as an LP</Link>
      </Button>
    </div>
  )
}

function Num({ children }: { children: React.ReactNode }) {
  return <span className="hl-figure font-mono font-semibold">{children}</span>
}

function SectionHead({ id, title, lead }: { id: string; title: string; lead?: string }) {
  return (
    <div className="flex max-w-2xl flex-col gap-3">
      <h2
        id={id}
        className="min-w-0 text-3xl leading-tight font-semibold tracking-tight text-balance [overflow-wrap:break-word] md:text-[2.5rem]"
      >
        {title}
      </h2>
      {lead && <p className="text-base text-pretty text-muted-foreground">{lead}</p>}
    </div>
  )
}

function Hero() {
  return (
    <section
      aria-labelledby="hero-title"
      className="grid items-center gap-10 py-10 lg:min-h-[calc(100svh-3.5rem)] lg:grid-cols-[minmax(0,5fr)_minmax(0,6fr)] lg:gap-14 lg:py-12"
    >
      <div className="flex flex-col gap-6">
        <h1
          id="hero-title"
          className="min-w-0 text-4xl leading-[1.05] font-semibold tracking-tight text-balance [overflow-wrap:break-word] sm:text-5xl lg:text-6xl"
        >
          A Uniswap v4 pool that rebalances itself
        </h1>
        <p className="max-w-[34rem] text-lg text-pretty text-muted-foreground">
          Its price leans away from whichever token the vault holds too much of, so traders
          rebalance it and nobody re-centres liquidity by hand.
        </p>
        <Cta />
      </div>
      <PriceLean />
    </section>
  )
}

function HowItWorks() {
  const { vault, trade } = buildHowItWorks()
  const sellNote = describeVsFair(vault.sellOffsetBps)
  const buyNote = describeVsFair(vault.buyOffsetBps)

  return (
    <section
      aria-labelledby="how-title"
      className="flex flex-col gap-10 border-t py-16 md:py-[72px]"
    >
      <SectionHead id="how-title" title="One vault, one trade" />
      <ol className="grid divide-y rounded-xl border md:grid-cols-3 md:divide-x md:divide-y-0">
        <li className="flex flex-col gap-5 p-6">
          <h3 className="text-xl font-semibold tracking-tight">The vault tilts</h3>
          <div className="flex flex-col gap-3">
            <div aria-hidden className="flex h-3 overflow-hidden rounded-full bg-chart-3">
              <div className="bg-primary" style={{ width: `${vault.ethSharePct}%` }} />
            </div>
            <dl className="grid grid-cols-2 gap-4 text-sm">
              <div className="flex flex-col gap-1">
                <dt className="text-muted-foreground">ETH</dt>
                <dd>
                  <Num>{vault.ethAmount.toFixed(2)}</Num>{" "}
                  <span className="text-muted-foreground">({Math.round(vault.ethSharePct)}%)</span>
                </dd>
              </div>
              <div className="flex flex-col gap-1">
                <dt className="text-muted-foreground">USDC</dt>
                <dd>
                  <Num>{formatUsd(vault.usdcAmount, 0)}</Num>{" "}
                  <span className="text-muted-foreground">
                    ({Math.round(vault.usdcSharePct)}%)
                  </span>
                </dd>
              </div>
            </dl>
          </div>
          <p className="text-sm text-pretty text-muted-foreground">
            {HOW_LINES.tilts}
          </p>
        </li>

        <li className="flex flex-col gap-5 p-6">
          <h3 className="text-xl font-semibold tracking-tight">The price leans</h3>
          <dl className="flex flex-col gap-3 text-sm">
            <div className="flex items-baseline justify-between gap-4">
              <dt className="text-muted-foreground">You buy ETH at</dt>
              <dd className="text-right">
                <Num>{formatUsd(vault.buyUsd)}</Num>
                <span className="block text-xs text-positive">{buyNote}</span>
              </dd>
            </div>
            <div className="flex items-baseline justify-between gap-4">
              <dt className="text-muted-foreground">You sell ETH at</dt>
              <dd className="text-right">
                <Num>{formatUsd(vault.sellUsd)}</Num>
                <span className="block text-xs text-caution">{sellNote}</span>
              </dd>
            </div>
          </dl>
          <p className="text-sm text-pretty text-muted-foreground">
            {HOW_LINES.leans}
          </p>
        </li>

        <li className="flex flex-col gap-5 p-6">
          <h3 className="text-xl font-semibold tracking-tight">Traders bring it back</h3>
          <div className="flex flex-col gap-3 text-sm">
            <p>
              <Num>{formatUsd(trade.payUsd, 0)}</Num> buys <Num>{trade.receiveEth.toFixed(4)}</Num>{" "}
              ETH, <Num>{formatUsd(trade.beatsNormalPoolUsd)}</Num> more than a normal pool pays.
            </p>
            <div aria-hidden className="flex h-3 overflow-hidden rounded-full bg-chart-3">
              <div className="bg-primary" style={{ width: `${trade.shareAfterPct}%` }} />
            </div>
            <p className="text-muted-foreground">
              ETH share <Num>{trade.shareBeforePct.toFixed(1)}%</Num> to{" "}
              <Num>{trade.shareAfterPct.toFixed(1)}%</Num>
            </p>
          </div>
          <p className="text-sm text-pretty text-muted-foreground">
            {HOW_LINES.returns}
          </p>
        </li>
      </ol>
      
    </section>
  )
}

function Proof() {
  const facts = buildProofFacts()
  const lines = buildProofLines(facts)
  return (
    <section
      aria-labelledby="proof-title"
      className="flex flex-col gap-10 border-t py-16 md:py-[72px]"
    >
      <SectionHead
        id="proof-title"
        title="Two real weeks, replayed"
      />
      <div className="grid items-start gap-10 lg:grid-cols-[minmax(0,2fr)_minmax(0,3fr)] lg:gap-12">
        <ul className="flex flex-col divide-y">
          {lines.map((line) => (
            <li key={line.figure + line.sentence} className="flex flex-col gap-1 py-5 first:pt-0">
              <span className="hl-figure font-mono text-3xl font-semibold">{line.figure}</span>
              <p className="text-sm text-pretty text-muted-foreground">{line.sentence}</p>
            </li>
          ))}
        </ul>
        <ProofChart />
      </div>
    </section>
  )
}

function Safety() {
  const facts = buildSafetyFacts()
  const limits = buildLimits()
  return (
    <section
      aria-labelledby="safety-title"
      className="flex flex-col gap-10 border-t py-16 md:py-[72px]"
    >
      <SectionHead
        id="safety-title"
        title="What nobody can do to your deposit"
      />
      <div className="grid items-start gap-10 lg:grid-cols-2 lg:gap-12">
        <dl className="flex flex-col divide-y">
          {facts.map((fact) => (
            <div key={fact.title} className="flex flex-col gap-1 py-5 first:pt-0">
              <dt className="text-base font-semibold">{fact.title}</dt>
              <dd className="text-sm text-pretty text-muted-foreground">{fact.body}</dd>
            </div>
          ))}
        </dl>
        <div className="flex flex-col gap-3">
          <h3 className="text-xl font-semibold tracking-tight">Limits written into each pool</h3>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Setting</TableHead>
                <TableHead className="text-right">Allowed</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {limits.map((row) => (
                <TableRow key={row.label}>
                  <TableCell className="whitespace-normal">{row.label}</TableCell>
                  <TableCell className="hl-figure text-right font-mono">{row.range}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
          <p className="text-xs text-pretty text-muted-foreground">{SAFETY_FOOTNOTE}</p>
        </div>
      </div>
    </section>
  )
}

function ContractTable({ title, rows }: { title: string; rows: ContractRow[] }) {
  return (
    <div className="flex flex-col gap-2">
      <h3 className="text-xl font-semibold tracking-tight">{title}</h3>
      <Table>
        <TableHeader>
          <TableRow>
            <TableHead>Contract</TableHead>
            <TableHead className="max-md:hidden">What it does</TableHead>
            <TableHead className="text-right">Address</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {rows.map((row) => (
            <TableRow key={row.address}>
              <TableCell className="font-medium">{row.name}</TableCell>
              <TableCell className="text-muted-foreground max-md:hidden">{row.role}</TableCell>
              <TableCell className="text-right">
                <Button asChild variant="link" size="sm" className="hl-address h-auto p-0 font-mono">
                  <a
                    href={row.href}
                    target="_blank"
                    rel="noreferrer"
                    aria-label={`${row.name} on Uniscan: ${row.address}`}
                  >
                    {shortAddress(row.address)}
                    <ExternalLinkIcon data-icon="inline-end" />
                  </a>
                </Button>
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
    <section
      aria-labelledby="live-title"
      className="flex flex-col gap-10 border-t py-16 md:py-[72px]"
    >
      <SectionHead
        id="live-title"
        title="Live on Unichain Sepolia"
      />
      <div className="grid items-start gap-10 lg:grid-cols-[minmax(0,1fr)_minmax(0,16rem)] lg:gap-12">
        <div className="flex min-w-0 flex-col gap-8">
          <ContractTable title="The three pools" rows={contracts.pools} />
          <ContractTable title="Around them" rows={contracts.others} />
        </div>
        <div className="flex flex-col gap-2 lg:sticky lg:top-24">
          <span className="hl-figure font-mono text-4xl font-semibold">
            {SWAPS_FORMAT(facts.swapsReplayed)}
          </span>
          <p className="text-sm text-pretty text-muted-foreground">
            real swaps replayed across both weeks
          </p>
        </div>
      </div>
    </section>
  )
}

function Close() {
  return (
    <section
      aria-labelledby="close-title"
      className="mb-16 flex flex-col items-start gap-6 rounded-2xl bg-muted px-6 py-10 md:mb-[72px] md:px-12 md:py-14"
    >
      <h2
        id="close-title"
        className="min-w-0 max-w-2xl text-3xl leading-tight font-semibold tracking-tight text-balance [overflow-wrap:break-word] md:text-[2.5rem]"
      >
        Tilt the vault yourself, then make the trade that fixes it
      </h2>
      <p className="max-w-xl text-base text-pretty text-muted-foreground">
        Demo mode needs no wallet and uses simulated funds.
      </p>
      <Cta />
    </section>
  )
}

export function HybridLanding() {
  return (
    <>
      <LandingHeader theme={THEME} className="hl-header" />
      <main className="mx-auto w-full max-w-6xl px-4 sm:px-6">
        <Hero />
        <HowItWorks />
        <Proof />
        <Safety />
        <Live />
        <Close />
      </main>
    </>
  )
}
