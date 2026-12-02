"use client"

import * as React from "react"
import { PauseIcon, PlayIcon } from "lucide-react"
import { CartesianGrid, Line, LineChart, ReferenceLine, XAxis, YAxis } from "recharts"

import { DetailRow } from "@/components/product/Advanced"
import { Button } from "@/components/ui/button"
import { ChartContainer, ChartTooltip, ChartTooltipContent, type ChartConfig } from "@/components/ui/chart"
import { Field, FieldLabel } from "@/components/ui/field"
import { Slider } from "@/components/ui/slider"
import { ToggleGroup, ToggleGroupItem } from "@/components/ui/toggle-group"
import type { ReplayRegimeKey } from "@/generated/backtest"
import type { TierKey } from "@/generated/deployments"
import { useDesk } from "@/lib/desk-state"
import { WEEKS, buildReplayDays } from "@/lib/performance"
import { TIER_COPY, TIER_ORDER, WEEK_COPY, formatPct, formatUsd } from "@/lib/product-view"

const STEP_MS = 850

const chartConfig = {
  pool: { label: "Pool", color: "var(--primary)" },
  passiveModerate: { label: "±5% passive", color: "var(--chart-2)" },
  passiveNarrow: { label: "±1% passive", color: "var(--chart-4)" },
  holding: { label: "Simply holding", color: "var(--chart-5)" },
} satisfies ChartConfig

function isWeek(value: string): value is ReplayRegimeKey {
  return (WEEKS as readonly string[]).includes(value)
}

function isTier(value: string): value is TierKey {
  return (TIER_ORDER as readonly string[]).includes(value)
}

