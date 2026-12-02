"use client"

import * as React from "react"
import { CartesianGrid, Line, LineChart, ReferenceLine, XAxis, YAxis } from "recharts"

import {
  ChartContainer,
  ChartTooltip,
  ChartTooltipContent,
  type ChartConfig,
} from "@/components/ui/chart"
import { WEEK_COPY, formatPct, formatSignedUsd } from "@/lib/product-view"
import { cn } from "@/lib/utils"

import { isBelowFold, useReducedMotion, useSeenOnce } from "./motion"
import type { ReplayDay, ReplayWeekSeries } from "./story"

const chartConfig = {
  safe: { label: "Safe pool", color: "var(--chart-2)" },
  balanced: { label: "Balanced pool", color: "var(--primary)" },
  aggressive: { label: "Aggressive pool", color: "var(--chart-2)" },
  widePassive: { label: "Wide passive position", color: "var(--chart-5)" },
} satisfies ChartConfig

type SeriesKey = keyof typeof chartConfig

/** Plot margins in px. The HTML end labels use the same numbers to line up with the lines. */
const MARGIN = { top: 12, right: 20, bottom: 0, left: 0 }
const X_AXIS_H = 28
const Y_AXIS_W = 44
/** Smallest gap between two end labels, as a share of the plot height. */
const LABEL_GAP = 0.085

function domainOf(series: ReplayWeekSeries[]): [number, number] {
  const values = series.flatMap((w) =>
    w.days.flatMap((d) => [d.safe, d.balanced, d.aggressive, d.widePassive])
  )
  return [Math.floor(Math.min(...values)), Math.ceil(Math.max(...values))]
}

function ticksOf([lo, hi]: [number, number]): number[] {
  const ticks: number[] = []
  for (let v = Math.ceil(lo / 2) * 2; v <= hi; v += 2) ticks.push(v)
  return ticks
}

interface EndLabel {
  key: SeriesKey | "holding"
  text: string
  value: string | null
  /** 0 at the top of the plot, 1 at the bottom. */
  at: number
}

/** Where each line ends, as a label beside it, nudged apart so none overlap. */
function endLabels(
  last: ReplayDay,
  [lo, hi]: [number, number],
  withHolding: boolean
): EndLabel[] {
  const rows: EndLabel[] = [
    { key: "widePassive", text: "Wide passive", value: formatSignedUsd(last.widePassive), at: 0 },
    { key: "safe", text: "Safe", value: null, at: 0 },
    { key: "balanced", text: "Balanced", value: formatSignedUsd(last.balanced), at: 0 },
    { key: "aggressive", text: "Aggressive", value: null, at: 0 },
  ]
  if (withHolding) rows.push({ key: "holding", text: "Simply holding", value: null, at: 0 })
  for (const row of rows) row.at = (hi - (row.key === "holding" ? 0 : last[row.key])) / (hi - lo)
  rows.sort((a, b) => a.at - b.at)
  for (let i = 1; i < rows.length; i++) {
    rows[i].at = Math.max(rows[i].at, rows[i - 1].at + LABEL_GAP)
  }
  const overflow = rows[rows.length - 1].at - 1
  if (overflow > 0) for (const row of rows) row.at -= overflow
  return rows
}

