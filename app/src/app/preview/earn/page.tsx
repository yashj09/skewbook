"use client"

import * as React from "react"
import { ArrowLeftIcon, ArrowRightIcon } from "lucide-react"

import { PriceLean } from "@/components/product/PriceLean"
import { ProofChart } from "@/components/product/ProofChart"
import { SwapCard } from "@/components/product/SwapCard"
import { TopNav, type NavLink } from "@/components/product/TopNav"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import {
  Card,
  CardAction,
  CardContent,
  CardDescription,
  CardFooter,
  CardHeader,
  CardTitle,
} from "@/components/ui/card"
import { Field, FieldDescription, FieldGroup, FieldLabel } from "@/components/ui/field"
import {
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  InputGroupText,
} from "@/components/ui/input-group"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import type { TierKey } from "@/generated/deployments"
import { useDemoState } from "@/lib/preview-state"
import {
  TIER_COPY,
  TIER_ORDER,
  buildLeanView,
  buildProofWeek,
  formatSignedUsd,
  formatUsd,
} from "@/lib/product-view"

const LINKS: readonly NavLink[] = [
  { label: "Earn", href: "#", current: true },
  { label: "Trade", href: "/preview/trade" },
  { label: "Performance", href: "/preview/hybrid#performance" },
  { label: "Curator", href: "/preview/hybrid#curator" },
]

function StatRow({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex items-baseline justify-between gap-4">
      <dt className="text-muted-foreground">{label}</dt>
      <dd className="font-mono tabular-nums">{children}</dd>
    </div>
  )
}

function VaultCard({ tierKey, onOpen }: { tierKey: TierKey; onOpen: () => void }) {
  const { sim } = useDemoState()
  const lean = buildLeanView(sim.tiers[tierKey])
  const selloff = buildProofWeek("falling", tierKey)
  const rally = buildProofWeek("rising", tierKey)

  return (
    <Card>
      <CardHeader>
        <CardTitle>{TIER_COPY[tierKey].name}</CardTitle>
        <CardDescription>{TIER_COPY[tierKey].meaning}</CardDescription>
      </CardHeader>
      <CardContent>
        <dl className="flex flex-col gap-3 text-sm">
          <StatRow label="Sell-off week vs holding">
            {formatSignedUsd(selloff.skewbookVsHoldUsd)}
          </StatRow>
          <StatRow label="Rally week vs holding">
            {formatSignedUsd(rally.skewbookVsHoldUsd)}
          </StatRow>
          <StatRow label="Manual rebalances">
            {selloff.skewbookRebalances + rally.skewbookRebalances}
          </StatRow>
          <StatRow label="In the demo vault">
            {formatUsd(lean.usdcAmount + lean.ethAmount * lean.fairUsd, 0)}
          </StatRow>
        </dl>
      </CardContent>
      <CardFooter className="mt-auto">
        <Button className="w-full" onClick={onOpen}>
          Open vault
          <ArrowRightIcon data-icon="inline-end" />
        </Button>
      </CardFooter>
    </Card>
  )
}

function VaultList({ onOpen }: { onOpen: (key: TierKey) => void }) {
  const selloff = buildProofWeek("falling", "balanced")
  const rally = buildProofWeek("rising", "balanced")

  return (
    <div className="flex flex-col gap-10">
      <div className="flex max-w-2xl flex-col gap-3">
        <h1 className="text-4xl font-semibold tracking-tight text-balance">
          Earn on ETH and USDC without re-centring
        </h1>
        <p className="text-base text-pretty text-muted-foreground">
          Each vault is a Uniswap v4 pool that leans its price away from whichever token it
          holds too much of, so traders rebalance it for you. Pick how hard it leans.
        </p>
      </div>

      <div className="grid gap-4 md:grid-cols-3">
        {TIER_ORDER.map((key) => (
          <VaultCard key={key} tierKey={key} onOpen={() => onOpen(key)} />
        ))}
      </div>

      <p className="max-w-2xl text-sm text-pretty text-muted-foreground">
        Figures are per $1,000 over one replayed week of real Unichain trades. Holding both
        tokens did slightly better than every vault in both weeks. For comparison, a wide
        passive Uniswap position ended{" "}
        <span className="font-mono text-foreground tabular-nums">
          {formatSignedUsd(selloff.widePassiveVsHoldUsd)}
        </span>{" "}
        against holding in the sell-off week and{" "}
        <span className="font-mono text-foreground tabular-nums">
          {formatSignedUsd(rally.widePassiveVsHoldUsd)}
        </span>{" "}
        in the rally week, where it beat all three vaults.
      </p>
    </div>
  )
}

