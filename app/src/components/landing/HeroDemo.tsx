"use client"

import { RotateCcwIcon } from "lucide-react"

import { Button } from "@/components/ui/button"
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Slider } from "@/components/ui/slider"
import { useDesk } from "@/lib/desk-state"
import { MAX_ETH_SHARE_PCT, MIN_ETH_SHARE_PCT, formatPct, formatUsd } from "@/lib/product-view"
import { cn } from "@/lib/utils"

/** Whether a quote's distance from fair helps the trader, costs the usual spread, or costs more. */
function tone(offsetBps: number, restingSpreadBps: number, traderWantsLow: boolean) {
  const costBps = traderWantsLow ? offsetBps : -offsetBps
  if (costBps <= 0) return "text-positive"
  return costBps > restingSpreadBps ? "text-caution" : "text-muted-foreground"
}

function signedPct(offsetBps: number): string {
  if (offsetBps === 0) return "at fair"
  return `${offsetBps > 0 ? "+" : "−"}${formatPct(Math.abs(offsetBps) / 100)}`
}

function Price({
  label,
  price,
  offsetBps,
  toneClass,
}: {
  label: string
  price: number
  offsetBps: number
  toneClass: string
}) {
  return (
    <div className="flex flex-col gap-1 rounded-xl bg-muted p-4">
      <dt className="text-sm text-muted-foreground">{label}</dt>
      <dd className="text-2xl font-medium tracking-tight tabular-nums">{formatUsd(price)}</dd>
      <dd className={cn("text-sm tabular-nums", toneClass)}>{signedPct(offsetBps)} vs fair</dd>
    </div>
  )
}

/** The idea in one control: tilt what the vault holds and watch both prices lean. */
export function HeroDemo({ className }: { className?: string }) {
  const { demoPool, demo } = useDesk()
  const { lean } = demoPool
  const ethShare = Math.round(lean.ethSharePct)

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>Tilt the vault</CardTitle>
        <CardDescription>Live pricing code, simulated funds.</CardDescription>
        <CardAction>
          <Button variant="ghost" size="icon-sm" aria-label="Reset" onClick={() => demo.stress("reset")}>
            <RotateCcwIcon />
          </Button>
        </CardAction>
      </CardHeader>
      <CardContent className="flex flex-col gap-6">
        <div className="flex flex-col gap-3">
          <div className="flex justify-between text-sm font-medium tabular-nums">
            <span>{ethShare}% ETH</span>
            <span>{100 - ethShare}% USDC</span>
          </div>
          <Slider
            min={MIN_ETH_SHARE_PCT}
            max={MAX_ETH_SHARE_PCT}
            step={1}
            value={[ethShare]}
            onValueChange={([next]) => demo.setEthShare(next)}
            aria-label="Share of the vault held in ETH"
            aria-valuetext={`${ethShare}% ETH, ${100 - ethShare}% USDC`}
          />
        </div>
        <dl className="grid grid-cols-2 gap-3">
          <Price
            label="Sell ETH at"
            price={lean.sellUsd}
            offsetBps={lean.sellOffsetBps}
            toneClass={tone(lean.sellOffsetBps, lean.restingSpreadBps, false)}
          />
          <Price
            label="Buy ETH at"
            price={lean.buyUsd}
            offsetBps={lean.buyOffsetBps}
            toneClass={tone(lean.buyOffsetBps, lean.restingSpreadBps, true)}
          />
        </dl>
        <p className="text-sm text-pretty text-muted-foreground" aria-live="polite">
          Fair price <span className="text-foreground tabular-nums">{formatUsd(lean.fairUsd)}</span>.{" "}
          {lean.state === "balanced"
            ? "Balanced: both sides pay the same small spread."
            : lean.state === "tooMuchEth"
              ? "Too much ETH: buying ETH gets cheaper, so traders take it off the pool's hands."
              : "Too much USDC: selling ETH pays more, so traders bring ETH back."}
        </p>
      </CardContent>
    </Card>
  )
}
