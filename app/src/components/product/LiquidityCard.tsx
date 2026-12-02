"use client"

import * as React from "react"
import { toast } from "sonner"

import { Button } from "@/components/ui/button"
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card"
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
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { ToggleGroup, ToggleGroupItem } from "@/components/ui/toggle-group"
import { DEMO_TOAST_ID, useDemoState } from "@/lib/desk-state"
import {
  TIER_COPY,
  buildDepositQuote,
  buildWithdrawQuote,
  formatUsd,
} from "@/lib/product-view"

const ETH_PRESETS = ["0.5", "1", "2"] as const
const WITHDRAW_PRESETS = ["25", "50", "75", "100"] as const

function parseAmount(input: string): number {
  return /^\d*\.?\d+$/.test(input.trim()) ? Number(input) : 0
}

function DepositForm() {
  const { tier, tierKey, walletEth, walletUsdc, deposit } = useDemoState()
  const [ethInput, setEthInput] = React.useState<string>("1")
  const id = React.useId()
  const amount = parseAmount(ethInput)
  const quote = React.useMemo(() => buildDepositQuote(tier, amount), [tier, amount])

  const error = !quote.ok
    ? quote.message
    : amount > walletEth
      ? "The demo wallet does not hold that much ETH."
      : quote.usdcAmount > walletUsdc
        ? "The demo wallet does not hold enough USDC to go with that ETH."
        : null

  const submit = (event: React.FormEvent) => {
    event.preventDefault()
    if (!quote.ok || error) return
    const outcome = deposit(amount)
    if (!outcome.ok) {
      toast.error(outcome.message, { id: DEMO_TOAST_ID })
      return
    }
    toast.success(
      `Deposited ${outcome.eth.toFixed(3)} ETH and ${formatUsd(outcome.usdc)} USDC into the ${TIER_COPY[tierKey].name} pool.`,
      { id: DEMO_TOAST_ID }
    )
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-5">
      <FieldGroup>
        <Field data-invalid={error ? true : undefined}>
          <FieldLabel htmlFor={id}>ETH to deposit</FieldLabel>
          <InputGroup>
            <InputGroupInput
              id={id}
              inputMode="decimal"
              autoComplete="off"
              value={ethInput}
              onChange={(e) => setEthInput(e.target.value)}
              aria-invalid={error ? true : undefined}
              className="font-mono tabular-nums"
            />
            <InputGroupAddon align="inline-end">
              <InputGroupText>ETH</InputGroupText>
            </InputGroupAddon>
          </InputGroup>
          <ToggleGroup
            type="single"
            variant="outline"
            size="sm"
            value={ethInput}
            onValueChange={(next) => next && setEthInput(next)}
            aria-label="Quick amounts"
          >
            {ETH_PRESETS.map((preset) => (
              <ToggleGroupItem key={preset} value={preset} className="font-mono tabular-nums">
                {preset}
              </ToggleGroupItem>
            ))}
          </ToggleGroup>
          {error ? (
            <FieldError>{error}</FieldError>
          ) : (
            <FieldDescription aria-live="polite">
              You also add{" "}
              <span className="font-mono text-foreground tabular-nums">
                {quote.ok ? formatUsd(quote.usdcAmount) : "$0.00"}
              </span>{" "}
              USDC, in the pool&rsquo;s current ratio.
            </FieldDescription>
          )}
        </Field>
      </FieldGroup>
      <Button type="submit" size="lg" className="w-full" disabled={Boolean(error)}>
        Deposit in Demo
      </Button>
    </form>
  )
}

function WithdrawForm() {
  const { tier, tierKey, position, withdraw } = useDemoState()
  const [pct, setPct] = React.useState<string>("25")
  const quote = React.useMemo(() => buildWithdrawQuote(tier, Number(pct)), [tier, pct])

  const submit = (event: React.FormEvent) => {
    event.preventDefault()
    if (!position.hasPosition) return
    const outcome = withdraw(Number(pct))
    if (!outcome.ok) {
      toast.error(outcome.message, { id: DEMO_TOAST_ID })
      return
    }
    toast.success(
      `Withdrew ${pct}% from the ${TIER_COPY[tierKey].name} pool: ${outcome.eth.toFixed(3)} ETH and ${formatUsd(outcome.usdc)} USDC.`,
      { id: DEMO_TOAST_ID }
    )
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-5">
      <FieldGroup>
        <Field>
          <FieldLabel id="withdraw-share-label">Share of your position</FieldLabel>
          <ToggleGroup
            type="single"
            variant="outline"
            spacing={0}
            value={pct}
            onValueChange={(next) => next && setPct(next)}
            aria-labelledby="withdraw-share-label"
            className="w-full"
          >
            {WITHDRAW_PRESETS.map((preset) => (
              <ToggleGroupItem
                key={preset}
                value={preset}
                className="flex-1 font-mono tabular-nums"
              >
                {preset}%
              </ToggleGroupItem>
            ))}
          </ToggleGroup>
          <FieldDescription aria-live="polite">
            {position.hasPosition ? (
              <>
                You get back about{" "}
                <span className="font-mono text-foreground tabular-nums">
                  {quote.eth.toFixed(3)}
                </span>{" "}
                ETH and{" "}
                <span className="font-mono text-foreground tabular-nums">
                  {formatUsd(quote.usdc)}
                </span>{" "}
                USDC. Withdrawing is never blocked.
              </>
            ) : (
              "There is nothing left to withdraw from this pool."
            )}
          </FieldDescription>
        </Field>
      </FieldGroup>
      <Button type="submit" size="lg" className="w-full" disabled={!position.hasPosition}>
        Withdraw in Demo
      </Button>
    </form>
  )
}

/** Deposit and withdraw for the selected pool, wired to the sim engine through the shared Demo state. */
export function LiquidityCard({ className }: { className?: string }) {
  const { tierKey } = useDemoState()

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>{TIER_COPY[tierKey].name} pool</CardTitle>
        <CardDescription>
          You add both tokens in the pool&rsquo;s current ratio and can take them back at any
          time.
        </CardDescription>
      </CardHeader>
      <CardContent>
        <Tabs defaultValue="deposit">
          <TabsList variant="line">
            <TabsTrigger value="deposit">Deposit</TabsTrigger>
            <TabsTrigger value="withdraw">Withdraw</TabsTrigger>
          </TabsList>
          <TabsContent value="deposit" className="pt-3">
            <DepositForm />
          </TabsContent>
          <TabsContent value="withdraw" className="pt-3">
            <WithdrawForm />
          </TabsContent>
        </Tabs>
      </CardContent>
    </Card>
  )
}
