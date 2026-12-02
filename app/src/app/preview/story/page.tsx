"use client"

import { DoorOpenIcon, PauseCircleIcon, RulerIcon, type LucideIcon } from "lucide-react"

import { PriceLean } from "@/components/product/PriceLean"
import { ProofChart } from "@/components/product/ProofChart"
import { Section } from "@/components/product/Section"
import { SwapCard } from "@/components/product/SwapCard"
import { TierPicker } from "@/components/product/TierPicker"
import { TopNav } from "@/components/product/TopNav"
import {
  Accordion,
  AccordionContent,
  AccordionItem,
  AccordionTrigger,
} from "@/components/ui/accordion"
import { Badge } from "@/components/ui/badge"
import { useDemoState } from "@/lib/preview-state"

function SafetyPoint({
  icon: Icon,
  title,
  children,
}: {
  icon: LucideIcon
  title: string
  children: React.ReactNode
}) {
  return (
    <li className="flex flex-col gap-2">
      <Icon aria-hidden className="size-5 text-primary" />
      <h3 className="text-base font-medium">{title}</h3>
      <p className="text-sm text-pretty text-muted-foreground">{children}</p>
    </li>
  )
}

function Num({ children }: { children: React.ReactNode }) {
  return <span className="font-mono text-foreground tabular-nums">{children}</span>
}

function NotBuilt() {
  return <Badge variant="outline">Not built in this preview</Badge>
}

export default function StoryPreview() {
  const { tier, sim } = useDemoState()
  const { mandate } = tier

  return (
    <>
      <TopNav />
      <main className="mx-auto flex max-w-3xl flex-col gap-24 px-4 py-12 sm:px-6 sm:py-20">
        <section className="flex flex-col gap-8">
          <div className="flex flex-col gap-4">
            <h1 className="text-4xl font-semibold tracking-tight text-balance sm:text-5xl">
              A pool that rebalances itself by leaning its price
            </h1>
            <p className="text-base text-pretty text-muted-foreground">
              SkewBook is a Uniswap v4 pool that quotes its own prices. When its vault holds
              too much of one token, that token gets cheaper to buy and costlier to sell.
              Try it: drag the balance below.
            </p>
          </div>
          <PriceLean />
        </section>

        <Section
          eyebrow="Step 2"
          title="Try a trade"
          lead="Tilt the vault above, then trade against it. A trade that brings it back into balance beats a normal pool; a trade that tilts it further pays more."
        >
          <SwapCard className="max-w-md" />
        </Section>

        <Section
          eyebrow="Step 3"
          title="Earn by supplying the vault"
          lead="Liquidity providers pick one of three pools. They differ only in how hard they lean the price. None of them needs manual re-centring."
        >
          <TierPicker />
          <div>
            <NotBuilt />
            <p className="pt-2 text-sm text-muted-foreground">
              Deposit and withdraw come with the full build. Your choice here drives the
              demo, the swap card and the chart.
            </p>
          </div>
        </Section>

        <Section
          eyebrow="Step 4"
          title="The proof, including the week it lost"
          lead="Real mainnet swaps replayed through SkewBook and through passive Uniswap positions."
        >
          <ProofChart />
        </Section>

        <Section
          eyebrow="Step 5"
          title="What keeps deposits safe"
          lead="The limits are enforced by the contract, and loosening them takes a one-day delay, so providers can leave first."
        >
          <ul className="grid gap-8 sm:grid-cols-3">
            <SafetyPoint icon={RulerIcon} title="Limits providers approved">
              The curator can tune the pool only inside set limits. The price can never lean
              more than <Num>{(mandate.maxShiftCapBps / 100).toFixed(1)}%</Num> from fair, and
              no single trade can take more than{" "}
              <Num>{(mandate.maxSwapFractionCapBps / 100).toFixed(0)}%</Num> of either token.
            </SafetyPoint>
            <SafetyPoint icon={PauseCircleIcon} title="Guardian pause">
              A guardian can pause trading if something looks wrong. Pausing stops swaps and
              new deposits. It never blocks withdrawals.
            </SafetyPoint>
            <SafetyPoint icon={DoorOpenIcon} title="Always-open exit">
              Withdrawals are never gated. You can take your share out even while trading is
              paused.
            </SafetyPoint>
          </ul>
        </Section>

        <Section title="Advanced" lead="For people who want the mechanics.">
          <Accordion type="single" collapsible>
            <AccordionItem value="formula">
              <AccordionTrigger>How the price is set</AccordionTrigger>
              <AccordionContent>
                <p className="text-sm text-pretty text-muted-foreground">
                  The pool starts from the oracle&rsquo;s fair price, shifts it in proportion
                  to how lopsided the vault is and how volatile the market has been, then
                  quotes a spread around the shifted price. This is the Avellaneda–Stoikov
                  market-making model. The demo runs a TypeScript port of the
                  contract&rsquo;s integer maths.
                </p>
              </AccordionContent>
            </AccordionItem>
            <AccordionItem value="activity">
              <AccordionTrigger>Demo activity log</AccordionTrigger>
              <AccordionContent>
                <ol className="flex flex-col gap-2 text-sm text-muted-foreground">
                  {sim.tape.map((item) => (
                    <li key={item.id}>{item.summary}</li>
                  ))}
                </ol>
              </AccordionContent>
            </AccordionItem>
            <AccordionItem value="depth">
              <AccordionTrigger>Full depth ladder</AccordionTrigger>
              <AccordionContent>
                <NotBuilt />
              </AccordionContent>
            </AccordionItem>
            <AccordionItem value="curator">
              <AccordionTrigger>Curator controls and rule tests</AccordionTrigger>
              <AccordionContent>
                <NotBuilt />
              </AccordionContent>
            </AccordionItem>
            <AccordionItem value="contracts">
              <AccordionTrigger>Contracts on Unichain Sepolia</AccordionTrigger>
              <AccordionContent>
                <NotBuilt />
              </AccordionContent>
            </AccordionItem>
          </Accordion>
        </Section>
      </main>
    </>
  )
}
