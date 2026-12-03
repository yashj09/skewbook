import Link from "next/link"
import { ArrowRightIcon, ClockIcon, LockOpenIcon, ShieldCheckIcon, SlidersHorizontalIcon } from "lucide-react"

import { buildProofFacts, buildSafetyFacts, SWAPS_FORMAT } from "@/components/landing/facts"
import { HeroDemo } from "@/components/landing/HeroDemo"
import { ReplayChart } from "@/components/landing/ReplayChart"
import { buildReplaySeries } from "@/components/landing/replay-series"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { formatSignedUsd, formatUsd } from "@/lib/product-view"

function Hero() {
  return (
    <section className="site-container grid items-center gap-12 py-16 sm:py-24 lg:grid-cols-[minmax(0,1fr)_minmax(0,26rem)] lg:gap-16">
      <div className="flex flex-col items-start gap-6">
        <Badge variant="outline">Uniswap v4 hook · Unichain</Badge>
        <h1 className="max-w-[14ch] text-4xl font-semibold tracking-tight sm:text-6xl">
          A pool that rebalances itself
        </h1>
        <p className="max-w-[44ch] text-lg text-pretty text-muted-foreground">
          SkewBook leans its price away from whichever token it holds too much of. Traders do the
          rebalancing, and LPs never re-centre a range.
        </p>
        <div className="flex flex-wrap gap-3">
          <Button asChild size="xl">
            <Link href="/app">
              Open the app
              <ArrowRightIcon data-icon="inline-end" />
            </Link>
          </Button>
          <Button asChild size="xl" variant="ghost">
            <Link href="#results">See the results</Link>
          </Button>
        </div>
      </div>
      <HeroDemo className="rise-in w-full" />
    </section>
  )
}

const STEPS = [
  {
    title: "The vault tilts",
    body: "A sell-off leaves the pool holding too much ETH.",
  },
  {
    title: "The price leans",
    body: "Buying ETH gets cheaper than fair; selling more ETH gets dearer.",
  },
  {
    title: "Traders fix it",
    body: "The cheap side attracts the trades that bring the vault back to balance.",
  },
] as const

function How() {
  return (
    <section aria-labelledby="how-title" className="border-t">
      <div className="site-container flex flex-col gap-10 py-16 sm:py-20">
        <h2 id="how-title" className="text-2xl font-semibold tracking-tight sm:text-3xl">
          How it works
        </h2>
        <ol className="grid gap-8 sm:grid-cols-3">
          {STEPS.map((step, i) => (
            <li key={step.title} className="flex flex-col gap-2">
              <span className="text-sm font-medium text-muted-foreground tabular-nums">0{i + 1}</span>
              <span className="text-lg font-medium">{step.title}</span>
              <span className="text-pretty text-muted-foreground">{step.body}</span>
            </li>
          ))}
        </ol>
      </div>
    </section>
  )
}

function Results() {
  const facts = buildProofFacts()
  const rally = facts.weeks.find((w) => w.key === "rising")
  const stats = [
    {
      figure: SWAPS_FORMAT(facts.swapsReplayed),
      label: "real Unichain swaps replayed, over two weeks",
    },
    {
      figure: String(facts.skewbookRebalancesMax),
      label: `manual rebalances. Passive positions needed ${facts.passiveRebalances.min} to ${facts.passiveRebalances.max}`,
    },
    {
      figure: formatUsd(facts.worstShortfallUsd),
      label: `most any pool trailed simply holding, per ${formatUsd(facts.capitalUsd, 0)}`,
    },
  ]
  return (
    <section id="results" aria-labelledby="results-title" className="scroll-mt-16 border-t">
      <div className="site-container flex flex-col gap-12 py-16 sm:py-20">
        <div className="flex max-w-2xl flex-col gap-3">
          <h2 id="results-title" className="text-2xl font-semibold tracking-tight sm:text-3xl">
            Tested on two real weeks
          </h2>
          <p className="text-pretty text-muted-foreground">
            A sell-off and a rally, replayed swap by swap through the three pools and passive
            Uniswap positions. Nothing here is a projection.
          </p>
        </div>
        <dl className="grid gap-8 sm:grid-cols-3">
          {stats.map((stat) => (
            <div key={stat.label} className="flex flex-col-reverse justify-end gap-1">
              <dt className="text-sm text-pretty text-muted-foreground">{stat.label}</dt>
              <dd className="text-4xl font-semibold tracking-tight tabular-nums">{stat.figure}</dd>
            </div>
          ))}
        </dl>
        <ReplayChart series={buildReplaySeries()} />
        {rally?.widePassiveBeatEveryPool && (
          <p className="max-w-2xl text-sm text-pretty text-muted-foreground">
            Lines show dollars ahead of or behind holding both tokens. In the rally week a wide
            passive position ended {formatSignedUsd(rally.widePassiveVsHoldUsd)} and beat all three
            pools.
          </p>
        )}
      </div>
    </section>
  )
}

const SAFETY_ICONS = [SlidersHorizontalIcon, ShieldCheckIcon, LockOpenIcon, ClockIcon] as const

function Safety() {
  const facts = buildSafetyFacts()
  return (
    <section aria-labelledby="safety-title" className="border-t">
      <div className="site-container flex flex-col gap-10 py-16 sm:py-20">
        <h2 id="safety-title" className="text-2xl font-semibold tracking-tight sm:text-3xl">
          What nobody can do to your deposit
        </h2>
        <ul className="grid gap-x-12 gap-y-8 sm:grid-cols-2">
          {facts.map((fact, i) => {
            const Icon = SAFETY_ICONS[i]
            return (
              <li key={fact.title} className="flex gap-4">
                <span className="flex size-9 shrink-0 items-center justify-center rounded-lg bg-muted">
                  <Icon aria-hidden className="size-4" />
                </span>
                <span className="flex flex-col gap-1">
                  <span className="font-medium">{fact.title}</span>
                  <span className="text-pretty text-muted-foreground">{fact.body}</span>
                </span>
              </li>
            )
          })}
        </ul>
      </div>
    </section>
  )
}

function Close() {
  return (
    <section className="border-t">
      <div className="site-container flex flex-col items-start gap-6 py-16 sm:flex-row sm:items-center sm:justify-between sm:py-20">
        <div className="flex flex-col gap-2">
          <h2 className="text-2xl font-semibold tracking-tight sm:text-3xl">Try it in Demo</h2>
          <p className="text-muted-foreground">No wallet needed. Switch to Testnet when you want real transactions.</p>
        </div>
        <Button asChild size="xl">
          <Link href="/app">
            Open the app
            <ArrowRightIcon data-icon="inline-end" />
          </Link>
        </Button>
      </div>
    </section>
  )
}

export function Landing() {
  return (
    <main className="flex-1">
      <Hero />
      <How />
      <Results />
      <Safety />
      <Close />
    </main>
  )
}