function DepositStub() {
  const id = React.useId()
  return (
    <Card>
      <CardHeader>
        <CardTitle>Deposit</CardTitle>
        <CardDescription>
          You supply both tokens in the vault&rsquo;s current ratio and can withdraw at any
          time.
        </CardDescription>
        <CardAction>
          <Badge variant="outline">Not built in this preview</Badge>
        </CardAction>
      </CardHeader>
      <CardContent>
        <FieldGroup>
          <Field data-disabled>
            <FieldLabel htmlFor={id}>Amount</FieldLabel>
            <InputGroup>
              <InputGroupInput id={id} disabled placeholder="0.00" inputMode="decimal" />
              <InputGroupAddon align="inline-end">
                <InputGroupText>USDC</InputGroupText>
              </InputGroupAddon>
            </InputGroup>
            <FieldDescription>The matching amount of ETH is worked out for you.</FieldDescription>
          </Field>
        </FieldGroup>
      </CardContent>
      <CardFooter>
        <Button className="w-full" size="lg" disabled>
          Deposit
        </Button>
      </CardFooter>
    </Card>
  )
}

function VaultDetail({ onBack }: { onBack: () => void }) {
  const { tierKey } = useDemoState()

  return (
    <div className="flex flex-col gap-8">
      <div className="flex flex-col items-start gap-4">
        <Button variant="ghost" size="sm" onClick={onBack} className="-ml-2.5">
          <ArrowLeftIcon data-icon="inline-start" />
          All vaults
        </Button>
        <div className="flex max-w-2xl flex-col gap-2">
          <h1 className="text-4xl font-semibold tracking-tight">
            {TIER_COPY[tierKey].name} vault
          </h1>
          <p className="text-base text-pretty text-muted-foreground">
            {TIER_COPY[tierKey].meaning}
          </p>
        </div>
      </div>

      <div className="grid items-start gap-8 lg:grid-cols-[minmax(0,1fr)_24rem]">
        <div className="flex min-w-0 flex-col gap-8">
          <PriceLean />
          <ProofChart />
        </div>
        <Tabs defaultValue="deposit">
          <TabsList className="w-full">
            <TabsTrigger value="deposit">Deposit</TabsTrigger>
            <TabsTrigger value="trade">Trade</TabsTrigger>
          </TabsList>
          <TabsContent value="deposit">
            <DepositStub />
          </TabsContent>
          <TabsContent value="trade">
            <SwapCard />
          </TabsContent>
        </Tabs>
      </div>
    </div>
  )
}

export default function EarnPreview() {
  const { setTierKey } = useDemoState()
  const [view, setView] = React.useState<"list" | "detail">("list")

  return (
    <>
      <TopNav links={LINKS} />
      <main className="mx-auto max-w-6xl px-4 py-10 sm:px-6 lg:py-16">
        {view === "list" ? (
          <VaultList
            onOpen={(key) => {
              setTierKey(key)
              setView("detail")
              window.scrollTo({ top: 0 })
            }}
          />
        ) : (
          <VaultDetail onBack={() => setView("list")} />
        )}
      </main>
    </>
  )
}
