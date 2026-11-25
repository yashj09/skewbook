"use client"

import * as React from "react"
import {
  Area,
  AreaChart,
  CartesianGrid,
  Line,
  LineChart,
  ReferenceLine,
  XAxis,
  YAxis,
} from "recharts"

import {
  Accordion,
  AccordionContent,
  AccordionItem,
  AccordionTrigger,
} from "@/components/ui/accordion"
import {
  Card,
  CardContent,
  CardDescription,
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
import {
  Table,
  TableBody,
  TableCaption,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { backtest, type StrategyKey } from "@/generated/backtest"
import {
  epochSeries,
  formatUsdc,
  headline,
  strategyKeys,
  strategyMeta,
  type EpochPoint,
} from "@/lib/backtest"

const chartConfig = {
  lpMinusHodl: { label: "LP minus HODL", color: "var(--foreground)" },
  gross5pct: { label: "5% of gross fees", color: "var(--chart-2)" },
  shareHwm: { label: "Share-price HWM fee", color: "var(--chart-3)" },
  charter: { label: "Charter, net of clawback", color: "var(--chart-1)" },
} satisfies ChartConfig

type SeriesKey = keyof typeof chartConfig

const PAY_SERIES = ["gross5pct", "shareHwm", "charter"] as const
const MARGIN = { top: 8, right: 48, bottom: 0, left: 0 } as const
const SYNC_ID = "backtest"

function formatTick(value: number): string {
  const rounded = Math.round(value * 100) / 100
  return rounded < 0 ? `−${Math.abs(rounded)}` : String(rounded)
}

function tooltipRow(
  value: unknown,
  _name: unknown,
  item: { dataKey?: unknown; color?: string }
) {
  const series = chartConfig[item.dataKey as SeriesKey]
  return (
    <>
      <span
        className="w-1 shrink-0 rounded-[2px] bg-(--swatch)"
        style={{ "--swatch": item.color } as React.CSSProperties}
      />
      <span className="flex flex-1 items-center justify-between gap-4 leading-none">
        <span className="text-muted-foreground">{series.label}</span>
        <span className="font-mono font-medium text-foreground tabular-nums">
          {formatUsdc(Number(value))}
        </span>
      </span>
    </>
  )
}

/** Labels only the last point of a series, in text color; the mark carries the identity. */
function endLabel(lastIndex: number) {
  return function EndLabel(props: {
    x?: number | string
    y?: number | string
    value?: unknown
    index?: number
  }) {
    if (props.index !== lastIndex) return null
    return (
      <text
        x={Number(props.x) + 8}
        y={Number(props.y)}
        dy={4}
        className="fill-foreground font-mono text-[11px] tabular-nums"
      >
        {formatUsdc(Number(props.value))}
      </text>
    )
  }
}

function PanelTitle({ title, note }: { title: string; note: string }) {
  return (
    <div className="flex flex-col gap-0.5">
      <h4 className="text-sm font-medium">{title}</h4>
      <p className="text-xs text-muted-foreground">{note}</p>
    </div>
  )
}

function StrategyCharts({ points }: { points: EpochPoint[] }) {
  const lastIndex = points.length - 1

  return (
    <div className="flex flex-col gap-6">
      <figure className="flex flex-col gap-3">
        <PanelTitle
          title="LP minus HODL"
          note="What the LPs gained or lost against holding, before any curator fee. Below zero, they trail HODL."
        />
        <ChartContainer
          config={chartConfig}
          className="aspect-auto h-44 w-full"
        >
          <AreaChart
            accessibilityLayer
            data={points}
            margin={MARGIN}
            syncId={SYNC_ID}
          >
            <CartesianGrid vertical={false} />
            <XAxis
              dataKey="day"
              tickLine={false}
              axisLine={false}
              tickMargin={8}
            />
            <YAxis
              width={44}
              tickLine={false}
              axisLine={false}
              tickFormatter={formatTick}
            />
            <ReferenceLine y={0} stroke="var(--muted-foreground)" />
            <ChartTooltip
              content={
                <ChartTooltipContent indicator="line" formatter={tooltipRow} />
              }
            />
            <Area
              dataKey="lpMinusHodl"
              type="linear"
              stroke="var(--color-lpMinusHodl)"
              strokeWidth={2}
              fill="var(--color-lpMinusHodl)"
              fillOpacity={0.08}
              dot={{ r: 3, fill: "var(--color-lpMinusHodl)" }}
              activeDot={{ r: 5 }}
              label={endLabel(lastIndex)}
              isAnimationActive={false}
            />
          </AreaChart>
        </ChartContainer>
      </figure>

      <figure className="flex flex-col gap-3">
        <PanelTitle
          title="Cumulative curator pay under each fee scheme"
          note="Each fee is valued at the close of the epoch that paid it. Charter's line falls when the clawback burns an escrowed fee."
        />
        <ChartContainer
          config={chartConfig}
          className="aspect-auto h-64 w-full"
        >
          <LineChart
            accessibilityLayer
            data={points}
            margin={MARGIN}
            syncId={SYNC_ID}
          >
            <CartesianGrid vertical={false} />
            <XAxis
              dataKey="day"
              tickLine={false}
              axisLine={false}
              tickMargin={8}
            />
            <YAxis
              width={44}
              tickLine={false}
              axisLine={false}
              tickFormatter={formatTick}
            />
            <ChartTooltip
              content={
                <ChartTooltipContent indicator="line" formatter={tooltipRow} />
              }
            />
            <ChartLegend
              content={
                <ChartLegendContent className="flex-wrap gap-x-4 gap-y-1" />
              }
            />
            {PAY_SERIES.map((key) => (
              <Line
                key={key}
                dataKey={key}
                type="linear"
                stroke={`var(--color-${key})`}
                strokeWidth={key === "charter" ? 2.5 : 2}
                dot={{ r: 3, fill: `var(--color-${key})` }}
                activeDot={{ r: 5 }}
                label={endLabel(lastIndex)}
                isAnimationActive={false}
              />
            ))}
          </LineChart>
        </ChartContainer>
      </figure>
    </div>
  )
}

function StrategyData({
  strategy,
  points,
}: {
  strategy: StrategyKey
  points: EpochPoint[]
}) {
  return (
    <Accordion type="single" collapsible>
      <AccordionItem value="data">
        <AccordionTrigger>Show the data behind these charts</AccordionTrigger>
        <AccordionContent>
          <Table>
            <TableCaption>
              {strategyMeta[strategy].name}: values at each epoch close, in USDC
              per {backtest.capitalUsdc.toLocaleString("en-US")} USDC deposited.
            </TableCaption>
            <TableHeader>
              <TableRow>
                <TableHead scope="col">Epoch</TableHead>
                <TableHead scope="col" className="text-right">
                  {chartConfig.lpMinusHodl.label}
                </TableHead>
                {PAY_SERIES.map((key) => (
                  <TableHead key={key} scope="col" className="text-right">
                    {chartConfig[key].label}
                  </TableHead>
                ))}
              </TableRow>
            </TableHeader>
            <TableBody>
              {points.map((point) => (
                <TableRow key={point.day}>
                  <TableHead scope="row">{point.day}</TableHead>
                  <TableCell className="text-right font-mono tabular-nums">
                    {formatUsdc(point.lpMinusHodl)}
                  </TableCell>
                  {PAY_SERIES.map((key) => (
                    <TableCell
                      key={key}
                      className="text-right font-mono tabular-nums"
                    >
                      {formatUsdc(point[key])}
                    </TableCell>
                  ))}
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </AccordionContent>
      </AccordionItem>
    </Accordion>
  )
}

function BacktestChart() {
  return (
    <Tabs defaultValue={strategyKeys[0]} className="gap-4">
      <TabsList aria-label="Model strategy">
        {strategyKeys.map((key) => (
          <TabsTrigger key={key} value={key}>
            {strategyMeta[key].name}
          </TabsTrigger>
        ))}
      </TabsList>
      {strategyKeys.map((key) => {
        const points = epochSeries(key)
        const totals = headline(key)
        return (
          <TabsContent key={key} value={key}>
            <Card>
              <CardHeader>
                <CardTitle>
                  <h3>
                    {strategyMeta[key].name}: {strategyMeta[key].detail}
                  </h3>
                </CardTitle>
                <CardDescription>
                  The LPs ended the week{" "}
                  {formatUsdc(Math.abs(totals.lpMinusHodl))} behind HODL. A 5%
                  cut of gross fees paid {formatUsdc(totals.gross5pct)}, the
                  share-price HWM fee {formatUsdc(totals.shareHwm)}, and
                  Charter, net of clawback, {formatUsdc(totals.charterNet)}.
                  USDC per {backtest.capitalUsdc.toLocaleString("en-US")} USDC
                  deposited.
                </CardDescription>
              </CardHeader>
              <CardContent className="flex flex-col gap-4">
                <StrategyCharts points={points} />
                <StrategyData strategy={key} points={points} />
              </CardContent>
            </Card>
          </TabsContent>
        )
      })}
    </Tabs>
  )
}

export { BacktestChart }
