import Image from "next/image"
import Link from "next/link"
import { ExternalLinkIcon } from "lucide-react"

import "./dusk.css"

import {
  SWAPS_FORMAT,
  buildContracts,
  buildHowItWorks,
  buildLimits,
  buildProofFacts,
  buildProofLines,
  SAFETY_FOOTNOTE,
  buildSafetyFacts,
  shortAddress,
  type ContractRow,
} from "@/components/landing/facts"
import { LandingHeader } from "@/components/landing/LandingHeader"
import { HowTour } from "@/components/landing/dusk/HowTour"
import { PriceLean } from "@/components/product/PriceLean"
import { ProofChart } from "@/components/product/ProofChart"
import { Button } from "@/components/ui/button"
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card"
import { themePath } from "@/lib/themes"

const THEME = "dusk" as const

function Actions() {
  return (
    <div className="dl-actions">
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
    <section aria-labelledby="dl-hero-title" className="dl-hero">
      <div className="dl-hero__photo">
        <Image
          src="/landing/valley-fog-dusk.jpg"
          alt="Fog filling a valley at sunset, seen from the Ballon d'Alsace in eastern France"
          fill
          sizes="100vw"
          quality={75}
          fetchPriority="high"
          loading="eager"
        />
      </div>
      <div aria-hidden className="dl-hero__scrim" />
      <div aria-hidden className="dl-hero__shade" />
      <div className="dl-container">
        <div className="dl-hero__grid">
          <div className="dl-hero__copy">
            <h1 id="dl-hero-title">A Uniswap v4 pool that rebalances itself</h1>
            <p className="dl-hero__lede">
              Its price leans away from whichever token the vault holds too much of, so traders
              rebalance it and nobody re-centres liquidity by hand.
            </p>
            <Actions />
          </div>
          <div className="dl-hero__product">
            <PriceLean />
          </div>
        </div>
      </div>
    </section>
  )
}

function How() {
  const { vault, trade } = buildHowItWorks()
  return (
    <section aria-labelledby="dl-how-title" className="dl-band">
      <div className="dl-container">
        <div className="dl-head">
          <h2 id="dl-how-title">One vault, one trade</h2>
        </div>
        <HowTour vault={vault} trade={trade} />
      </div>
    </section>
  )
}

function Proof() {
  const facts = buildProofFacts()
  const lines = buildProofLines(facts)
  return (
    <section aria-labelledby="dl-proof-title" className="dl-band dl-band--2">
      <div className="dl-container">
        <div className="dl-head">
          <h2 id="dl-proof-title">Two real weeks, replayed</h2>
        </div>
        <div className="dl-proof">
          <ul className="dl-tally">
            {lines.map((line) => (
              <li key={line.figure + line.sentence}>
                <span className="dl-tally__figure">{line.figure}</span>
                <p>{line.sentence}</p>
              </li>
            ))}
          </ul>
          <div className="dl-well">
            <ProofChart />
          </div>
        </div>
      </div>
    </section>
  )
}

function Safety() {
  const facts = buildSafetyFacts()
  const limits = buildLimits()
  return (
    <section aria-labelledby="dl-safety-title" className="dl-band">
      <div className="dl-container">
        <div className="dl-head">
          <h2 id="dl-safety-title">What nobody can do to your deposit</h2>
        </div>
        <div className="dl-safety">
          <ul className="dl-facts">
            {facts.map((fact) => (
              <li key={fact.title}>
                <h3>{fact.title}</h3>
                <p>{fact.body}</p>
              </li>
            ))}
          </ul>
          <div>
            <Card>
              <CardHeader>
                <CardTitle>Limits written into each pool</CardTitle>
              </CardHeader>
              <CardContent>
                <dl className="dl-rows">
                  {limits.map((row) => (
                    <div key={row.label}>
                      <dt>{row.label}</dt>
                      <dd className="num">{row.range}</dd>
                    </div>
                  ))}
                </dl>
              </CardContent>
            </Card>
            <p className="dl-foot">{SAFETY_FOOTNOTE}</p>
          </div>
        </div>
      </div>
    </section>
  )
}

function Accounts({ title, rows }: { title: string; rows: ContractRow[] }) {
  return (
    <div>
      <h3>{title}</h3>
      <Card>
        <CardContent>
          <ul>
            {rows.map((row) => (
              <li key={row.address} className="dl-account">
                <span aria-hidden className="dl-account__initial">
                  {row.name.charAt(0)}
                </span>
                <span>
                  <span className="dl-account__name">{row.name}</span>
                  <span className="dl-account__role">{row.role}</span>
                </span>
                <a
                  href={row.href}
                  target="_blank"
                  rel="noreferrer"
                  aria-label={`${row.name} on Uniscan: ${row.address}`}
                >
                  {shortAddress(row.address)}
                  <ExternalLinkIcon aria-hidden className="size-3.5" />
                </a>
              </li>
            ))}
          </ul>
        </CardContent>
      </Card>
    </div>
  )
}

function Live() {
  const contracts = buildContracts()
  const facts = buildProofFacts()
  return (
    <section aria-labelledby="dl-live-title" className="dl-band dl-band--2">
      <div className="dl-container">
        <div className="dl-head">
          <h2 id="dl-live-title">Live on Unichain Sepolia</h2>
        </div>
        <div className="dl-live">
          <div className="dl-accounts">
            <Accounts title="The three pools" rows={contracts.pools} />
            <Accounts title="Around them" rows={contracts.others} />
          </div>
          <div className="dl-statement">
            <span className="dl-statement__figure">{SWAPS_FORMAT(facts.swapsReplayed)}</span>
            <p>real swaps replayed across both weeks</p>
          </div>
        </div>
      </div>
    </section>
  )
}

function Close() {
  return (
    <section aria-labelledby="dl-close-title" className="dl-band">
      <div className="dl-container">
        <div className="dl-close">
          <div className="dl-close__copy">
            <h2 id="dl-close-title">Tilt the vault yourself, then make the trade that fixes it</h2>
            <p>Demo mode needs no wallet and uses simulated funds.</p>
          </div>
          <Actions />
        </div>
        <Credit />
      </div>
    </section>
  )
}

function Credit() {
  return (
    <p className="dl-credit">
      Photograph: &ldquo;
      <a
        href="https://commons.wikimedia.org/wiki/File:Vallee-brouillard.jpg"
        target="_blank"
        rel="noreferrer"
      >
        Vallée-brouillard
      </a>
      &rdquo; by Thomas Bresson,{" "}
      <a href="https://creativecommons.org/licenses/by/3.0" target="_blank" rel="noreferrer">
        CC BY 3.0
      </a>
      , via Wikimedia Commons.
    </p>
  )
}

export function DuskLanding() {
  return (
    <div className="dl">
      <LandingHeader theme={THEME} stuckAfter={520} className="dl-header" />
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
