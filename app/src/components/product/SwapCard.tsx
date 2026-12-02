"use client"

import * as React from "react"
import { ChevronDownIcon } from "lucide-react"
import { toast } from "sonner"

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
import {
  Collapsible,
  CollapsibleContent,
  CollapsibleTrigger,
} from "@/components/ui/collapsible"
import {
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
} from "@/components/ui/field"
import {
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  InputGroupText,
} from "@/components/ui/input-group"
import { Separator } from "@/components/ui/separator"
import { ToggleGroup, ToggleGroupItem } from "@/components/ui/toggle-group"
import { DEMO_TOAST_ID, useDemoState } from "@/lib/desk-state"
import {
  TIER_COPY,
  buildSwapQuote,
  explainSwapPrice,
  formatPct,
  formatSignedUsd,
  formatUsd,
  type SwapSide,
} from "@/lib/product-view"
import { cn } from "@/lib/utils"

const SIDE = {
  sellEth: {
    label: "Sell ETH",
    pay: "ETH",
    receive: "USDC",
    presets: ["0.5", "1", "2.5"],
    start: "1",
    receiveDigits: 2,
  },
  buyEth: {
    label: "Buy ETH",
    pay: "USDC",
    receive: "ETH",
    presets: ["500", "1000", "2500"],
    start: "1000",
    receiveDigits: 4,
  },
} as const satisfies Record<SwapSide, unknown>

function parseAmount(input: string): number {
  return /^\d*\.?\d+$/.test(input.trim()) ? Number(input) : 0
}

function DetailRow({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex items-baseline justify-between gap-4">
      <dt className="text-muted-foreground">{label}</dt>
      <dd className="text-right font-mono tabular-nums">{children}</dd>
    </div>
  )
}

