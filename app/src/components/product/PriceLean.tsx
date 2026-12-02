"use client"

import * as React from "react"
import { RotateCcwIcon, TrendingDownIcon } from "lucide-react"
import { toast } from "sonner"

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
import { Skeleton } from "@/components/ui/skeleton"
import { Slider } from "@/components/ui/slider"
import { ACTION_TOAST_ID, useDesk } from "@/lib/desk-state"
import {
  MAX_ETH_SHARE_PCT,
  MIN_ETH_SHARE_PCT,
  describeVsFair,
  formatUsd,
  type LeanView,
} from "@/lib/product-view"
import { cn } from "@/lib/utils"

/** The price track spans this far either side of the fair price (1%). */
const TRACK_HALF_RANGE_BPS = 100

function trackPosition(offsetBps: number): number {
  const clamped = Math.max(-TRACK_HALF_RANGE_BPS, Math.min(TRACK_HALF_RANGE_BPS, offsetBps))
  return 50 + (clamped / TRACK_HALF_RANGE_BPS) * 50
}

/** How a quote compares with the fair price, in words, plus whether it favours the trader. */
function describeOffset(
  offsetBps: number,
  restingSpreadBps: number,
  traderWantsLow: boolean
): { text: string; tone: "positive" | "caution" | "neutral" } {
  const text = describeVsFair(offsetBps)
  if (offsetBps === 0) return { text, tone: "positive" }
  const costBps = traderWantsLow ? offsetBps : -offsetBps
  if (costBps < 0) return { text, tone: "positive" }
  return { text, tone: costBps > restingSpreadBps ? "caution" : "neutral" }
}

const TONE_CLASS = {
  positive: "text-positive",
  caution: "text-caution",
  neutral: "text-muted-foreground",
} as const

function Quote({
  label,
  price,
  note,
  tone,
  align,
}: {
  label: string
  price: number
  note: string
  tone: keyof typeof TONE_CLASS
  align: "start" | "center" | "end"
}) {
  return (
    <div
      className={cn(
        "flex min-w-0 flex-col gap-1",
        align === "center" && "items-center text-center",
        align === "end" && "items-end text-right"
      )}
    >
      <dt className="text-xs text-muted-foreground">{label}</dt>
      <dd className="text-base tabular-nums sm:text-xl">
        {formatUsd(price)}
      </dd>
      <dd className={cn("text-xs", TONE_CLASS[tone])}>{note}</dd>
    </div>
  )
}

function Quotes({ lean }: { lean: LeanView }) {
  const sell = describeOffset(lean.sellOffsetBps, lean.restingSpreadBps, false)
  const buy = describeOffset(lean.buyOffsetBps, lean.restingSpreadBps, true)
  return (
    <dl className="grid grid-cols-3 gap-2">
      <Quote
        label="You sell ETH at"
        price={lean.sellUsd}
        note={sell.text}
        tone={sell.tone}
        align="start"
      />
      <Quote
        label="Fair price"
        price={lean.fairUsd}
        note="from the oracle"
        tone="neutral"
        align="center"
      />
      <Quote
        label="You buy ETH at"
        price={lean.buyUsd}
        note={buy.text}
        tone={buy.tone}
        align="end"
      />
    </dl>
  )
}

/** The pool's two quotes as a band on a price line. The band slides away from the fair price as the vault tilts. */
function PriceTrack({ lean, easing }: { lean: LeanView; easing: boolean }) {
  const left = trackPosition(lean.sellOffsetBps)
  const right = trackPosition(lean.buyOffsetBps)
  // The band is a full-width layer scaled down from its left edge; each edge is a zero-width
  // mark moved by a share of the track (container units), so it all moves with transform alone.
  const transition = easing && "transition-transform duration-700 ease-out"
  const edge = cn("absolute top-1/2 left-0 h-6 w-0", transition)
  const at = (pct: number) => `translate(calc(${pct / 100} * 100cqi), -50%)`

  return (
    <div aria-hidden className="flex flex-col gap-2 px-6">
      <div className="@container relative h-14">
        <div className="absolute inset-x-0 top-1/2 h-px bg-border" />
        <div
          className={cn("absolute inset-x-0 top-1/2 h-6 origin-left bg-primary/20", transition)}
          style={{ transform: `${at(left)} scaleX(${(right - left) / 100})` }}
        />
        <div className={edge} style={{ transform: at(left) }}>
          <div className="absolute inset-y-0 left-0 w-0.5 bg-primary" />
          <span className="absolute top-full left-0 mt-1 -translate-x-1/2 text-xs text-muted-foreground">
            Sell
          </span>
        </div>
        <div className={edge} style={{ transform: at(right) }}>
          <div className="absolute inset-y-0 left-0 w-0.5 -translate-x-full bg-primary" />
          <span className="absolute top-full left-0 mt-1 -translate-x-1/2 text-xs text-muted-foreground">
            Buy
          </span>
        </div>
        <div className="absolute inset-y-1 left-1/2 w-px bg-foreground" />
        <span className="absolute bottom-full left-1/2 -translate-x-1/2 translate-y-1 text-xs whitespace-nowrap">
          Fair price
        </span>
      </div>
      <div className="flex justify-between pt-3 text-xs text-muted-foreground">
        <span>Lower price</span>
        <span>Higher price</span>
      </div>
    </div>
  )
}

