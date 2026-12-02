"use client"

import * as React from "react"
import { FlaskConicalIcon, RadioTowerIcon, ZapIcon } from "lucide-react"
import { toast } from "sonner"

import { PriceLean } from "@/components/product/PriceLean"
import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert"
import { Button } from "@/components/ui/button"
import { Card, CardContent, CardDescription, CardFooter, CardHeader, CardTitle } from "@/components/ui/card"
import { Field, FieldDescription, FieldGroup, FieldLabel } from "@/components/ui/field"
import { Slider } from "@/components/ui/slider"
import { ACTION_TOAST_ID, useDesk } from "@/lib/desk-state"
import { TIER_COPY, formatPct } from "@/lib/product-view"

// The ranges the old desk's stress sliders offered, in the engine's units.
const LEAN = { min: 2_000, max: 18_000, step: 500 }
const VOLATILITY = { min: 60, max: 750, step: 10 }

/** Push the Demo pool around: balance, lean strength, volatility, and three market events. */
export function StressLab() {
  const { mode, setMode, tierKey, demoPool, demo } = useDesk()
  const leanId = React.useId()
  const volId = React.useId()

  if (mode !== "demo") {
    return (
      <Alert>
        <FlaskConicalIcon />
        <AlertTitle>The stress controls work in Demo mode</AlertTitle>
        <AlertDescription className="flex flex-col items-start gap-3">
          They change the Demo pool only. In Testnet the pools are the real ones on Unichain
          Sepolia, moved only by real trades.
          <Button size="sm" variant="outline" onClick={() => setMode("demo")}>
            Use Demo
          </Button>
        </AlertDescription>
      </Alert>
    )
  }

  const { tier } = demoPool
  const gamma = Math.max(LEAN.min, Math.min(LEAN.max, tier.curveParams.gammaBps))
  const sigma = Math.max(VOLATILITY.min, Math.min(VOLATILITY.max, tier.sigmaBps))
  const poolName = TIER_COPY[tierKey].name

  const shock = () => {
    demo.stress("vol-spike")
    toast.success("ETH fell 4% in one step. The pool measured more volatility and widened its spread.", {
      id: ACTION_TOAST_ID,
    })
  }

  const toggleFeed = () => {
    demo.stress("toggle-stale")
    toast.info(
      tier.oracleLive
        ? "The price feed is now stale. The pool falls back to its own record of recent prices."
        : "The price feed is fresh again.",
      { id: ACTION_TOAST_ID }
    )
  }

  return (
    <div className="grid items-start gap-6 lg:grid-cols-2 lg:gap-10">
      <PriceLean variant="strip" />
      <Card>
        <CardHeader>
          <CardTitle>Stress the {poolName} pool</CardTitle>
          <CardDescription>Demo only. Reset puts every pool back to its starting balance.</CardDescription>
        </CardHeader>
        <CardContent>
          <FieldGroup>
            <Field>
              <div className="flex items-baseline justify-between gap-4">
                <FieldLabel htmlFor={leanId}>Lean strength</FieldLabel>
                <span className="text-sm tabular-nums">{(gamma / 10_000).toFixed(2)}</span>
              </div>
              <Slider
                id={leanId}
                min={LEAN.min}
                max={LEAN.max}
                step={LEAN.step}
                value={[gamma]}
                onValueChange={([next]) => demo.adjust({ gammaBps: next })}
                aria-label="Lean strength"
                aria-valuetext={(gamma / 10_000).toFixed(2)}
              />
              <FieldDescription>How far the price leans for the same imbalance.</FieldDescription>
            </Field>
            <Field>
              <div className="flex items-baseline justify-between gap-4">
                <FieldLabel htmlFor={volId}>Market volatility</FieldLabel>
                <span className="text-sm tabular-nums">{formatPct(sigma / 100)}</span>
              </div>
              <Slider
                id={volId}
                min={VOLATILITY.min}
                max={VOLATILITY.max}
                step={VOLATILITY.step}
                value={[sigma]}
                onValueChange={([next]) => demo.adjust({ sigmaBps: next })}
                aria-label="Market volatility"
                aria-valuetext={formatPct(sigma / 100)}
              />
              <FieldDescription>A choppier market widens the spread and the lean.</FieldDescription>
            </Field>
          </FieldGroup>
        </CardContent>
        <CardFooter className="flex-wrap gap-2">
          <Button variant="outline" size="sm" onClick={shock}>
            <ZapIcon data-icon="inline-start" />
            Volatility shock
          </Button>
          <Button variant="outline" size="sm" onClick={toggleFeed} aria-pressed={!tier.oracleLive}>
            <RadioTowerIcon data-icon="inline-start" />
            {tier.oracleLive ? "Make the price feed stale" : "Restore the price feed"}
          </Button>
        </CardFooter>
      </Card>
    </div>
  )
}
