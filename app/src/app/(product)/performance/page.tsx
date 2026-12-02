import type { Metadata } from "next"

import "@/components/landing/vantage/vantage.css"

import { buildProofFacts, buildProofLines } from "@/components/landing/facts"
import { ReplayChart } from "@/components/landing/vantage/ReplayChart"
import { buildReplaySeries } from "@/components/landing/vantage/story"
import { Disclosure } from "@/components/product/Disclosure"
import { ReplayExplorer } from "@/components/product/ReplayExplorer"
import { StressLab } from "@/components/product/StressLab"
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table"
import { WEEKS, buildPerformanceRows } from "@/lib/performance"
import { WEEK_COPY, formatPct, formatSignedUsd, formatUsd } from "@/lib/product-view"
import { cn } from "@/lib/utils"

export const metadata: Metadata = {
  title: "Performance",
  description:
    "Two real Unichain weeks replayed through the three pools and three passive Uniswap positions.",
}

function Signed({ value }: { value: number }) {
  return <span className={cn(value < 0 && "text-caution")}>{formatSignedUsd(value)}</span>
}

function Headlines() {
  const facts = buildProofFacts()
  const lines = buildProofLines(facts)
  return (
    <dl className="grid gap-x-10 gap-y-8 md:grid-cols-3">
      {lines.map((line) => (
        <div key={line.sentence} className="flex flex-col-reverse justify-end gap-3 border-t border-[var(--rule-2)] pt-4">
          <dt className="max-w-[30ch] text-sm text-pretty text-muted-foreground">{line.sentence}</dt>
          <dd className="text-[length:var(--type-figure)] leading-none font-extralight tracking-tight tabular-nums">
            {line.figure}
          </dd>
        </div>
      ))}
    </dl>
  )
}

function PoolTable() {
  const rows = buildPerformanceRows()
  return (
    <section aria-labelledby="perf-table" className="flex flex-col gap-4">
      <h2 id="perf-table" className="text-xl">
        Every position, both weeks
      </h2>
      <Table className="text-sm">
        <TableHeader>
          <TableRow className="hover:bg-transparent">
            <TableHead className="text-muted-foreground">Position</TableHead>
            {WEEKS.map((week) => (
              <TableHead key={week} className="text-right text-muted-foreground">
                {WEEK_COPY[week].short}
              </TableHead>
            ))}
            <TableHead className="text-right text-muted-foreground">Re-centres</TableHead>
            <TableHead className="text-right text-muted-foreground max-sm:hidden">Fees</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {rows.map((row) => (
            <TableRow key={row.key} className="hover:bg-transparent">
              <TableCell className="py-3 whitespace-normal">
                <span className="flex flex-col">
                  <span className={cn(row.isSkewBook && "text-foreground")}>{row.name}</span>
                  <span className="text-xs text-muted-foreground max-md:hidden">{row.description}</span>
                </span>
              </TableCell>
              {WEEKS.map((week) => (
                <TableCell key={week} className="text-right tabular-nums">
                  <Signed value={row.vsHoldUsd[week]} />
                </TableCell>
              ))}
              <TableCell className="text-right tabular-nums">{row.rebalances}</TableCell>
              <TableCell className="text-right tabular-nums max-sm:hidden">{formatUsd(row.feesUsd)}</TableCell>
            </TableRow>
          ))}
        </TableBody>
      </Table>
      <p className="text-xs text-muted-foreground">
        Dollars ahead of or behind simply holding both tokens, per $1,000, at the end of each
        week. Fees are what each position earned over both weeks.
      </p>
    </section>
  )
}

export default function PerformancePage() {
  const facts = buildProofFacts()
  return (
    <div className="rise-in flex flex-col gap-12">
      <div className="flex max-w-2xl flex-col gap-3">
        <h1 className="text-3xl">Two real weeks, replayed</h1>
        <p className="text-base text-pretty text-muted-foreground">
          {facts.swapsReplayed.toLocaleString("en-US")} real Unichain swaps from a sell-off week
          (ETH {formatPct(facts.weeks[0].ethMovePct, 1)} down) and a rally week (ETH{" "}
          {formatPct(facts.weeks[1].ethMovePct, 1)} up), replayed through the three pools and
          three passive Uniswap positions. Nothing here is a projection.
        </p>
      </div>

      <Headlines />

      <section aria-labelledby="perf-chart" className="flex flex-col gap-4">
        <h2 id="perf-chart" className="text-xl">
          Against simply holding, day by day
        </h2>
        <div className="vl" style={{ "--vl-c-paper-2": "var(--background)" } as React.CSSProperties}>
          <ReplayChart series={buildReplaySeries()} />
        </div>
      </section>

      <PoolTable />

      <Disclosure label="Explore the data">
        <section aria-labelledby="perf-replay" className="flex flex-col gap-6">
          <div className="flex max-w-2xl flex-col gap-2">
            <h2 id="perf-replay" className="text-xl">
              Step through a week
            </h2>
            <p className="text-sm text-pretty text-muted-foreground">
              One pool against the two passive positions that re-centre, and against holding.
            </p>
          </div>
          <ReplayExplorer />
        </section>
        <section aria-labelledby="perf-stress" className="flex flex-col gap-6">
          <div className="flex max-w-2xl flex-col gap-2">
            <h2 id="perf-stress" className="text-xl">
              Stress the Demo pool
            </h2>
            <p className="text-sm text-pretty text-muted-foreground">
              Tilt the balance, change how hard it leans and how volatile the market is, or
              throw a sell-off, a price shock or a stale price feed at it.
            </p>
          </div>
          <StressLab />
        </section>
      </Disclosure>
    </div>
  )
}
