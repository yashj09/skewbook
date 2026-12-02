"use client"

import { ShieldCheckIcon } from "lucide-react"

import { PreviewStub } from "@/components/product/PreviewStub"
import { PriceLean } from "@/components/product/PriceLean"
import { ProofChart } from "@/components/product/ProofChart"
import { Section } from "@/components/product/Section"
import { SwapCard } from "@/components/product/SwapCard"
import { TierPicker } from "@/components/product/TierPicker"
import { TopNav, type NavLink } from "@/components/product/TopNav"
import { Button } from "@/components/ui/button"

const LINKS: readonly NavLink[] = [
  { label: "Trade", href: "#trade" },
  { label: "Earn", href: "#earn" },
  { label: "Performance", href: "#performance" },
  { label: "Curator", href: "#curator" },
]

export default function HybridPreview() {
  return (
    <>
      <TopNav links={LINKS} />
      <main className="mx-auto flex max-w-6xl flex-col gap-20 px-4 py-10 sm:px-6 lg:py-16">
        <section className="grid items-center gap-10 lg:grid-cols-[5fr_6fr] lg:gap-14">
          <div className="flex flex-col gap-6">
            <h1 className="text-4xl font-semibold tracking-tight text-balance sm:text-5xl">
              A pool that rebalances itself by leaning its price
            </h1>
            <p className="text-base text-pretty text-muted-foreground">
              SkewBook is a Uniswap v4 pool that quotes its own prices. When its vault holds
              too much of one token, that token gets cheaper to buy and costlier to sell, so
              traders pull the vault back into balance. Nobody re-centres liquidity by hand.
            </p>
            <div className="flex flex-wrap gap-3">
              <Button asChild size="lg">
                <a href="#trade">Try a trade</a>
              </Button>
              <Button asChild size="lg" variant="outline">
                <a href="#performance">See the proof</a>
              </Button>
            </div>
          </div>
          <PriceLean />
        </section>

        <div className="grid gap-x-14 gap-y-20 lg:grid-cols-2">
          <Section
            id="trade"
            title="Trade"
            lead="Trades that bring the vault back into balance get a better price than a normal pool. Trades that tilt it further pay more."
          >
            <SwapCard />
          </Section>

          <Section
            id="earn"
            title="Earn"
            lead="Deposit into one of three pools. They differ only in how hard they lean the price."
          >
            <TierPicker layout="stacked" />
            <p className="text-sm text-muted-foreground">
              Your choice applies to the demo, the swap card and the chart below. Deposits
              and withdrawals get their own view in the full build.
            </p>
          </Section>
        </div>

        <Section
          id="performance"
          title="Performance"
          lead="Both weeks are shown, including the one where a passive position did better."
        >
          <ProofChart />
        </Section>

        <PreviewStub id="curator" icon={ShieldCheckIcon} title="Curator">
          The limits liquidity providers approved, the tuning controls, the guardian pause and
          the &ldquo;try to break the rules&rdquo; tests get their own view.
        </PreviewStub>
      </main>
    </>
  )
}