/** Step through one replayed week, day by day, for one pool against the passive positions. */
export function ReplayExplorer() {
  const { tierKey, setTierKey } = useDesk()
  const [week, setWeek] = React.useState<ReplayRegimeKey>("falling")
  const [day, setDay] = React.useState(7)
  const [playing, setPlaying] = React.useState(false)
  const sliderId = React.useId()

  const days = React.useMemo(() => buildReplayDays(week, tierKey), [week, tierKey])
  const last = days.length - 1
  const point = days[Math.min(day, last)]
  const poolName = `${TIER_COPY[tierKey].name} pool`

  React.useEffect(() => {
    if (!playing) return
    const timer = window.setInterval(() => {
      setDay((current) => {
        if (current >= last) {
          setPlaying(false)
          return current
        }
        return current + 1
      })
    }, STEP_MS)
    return () => window.clearInterval(timer)
  }, [playing, last])

  const togglePlay = () => {
    if (playing) {
      setPlaying(false)
      return
    }
    if (day >= last) setDay(0)
    setPlaying(true)
  }

  const values = days.flatMap((d) => [d.pool, d.passiveModerate, d.passiveNarrow, d.holding])
  const domain: [number, number] = [
    Math.floor(Math.min(...values) / 10) * 10,
    Math.ceil(Math.max(...values) / 10) * 10,
  ]

  return (
    <div className="flex flex-col gap-6">
      <div className="flex flex-wrap items-end gap-x-6 gap-y-4">
        <Field className="w-auto">
          <FieldLabel id={`${sliderId}-week`}>Week</FieldLabel>
          <ToggleGroup
            type="single"
            variant="outline"
            size="sm"
            spacing={0}
            value={week}
            onValueChange={(next) => {
              if (!isWeek(next)) return
              setPlaying(false)
              setWeek(next)
              setDay(7)
            }}
            aria-labelledby={`${sliderId}-week`}
          >
            {WEEKS.map((key) => (
              <ToggleGroupItem key={key} value={key}>
                {WEEK_COPY[key].short}
              </ToggleGroupItem>
            ))}
          </ToggleGroup>
        </Field>
        <Field className="w-auto">
          <FieldLabel id={`${sliderId}-pool`}>Pool</FieldLabel>
          <ToggleGroup
            type="single"
            variant="outline"
            size="sm"
            spacing={0}
            value={tierKey}
            onValueChange={(next) => isTier(next) && setTierKey(next)}
            aria-labelledby={`${sliderId}-pool`}
          >
            {TIER_ORDER.map((key) => (
              <ToggleGroupItem key={key} value={key}>
                {TIER_COPY[key].name}
              </ToggleGroupItem>
            ))}
          </ToggleGroup>
        </Field>
      </div>

      <div className="flex items-center gap-4">
        <Button
          variant="outline"
          size="icon"
          onClick={togglePlay}
          aria-label={playing ? "Pause the replay" : "Play the replay"}
        >
          {playing ? <PauseIcon /> : <PlayIcon />}
        </Button>
        <Field className="min-w-0 flex-1">
          <FieldLabel htmlFor={sliderId} className="sr-only">
            Day of the week
          </FieldLabel>
          <Slider
            id={sliderId}
            min={0}
            max={last}
            step={1}
            value={[Math.min(day, last)]}
            onValueChange={([next]) => {
              setPlaying(false)
              setDay(next)
            }}
            aria-label="Day of the week"
            aria-valuetext={point.label}
          />
        </Field>
        <span className="w-14 shrink-0 text-right text-sm tabular-nums">{point.label}</span>
      </div>

      <div className="grid gap-8 lg:grid-cols-[minmax(0,1fr)_minmax(0,20rem)]">
        <ChartContainer config={chartConfig} initialDimension={{ width: 640, height: 224 }} className="aspect-auto h-56 w-full">
          <LineChart accessibilityLayer data={days} margin={{ top: 8, right: 12, bottom: 0, left: 0 }}>
            <CartesianGrid vertical={false} />
            <XAxis dataKey="label" tickLine={false} axisLine={false} tickMargin={8} tickFormatter={(l: string) => l.replace("Day ", "")} />
            <YAxis domain={domain} width={52} tickLine={false} axisLine={false} tickFormatter={(v: number) => formatUsd(v, 0)} />
            <ReferenceLine x={point.label} stroke="var(--foreground)" strokeDasharray="3 3" />
            <ChartTooltip content={<ChartTooltipContent indicator="line" formatter={(value, name) => (
              <span className="flex w-full items-center justify-between gap-4">
                <span className="text-muted-foreground">{name === "pool" ? poolName : chartConfig[name as keyof typeof chartConfig]?.label}</span>
                <span className="tabular-nums">{formatUsd(Number(value))}</span>
              </span>
            )} />} />
            <Line dataKey="holding" type="monotone" stroke="var(--color-holding)" strokeDasharray="4 4" strokeWidth={1.25} dot={false} isAnimationActive={false} />
            <Line dataKey="passiveNarrow" type="monotone" stroke="var(--color-passiveNarrow)" strokeWidth={1.25} dot={false} isAnimationActive={false} />
            <Line dataKey="passiveModerate" type="monotone" stroke="var(--color-passiveModerate)" strokeWidth={1.25} dot={false} isAnimationActive={false} />
            <Line dataKey="pool" type="monotone" stroke="var(--color-pool)" strokeWidth={2.25} dot={false} isAnimationActive={false} />
          </LineChart>
        </ChartContainer>

        <dl className="flex flex-col gap-2 text-sm" aria-live="polite">
          <DetailRow label="ETH price">{formatUsd(point.ethPrice)}</DetailRow>
          <DetailRow label={poolName}>{formatUsd(point.pool)}</DetailRow>
          <DetailRow label="±5% passive">{formatUsd(point.passiveModerate)}</DetailRow>
          <DetailRow label="±1% passive">{formatUsd(point.passiveNarrow)}</DetailRow>
          <DetailRow label="Simply holding">{formatUsd(point.holding)}</DetailRow>
          <DetailRow label="±1% re-centres so far">{point.narrowRebalancesSoFar}</DetailRow>
          <DetailRow label="Pool re-centres so far">{point.poolRebalancesSoFar}</DetailRow>
          <DetailRow label="Trades at a better-than-fair price">{point.discountFillsSoFar}</DetailRow>
          <DetailRow label="Measured volatility">{formatPct(point.avgSigmaBps / 100)}</DetailRow>
        </dl>
      </div>
      <p className="text-xs text-muted-foreground">
        Each position starts the week with $1,000. Values are at the end of each day.
      </p>
    </div>
  )
}