/** Simplified swap: amount in, amount out, and how that compares with a normal pool. */
export function SwapCard({ className }: { className?: string }) {
  const { tier, tierKey, lean, walletEth, walletUsdc, swap } = useDemoState()
  const [side, setSide] = React.useState<SwapSide>("sellEth")
  const [amountInput, setAmountInput] = React.useState<string>(SIDE.sellEth.start)
  const [detailsOpen, setDetailsOpen] = React.useState(false)
  const amountId = React.useId()

  const copy = SIDE[side]
  const amount = parseAmount(amountInput)
  const quote = React.useMemo(() => buildSwapQuote(tier, side, amount), [tier, side, amount])
  const walletBalance = side === "sellEth" ? walletEth : walletUsdc
  const overBalance = amount > walletBalance
  const error = !quote.ok
    ? quote.message
    : overBalance
      ? `The demo wallet does not hold that much ${copy.pay}.`
      : null

  const handleSwap = () => {
    if (!quote.ok) return
    const outcome = swap(side, amount)
    if (!outcome.ok) {
      toast.error(outcome.message, { id: DEMO_TOAST_ID })
      return
    }
    toast.success(
      `${side === "sellEth" ? "Sold" : "Bought"} ETH: paid ${amountInput} ${copy.pay}, received ${quote.receiveAmount.toFixed(copy.receiveDigits)} ${copy.receive}.`,
      { id: DEMO_TOAST_ID }
    )
  }

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>Swap</CardTitle>
        <CardDescription>
          Demo wallet:{" "}
          <span className="font-mono tabular-nums">{walletEth.toFixed(2)}</span> ETH,{" "}
          <span className="font-mono tabular-nums">{formatUsd(walletUsdc, 0)}</span> USDC
        </CardDescription>
        <CardAction>
          <Badge variant="secondary">{TIER_COPY[tierKey].name} pool</Badge>
        </CardAction>
      </CardHeader>

      <CardContent className="flex flex-col gap-5">
        <ToggleGroup
          type="single"
          variant="outline"
          spacing={0}
          value={side}
          onValueChange={(next) => {
            if (next !== "sellEth" && next !== "buyEth") return
            setSide(next)
            setAmountInput(SIDE[next].start)
          }}
          aria-label="Trade direction"
          className="w-full"
        >
          <ToggleGroupItem value="sellEth" className="flex-1">
            {SIDE.sellEth.label}
          </ToggleGroupItem>
          <ToggleGroupItem value="buyEth" className="flex-1">
            {SIDE.buyEth.label}
          </ToggleGroupItem>
        </ToggleGroup>

        <FieldGroup>
          <Field data-invalid={error ? true : undefined}>
            <FieldLabel htmlFor={amountId}>You pay</FieldLabel>
            <InputGroup>
              <InputGroupInput
                id={amountId}
                inputMode="decimal"
                autoComplete="off"
                value={amountInput}
                onChange={(e) => setAmountInput(e.target.value)}
                aria-invalid={error ? true : undefined}
                className="font-mono tabular-nums"
              />
              <InputGroupAddon align="inline-end">
                <InputGroupText>{copy.pay}</InputGroupText>
              </InputGroupAddon>
            </InputGroup>
            <ToggleGroup
              type="single"
              variant="outline"
              size="sm"
              value={amountInput}
              onValueChange={(next) => next && setAmountInput(next)}
              aria-label="Quick amounts"
            >
              {copy.presets.map((preset) => (
                <ToggleGroupItem key={preset} value={preset} className="font-mono tabular-nums">
                  {preset}
                </ToggleGroupItem>
              ))}
            </ToggleGroup>
            {error ? (
              <FieldError>{error}</FieldError>
            ) : (
              <FieldDescription className="sr-only">Amount of {copy.pay} to pay</FieldDescription>
            )}
          </Field>
        </FieldGroup>

        <Separator />

        <div className="flex flex-col gap-1" aria-live="polite">
          <span className="text-sm text-muted-foreground">You receive</span>
          <span className="flex items-baseline gap-2">
            <span className="font-mono text-3xl font-semibold tabular-nums">
              {quote.ok
                ? quote.receiveAmount.toLocaleString("en-US", {
                    minimumFractionDigits: copy.receiveDigits,
                    maximumFractionDigits: copy.receiveDigits,
                  })
                : "0"}
            </span>
            <span className="text-base text-muted-foreground">{copy.receive}</span>
          </span>
        </div>

        <div className="flex items-baseline justify-between gap-4 text-sm">
          <span className="text-muted-foreground">vs a normal pool</span>
          {quote.ok ? (
            <span
              className={cn(
                "font-medium",
                quote.vsNormalPoolUsd >= 0 ? "text-positive" : "text-caution"
              )}
            >
              <span className="font-mono tabular-nums">
                {formatSignedUsd(quote.vsNormalPoolUsd)}
              </span>{" "}
              {quote.vsNormalPoolUsd >= 0 ? "better" : "worse"}
            </span>
          ) : (
            <span className="text-muted-foreground">No quote</span>
          )}
        </div>

        <Collapsible open={detailsOpen} onOpenChange={setDetailsOpen}>
          <CollapsibleTrigger asChild>
            <Button variant="ghost" size="sm" className="-ml-2.5">
              Details
              <ChevronDownIcon
                data-icon="inline-end"
                className={cn("transition-transform", detailsOpen && "rotate-180")}
              />
            </Button>
          </CollapsibleTrigger>
          <CollapsibleContent>
            {quote.ok ? (
              <div className="flex flex-col gap-3 pt-3 text-sm">
                <p className="font-medium text-pretty">Why this price</p>
                <p className="text-pretty text-muted-foreground">{explainSwapPrice(quote)}</p>
                <dl className="flex flex-col gap-2">
                  <DetailRow label="Price per ETH">{formatUsd(quote.pricePerEthUsd)}</DetailRow>
                  <DetailRow label="Compared with the fair price">
                    {formatPct(quote.vsFairPct)} {quote.vsFairPct >= 0 ? "better" : "worse"}
                  </DetailRow>
                  <DetailRow label="Vault ETH share after">
                    {quote.ethShareBeforePct.toFixed(1)}% to {quote.ethShareAfterPct.toFixed(1)}%
                  </DetailRow>
                  <DetailRow label="Spread when balanced">
                    {lean.restingSpreadBps.toFixed(1)} bps each side
                  </DetailRow>
                  <div className="flex items-baseline justify-between gap-4">
                    <dt className="text-muted-foreground">Fair price source</dt>
                    <dd className="text-right">Pyth oracle (fixed in Demo)</dd>
                  </div>
                </dl>
                <p className="text-xs text-muted-foreground">
                  A normal pool here means a 0.05% fee pool trading at the fair price.
                </p>
              </div>
            ) : (
              <p className="pt-3 text-sm text-muted-foreground">
                Enter a valid amount to see the details.
              </p>
            )}
          </CollapsibleContent>
        </Collapsible>
      </CardContent>

      <CardFooter>
        <Button size="lg" className="w-full" disabled={Boolean(error)} onClick={handleSwap}>
          Swap in Demo
        </Button>
      </CardFooter>
    </Card>
  )
}