function WeekPanel({
  week,
  domain,
  wipe,
  withHolding,
  delayMs,
}: {
  week: ReplayWeekSeries
  domain: [number, number]
  wipe: "off" | "armed" | "run"
  withHolding: boolean
  delayMs: number
}) {
  const last = week.days[week.days.length - 1]
  const moved = `ETH ${week.ethMovePct < 0 ? "−" : "+"}${formatPct(week.ethMovePct, 1)}`
  return (
    <figure className="vl-replay__week">
      <figcaption className="vl-replay__caption">
        <span>{WEEK_COPY[week.key].label}</span>
        <span className="vl-replay__moved num">{moved}</span>
      </figcaption>
      <div className="vl-replay__frame">
        <ChartContainer
          config={chartConfig}
          initialDimension={{ width: 560, height: 300 }}
          className="vl-replay__plot aspect-auto w-full"
        >
          <LineChart accessibilityLayer data={week.days} margin={MARGIN}>
            <CartesianGrid vertical={false} />
            <XAxis
              dataKey="day"
              height={X_AXIS_H}
              tickLine={false}
              axisLine={false}
              tickMargin={8}
              interval="preserveStartEnd"
              minTickGap={6}
              tickFormatter={(d: string) => (d === "0" ? "Start" : d === "7" ? "Day 7" : d)}
            />
            <YAxis
              domain={domain}
              ticks={ticksOf(domain)}
              width={Y_AXIS_W}
              tickLine={false}
              axisLine={false}
              tickFormatter={(v: number) => formatSignedUsd(v, 0)}
            />
            <ReferenceLine
              y={0}
              stroke="var(--rule-2)"
              strokeWidth={1}
            />
            <ChartTooltip
              content={
                <ChartTooltipContent
                  indicator="line"
                  labelFormatter={(d) => (d === "0" ? "Start" : `Day ${String(d)}`)}
                  formatter={(value, name) => (
                    <span className="flex w-full items-center justify-between gap-4">
                      <span className="text-muted-foreground">
                        {chartConfig[name as SeriesKey]?.label ?? name}
                      </span>
                      <span className="tabular-nums">{formatSignedUsd(Number(value))}</span>
                    </span>
                  )}
                />
              }
            />
            <Line
              dataKey="safe"
              type="monotone"
              stroke="var(--color-safe)"
              strokeWidth={1.25}
              strokeOpacity={0.75}
              dot={false}
              isAnimationActive={false}
            />
            <Line
              dataKey="aggressive"
              type="monotone"
              stroke="var(--color-aggressive)"
              strokeWidth={1.25}
              strokeOpacity={0.75}
              dot={false}
              isAnimationActive={false}
            />
            <Line
              dataKey="widePassive"
              type="monotone"
              stroke="var(--color-widePassive)"
              strokeWidth={1.5}
              strokeDasharray="5 4"
              dot={false}
              isAnimationActive={false}
            />
            <Line
              dataKey="balanced"
              type="monotone"
              stroke="var(--color-balanced)"
              strokeWidth={2.5}
              dot={false}
              isAnimationActive={false}
            />
          </LineChart>
        </ChartContainer>
        <ul className="vl-replay__ends" aria-hidden>
          {endLabels(last, domain, withHolding).map((label) => (
            <li
              key={label.key}
              className={cn("vl-replay__end", `vl-replay__end--${label.key}`)}
              style={{ "--at": label.at } as React.CSSProperties}
            >
              {label.text}
              {label.value && <span className="num"> {label.value}</span>}
            </li>
          ))}
        </ul>
        {wipe !== "off" && (
          <span
            aria-hidden
            className="vl-replay__wipe"
            data-run={wipe === "run"}
            style={{ transitionDelay: `${delayMs}ms` }}
          />
        )}
      </div>
    </figure>
  )
}

/**
 * Both replayed weeks on one dollar scale: the three pools and the wide passive position,
 * against simply holding, per $1,000. Each week is read once, left to right, by a sweep
 * the first time it scrolls into view.
 */
export function ReplayChart({ series }: { series: ReplayWeekSeries[] }) {
  const ref = React.useRef<HTMLDivElement>(null)
  const reduced = useReducedMotion()
  const seen = useSeenOnce(ref, 0.4)
  const [wipe, setWipe] = React.useState<"off" | "armed" | "run">("off")
  const domain = domainOf(series)

  React.useLayoutEffect(() => {
    const node = ref.current
    if (reduced || !node || !isBelowFold(node)) return
    setWipe("armed")
  }, [reduced])

  React.useEffect(() => {
    if (wipe !== "armed" || !seen) return
    // One frame at the armed state so the transform has somewhere to start from.
    const frame = requestAnimationFrame(() => setWipe("run"))
    return () => cancelAnimationFrame(frame)
  }, [wipe, seen])

  return (
    <div
      ref={ref}
      className="vl-replay"
      style={
        {
          "--plot-top": `${MARGIN.top}px`,
          "--plot-bottom": `${X_AXIS_H + MARGIN.bottom}px`,
          "--plot-left": `${Y_AXIS_W}px`,
        } as React.CSSProperties
      }
    >
      {series.map((week, i) => (
        <WeekPanel
          key={week.key}
          week={week}
          domain={domain}
          wipe={wipe}
          delayMs={i * 450}
          withHolding={i === 0}
        />
      ))}
    </div>
  )
}