/** What the vault holds, as a draggable control in Demo and a read-only bar on the real pools. */
function BalanceControl({ lean, interactive }: { lean: LeanView; interactive: boolean }) {
  const { demo } = useDesk()
  const ethShare = Math.round(lean.ethSharePct)

  return (
    <div className="flex flex-col gap-3">
      <div className="flex items-baseline justify-between gap-4 text-sm">
        <span>
          ETH <span className="tabular-nums">{ethShare}%</span>
        </span>
        <span className="text-xs text-muted-foreground">What the vault holds</span>
        <span>
          <span className="tabular-nums">{100 - ethShare}%</span> USDC
        </span>
      </div>
      {interactive ? (
        <Slider
          size="lg"
          min={MIN_ETH_SHARE_PCT}
          max={MAX_ETH_SHARE_PCT}
          step={1}
          value={[ethShare]}
          onValueChange={([next]) => demo.setEthShare(next)}
          aria-label="Share of the vault held in ETH"
          aria-valuetext={`${ethShare}% ETH, ${100 - ethShare}% USDC`}
        />
      ) : (
        <div
          role="meter"
          aria-label="Share of the vault held in ETH"
          aria-valuemin={0}
          aria-valuemax={100}
          aria-valuenow={ethShare}
          aria-valuetext={`${ethShare}% ETH, ${100 - ethShare}% USDC`}
          className="relative h-1.5 overflow-hidden rounded-full bg-muted"
        >
          <div
            className="absolute inset-0 origin-left rounded-full bg-chart-2 transition-transform duration-700 ease-out motion-reduce:transition-none"
            style={{ transform: `scaleX(${lean.ethSharePct / 100})` }}
          />
        </div>
      )}
      <div className="flex justify-between gap-4 text-xs text-muted-foreground tabular-nums">
        <span>{lean.ethAmount.toFixed(2)} ETH</span>
        <span>{formatUsd(lean.usdcAmount, 0)}</span>
      </div>
    </div>
  )
}

function useLeanActions() {
  const { demo } = useDesk()
  return {
    reset: () => {
      demo.stress("reset")
      toast.info("Demo reset to its starting balance.", { id: ACTION_TOAST_ID })
    },
    selloff: () => {
      if (!demo.stress("toxic-sell")) {
        toast.info("The demo wallet has no ETH left to sell. Reset to start again.", {
          id: ACTION_TOAST_ID,
        })
        return
      }
      toast.success("Three traders each sold 2 ETH into the vault. Watch the prices lean.", {
        id: ACTION_TOAST_ID,
      })
    },
  }
}

/**
 * The core idea, made draggable: change what the vault holds and watch both of the
 * pool's prices lean away from the fair price. On the real pools it is read-only.
 */
export function PriceLean({
  variant = "full",
  source = "active",
  className,
}: {
  variant?: "full" | "strip"
  /** "demo" always shows the Demo pool (the landing page); "active" follows the mode. */
  source?: "active" | "demo"
  className?: string
}) {
  const { mode, pool, demoPool, easing } = useDesk()
  const { selloff, reset } = useLeanActions()
  const shown = source === "demo" ? demoPool : pool
  const interactive = source === "demo" || mode === "demo"

  if (!shown) {
    return (
      <Card size="sm" className={className}>
        <CardContent className="flex flex-col gap-4" aria-busy>
          <Skeleton className="h-5 w-3/4" />
          <Skeleton className="h-1.5 w-full" />
          <Skeleton className="h-14 w-full" />
        </CardContent>
      </Card>
    )
  }
  const { lean } = shown

  if (variant === "strip") {
    return (
      <Card size="sm" className={className}>
        <CardContent className="flex flex-col gap-4">
          <p aria-live="polite" className="text-sm text-pretty">
            {lean.sentence}
          </p>
          <BalanceControl lean={lean} interactive={interactive} />
          <Quotes lean={lean} />
          {interactive ? (
            <div className="flex flex-wrap items-center justify-between gap-2">
              <Button variant="outline" size="sm" onClick={selloff}>
                <TrendingDownIcon data-icon="inline-start" />
                Simulate a sell-off
              </Button>
              <Button variant="ghost" size="sm" onClick={reset}>
                <RotateCcwIcon data-icon="inline-start" />
                Reset
              </Button>
            </div>
          ) : (
            <p className="text-xs text-muted-foreground">
              Read from the pool on Unichain Sepolia. Drag the balance in Demo mode.
            </p>
          )}
        </CardContent>
      </Card>
    )
  }

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>Drag the balance. Watch the price lean.</CardTitle>
        <CardDescription>
          A live demo pool. Every number comes from the same pricing code the contract runs.
        </CardDescription>
        <CardAction>
          <Button variant="ghost" size="sm" onClick={reset}>
            <RotateCcwIcon data-icon="inline-start" />
            Reset
          </Button>
        </CardAction>
      </CardHeader>
      <CardContent className="flex flex-col gap-8">
        <BalanceControl lean={lean} interactive={interactive} />
        <PriceTrack lean={lean} easing={easing} />
        <Quotes lean={lean} />
        <p aria-live="polite" className="text-base text-pretty">
          {lean.sentence}
        </p>
      </CardContent>
      <CardFooter className="flex-wrap gap-x-4 gap-y-2">
        <Button variant="outline" onClick={selloff}>
          <TrendingDownIcon data-icon="inline-start" />
          Simulate a sell-off
        </Button>
        <p className="text-xs text-muted-foreground">
          Three traders each dump 2 ETH into the vault.
        </p>
      </CardFooter>
    </Card>
  )
}
