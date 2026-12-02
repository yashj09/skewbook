"use client"

import * as React from "react"
import { CartesianGrid, Line, LineChart, ReferenceLine, XAxis, YAxis } from "recharts"

import {
  Card,
  CardContent,
  CardDescription,
  CardFooter,
  CardHeader,
  CardTitle,
} from "@/components/ui/card"
import {
  ChartContainer,
  ChartLegend,
  ChartLegendContent,
  ChartTooltip,
  ChartTooltipContent,
  type ChartConfig,
} from "@/components/ui/chart"
import { ToggleGroup, ToggleGroupItem } from "@/components/ui/toggle-group"
import type { ReplayRegimeKey } from "@/generated/backtest"
import { useDemoState } from "@/lib/preview-state"
import {
  TIER_COPY,
  WEEK_COPY,
  buildProofWeek,
  formatPct,
  formatSignedUsd,
  formatUsd,
  type ProofWeek,
} from "@/lib/product-view"
import { cn } from "@/lib/utils"

const WEEKS: readonly ReplayRegimeKey[] = ["falling", "rising"]

function Headline({
  value,
  children,
}: {
  value: number
  children: React.ReactNode
}) {
  return (
    <div className="flex flex-col gap-1">
      <span
        className={cn(
          "font-mono text-3xl font-semibold tabular-nums",
          value >= 0 ? "text-positive" : "text-caution"
        )}
      >
        {formatSignedUsd(value)}
      </span>
      <p className="text-sm text-pretty text-muted-foreground">{children}</p>
    </div>
  )
}

function Money({ value }: { value: number }) {
  return <span className="font-mono text-foreground tabular-nums">{formatUsd(value)}</span>
}

function BestPassiveSentence({ week }: { week: ProofWeek }) {
  const gap = Math.abs(week.skewbookVsBestPassiveUsd)
  if (week.skewbookVsBestPassiveUsd >= 0) {
    return (
      <>
        ahead of the best passive Uniswap position ({week.bestPassive.description}), which
        ended at <Money value={week.bestPassive.endUsd} />. SkewBook beat all three passive
        positions this week.
      </>
    )
  }
  return (
    <>
      behind the best passive Uniswap position ({week.bestPassive.description}), which ended
      at <Money value={week.bestPassive.endUsd} />. It won this week by{" "}
      <Money value={gap} />.
    </>
  )
}

/** One replay chart with a week switch and two headline numbers, including the week SkewBook lost. */
export function ProofChart({ className }: { className?: string }) {
  const { tierKey } = useDemoState()
  const [regime, setRegime] = React.useState<ReplayRegimeKey>("falling")
  const week = React.useMemo(() => buildProofWeek(regime, tierKey), [regime, tierKey])
  const tierName = TIER_COPY[tierKey].name

  const chartConfig = {
    skewbook: { label: `SkewBook ${tierName}`, color: "var(--primary)" },
    widePassive: { label: "Wide passive position", color: "var(--chart-2)" },
  } satisfies ChartConfig

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>Replayed on real trades</CardTitle>
        <CardDescription>
          Two weeks of real ETH/USDC swaps from Unichain mainnet, replayed through each
          strategy starting with <Money value={week.capitalUsd} />.
        </CardDescription>
      </CardHeader>

      <CardContent className="flex flex-col gap-6">
        <ToggleGroup
          type="single"
          variant="outline"
          spacing={0}
          value={regime}
          onValueChange={(next) => {
            if (next === "falling" || next === "rising") setRegime(next)
          }}
          aria-label="Week"
        >
          {WEEKS.map((key) => (
            <ToggleGroupItem key={key} value={key}>
              {WEEK_COPY[key].label}
            </ToggleGroupItem>
          ))}
        </ToggleGroup>

        <div className="grid gap-6 sm:grid-cols-2">
          <Headline value={week.skewbookVsHoldUsd}>
            SkewBook {tierName} against simply holding both tokens, in a week when ETH{" "}
            {week.ethMovePct < 0 ? "fell" : "rose"}{" "}
            <span className="font-mono text-foreground tabular-nums">
              {formatPct(week.ethMovePct, 1)}
            </span>
            . It ended at <Money value={week.skewbookEndUsd} />.
          </Headline>
          <Headline value={week.skewbookVsBestPassiveUsd}>
            <BestPassiveSentence week={week} />
          </Headline>
        </div>

        <ChartContainer
          config={chartConfig}
          initialDimension={{ width: 640, height: 240 }}
          className="aspect-auto h-60 w-full"
        >
          <LineChart
            accessibilityLayer
            data={week.points}
            margin={{ top: 8, right: 12, left: 0, bottom: 0 }}
          >
            <CartesianGrid vertical={false} />
            <XAxis dataKey="day" tickLine={false} axisLine={false} tickMargin={8} />
            <YAxis
              tickLine={false}
              axisLine={false}
              width={48}
              tickFormatter={(v: number) => formatSignedUsd(v, 0)}
            />
            <ReferenceLine
              y={0}
              stroke="var(--muted-foreground)"
              strokeDasharray="4 4"
              label={{
                value: "Simply holding",
                position: "insideTopRight",
                fill: "var(--muted-foreground)",
                fontSize: 12,
              }}
            />
            <ChartTooltip
              content={
                <ChartTooltipContent
                  indicator="line"
                  formatter={(value, name) => (
                    <span className="flex w-full items-center justify-between gap-4">
                      <span className="text-muted-foreground">
                        {chartConfig[name as keyof typeof chartConfig]?.label ?? name}
                      </span>
                      <span className="font-mono tabular-nums">
                        {formatSignedUsd(Number(value))}
                      </span>
                    </span>
                  )}
                />
              }
            />
            <ChartLegend content={<ChartLegendContent />} />
            <Line
              dataKey="widePassive"
              type="monotone"
              stroke="var(--color-widePassive)"
              strokeWidth={2}
              dot={false}
              isAnimationActive={false}
            />
            <Line
              dataKey="skewbook"
              type="monotone"
              stroke="var(--color-skewbook)"
              strokeWidth={3}
              dot={false}
              isAnimationActive={false}
            />
          </LineChart>
        </ChartContainer>
      </CardContent>

      <CardFooter>
        <p className="text-xs text-pretty text-muted-foreground">
          The chart shows dollars ahead of or behind simply holding, day by day. SkewBook
          needed{" "}
          <span className="font-mono text-foreground tabular-nums">
            {week.skewbookRebalances}
          </span>{" "}
          manual rebalances; the tightest passive position needed{" "}
          <span className="font-mono text-foreground tabular-nums">
            {week.passiveMaxRebalances}
          </span>
          . Replay of{" "}
          <span className="font-mono text-foreground tabular-nums">
            {week.swapsReplayed.toLocaleString("en-US")}
          </span>{" "}
          swaps.
        </p>
      </CardFooter>
    </Card>
  )
}
