"use client"

import * as React from "react"
import { Activity, AlertTriangle, Flame, Pause, Play, RotateCcw, ShieldAlert, TrendingDown, TrendingUp, Zap } from "lucide-react"
import { CartesianGrid, ComposedChart, Line, ReferenceLine, XAxis, YAxis } from "recharts"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { ChartContainer, ChartTooltip, type ChartConfig } from "@/components/ui/chart"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { replayDatasets } from "@/generated/backtest"
import type { TierKey } from "@/generated/deployments"

type ReplayWeekKey = keyof typeof replayDatasets

export type SimScenarioId =
  | "toxic-sell"
  | "vol-spike"
  | "mean-revert"
  | "toggle-stale"
  | "toggle-pause"
  | "reset"

export interface ReplayScrubberProps {
  mode: "sim" | "live"
  onSwitchToSim: () => void
  tierKey: TierKey
  ethSkewBps: number
  gammaBps: number
  sigmaBps: number
  baseSpreadBps: number
  oracleLive: boolean
  onAdjustSim: (patch: {
    targetSkewEthRatioBps?: number
    gammaBps?: number
    sigmaBps?: number
    baseSpreadBps?: number
  }) => void
  onTriggerScenario: (scenario: SimScenarioId) => void
}

interface ChartPoint {
  idx: number
  dayLabel: string
  ethPrice: number
  skewbookTierNav: number
  skewbookBalancedNav: number
  passiveModerateNav: number
  passiveNarrowNav: number
  hodlNav: number
  avgSigmaBps: number
  endSkewBps: number
  discountFills: number
  cumRecentresModerate: number
  cumRecentresNarrow: number
  tierFeesUsd: number
}

const CHART_CONFIG: ChartConfig = {
  skewbookTierNav: {
    label: "SkewBook Active Tier",
    color: "var(--chart-1)",
  },
  passiveModerateNav: {
    label: "Passive v3 ±5%",
    color: "var(--chart-3)",
  },
  passiveNarrowNav: {
    label: "Passive v3 ±1% (Churn)",
    color: "var(--destructive)",
  },
  hodlNav: {
    label: "HODL Benchmark",
    color: "var(--muted-foreground)",
  },
}

const STRATEGY_KEY_BY_TIER: Record<TierKey, "skewbook_safe" | "skewbook_balanced" | "skewbook_aggressive"> = {
  safe: "skewbook_safe",
  balanced: "skewbook_balanced",
  aggressive: "skewbook_aggressive",
}

const TIER_SHORT_NAME: Record<TierKey, string> = {
  safe: "Safe",
  balanced: "Balanced",
  aggressive: "Aggressive",
}

function formatUsdc(val: number): string {
  return `$${val.toFixed(2)}`
}

function formatBpsSigned(bps: number): string {
  return `${bps > 0 ? "+" : ""}${bps} bps`
}

function buildReplayPoints(
  week: ReplayWeekKey,
  stratKey: "skewbook_safe" | "skewbook_balanced" | "skewbook_aggressive"
): ChartPoint[] {
  const ds = replayDatasets[week]
  const tierRows = ds.strategies[stratKey]
  const balRows = ds.strategies.skewbook_balanced
  const modRows = ds.strategies.passive_moderate
  const narRows = ds.strategies.passive_narrow
  const capital = ds.dataset.capitalUsdc

  const result: ChartPoint[] = [
    {
      idx: 0,
      dayLabel: "Start",
      ethPrice: Number(tierRows[0]?.openPrice ?? 2000),
      skewbookTierNav: capital,
      skewbookBalancedNav: capital,
      passiveModerateNav: capital,
      passiveNarrowNav: capital,
      hodlNav: capital,
      avgSigmaBps: tierRows[0]?.avgSigmaBps ?? 150,
      endSkewBps: 0,
      discountFills: 0,
      cumRecentresModerate: 0,
      cumRecentresNarrow: 0,
      tierFeesUsd: 0,
    },
  ]

  let modRecentres = 0
  let narRecentres = 0
  let tierDiscount = 0
  let tierFees = 0

  for (let idx = 0; idx < tierRows.length; idx += 1) {
    const row = tierRows[idx]
    const mRow = modRows[idx]
    const nRow = narRows[idx]
    const bRow = balRows[idx]
    modRecentres += mRow?.recentres ?? 0
    narRecentres += nRow?.recentres ?? 0
    tierDiscount += row.discountFills
    tierFees += Number(row.feesValue) / 1e6

    result.push({
      idx: idx + 1,
      dayLabel: `D${idx + 1}`,
      ethPrice: Number(row.closePrice),
      skewbookTierNav: Number(row.nav) / 1e6,
      skewbookBalancedNav: Number(bRow.nav) / 1e6,
      passiveModerateNav: Number(mRow.nav) / 1e6,
      passiveNarrowNav: Number(nRow.nav) / 1e6,
      hodlNav: Number(row.hodlValue) / 1e6,
      avgSigmaBps: row.avgSigmaBps,
      endSkewBps: row.endSkewBps,
      discountFills: tierDiscount,
      cumRecentresModerate: modRecentres,
      cumRecentresNarrow: narRecentres,
      tierFeesUsd: tierFees,
    })
  }

  return result
}

export function ReplayScrubber({
  mode,
  onSwitchToSim,
  tierKey,
  ethSkewBps,
  gammaBps,
  sigmaBps,
  baseSpreadBps,
  oracleLive,
  onAdjustSim,
  onTriggerScenario,
}: ReplayScrubberProps) {
  const [subTab, setSubTab] = React.useState<"replay" | "lab">("replay")
  const [week, setWeek] = React.useState<ReplayWeekKey>("falling")
  const [epochIdx, setEpochIdx] = React.useState<number>(7)
  const [isPlaying, setIsPlaying] = React.useState<boolean>(false)

  const ds = replayDatasets[week]
  const stratKey = STRATEGY_KEY_BY_TIER[tierKey]

  const points: ChartPoint[] = React.useMemo(
    () => buildReplayPoints(week, stratKey),
    [week, stratKey]
  )

  const clampedIdx = Math.min(epochIdx, Math.max(0, points.length - 1))
  const activePoint = points[clampedIdx] ?? points[0]
  const yBounds = React.useMemo(() => {
    const vals = points.flatMap((p) => [
      p.skewbookTierNav,
      p.passiveModerateNav,
      p.passiveNarrowNav,
      p.hodlNav,
    ])
    const min = Math.floor((Math.min(...vals) - 12) / 10) * 10
    const max = Math.ceil((Math.max(...vals) + 12) / 10) * 10
    return [min, max] as [number, number]
  }, [points])

  React.useEffect(() => {
    if (!isPlaying) return
    const timer = window.setInterval(() => {
      setEpochIdx((prev) => {
        if (prev >= points.length - 1) {
          setIsPlaying(false)
          return prev
        }
        return prev + 1
      })
    }, 850)
    return () => window.clearInterval(timer)
  }, [isPlaying, points.length])

  const handleTogglePlay = () => {
    if (isPlaying) {
      setIsPlaying(false)
      return
    }
    if (clampedIdx >= points.length - 1) {
      setEpochIdx(0)
    }
    setIsPlaying(true)
  }

  const handleWeekChange = (nextWeek: ReplayWeekKey) => {
    setIsPlaying(false)
    setWeek(nextWeek)
    setEpochIdx(replayDatasets[nextWeek].strategies.skewbook_balanced.length)
  }

  const tierSummary = ds.summary[stratKey]
  const modSummary = ds.summary.passive_moderate
  const narSummary = ds.summary.passive_narrow
  const vsModerateUsd = Number(tierSummary.finalNavUsdc) - Number(modSummary.finalNavUsdc)
  const vsNarrowUsd = Number(tierSummary.finalNavUsdc) - Number(narSummary.finalNavUsdc)
  const vsModerateBps = tierSummary.vsHodlBps - modSummary.vsHodlBps
  const vsNarrowBps = tierSummary.vsHodlBps - narSummary.vsHodlBps
  const totalSwapsBothWeeks =
    replayDatasets.falling.dataset.rows + replayDatasets.rising.dataset.rows

  return (
    <section
      aria-label="Backtest replay and simulator stress lab"
      className="rounded-xl border border-border/80 bg-card/85 p-3.5 shadow-sm backdrop-blur-sm"
    >
      <Tabs
        value={subTab}
        onValueChange={(v) => setSubTab(v as "replay" | "lab")}
        className="gap-3"
      >
        <div className="flex flex-wrap items-center justify-between gap-2">
          <TabsList className="h-8 bg-muted/70">
            <TabsTrigger value="replay" className="px-2.5 text-xs font-medium">
              <Activity className="size-3.5 text-emerald-400" />
              <span>{totalSwapsBothWeeks.toLocaleString()}-Swap Unichain Replay</span>
            </TabsTrigger>
            <TabsTrigger value="lab" className="px-2.5 text-xs font-medium">
              <Flame className="size-3.5 text-amber-400" />
              <span>Stress &amp; Curve Sliders</span>
            </TabsTrigger>
          </TabsList>

          {subTab === "replay" ? (
            <div className="flex flex-wrap items-center gap-1.5">
              <Button
                type="button"
                size="sm"
                variant={week === "falling" ? "default" : "outline"}
                onClick={() => handleWeekChange("falling")}
                className="h-7 px-2.5 text-[11px]"
              >
                <TrendingDown className="mr-1 size-3" />
                Nov 10–17 Selloff ({replayDatasets.falling.dataset.rows.toLocaleString()})
              </Button>
              <Button
                type="button"
                size="sm"
                variant={week === "rising" ? "default" : "outline"}
                onClick={() => handleWeekChange("rising")}
                className="h-7 px-2.5 text-[11px]"
              >
                <TrendingUp className="mr-1 size-3" />
                Nov 21–28 Rally ({replayDatasets.rising.dataset.rows.toLocaleString()})
              </Button>
            </div>
          ) : (
            <Badge variant="outline" className="font-mono text-[10px] uppercase tracking-wide">
              {mode === "sim" ? "Live Instant Math Feedback" : "Read-Only in Sepolia Mode"}
            </Badge>
          )}
        </div>

        <TabsContent value="replay" className="mt-0 space-y-3">
          {/* Chart Legend */}
          <div className="flex flex-wrap items-center justify-between gap-2 text-[11px] text-muted-foreground">
            <div className="flex flex-wrap items-center gap-3">
              <span className="inline-flex items-center gap-1.5 font-medium text-foreground">
                <span className="h-2 w-2 rounded-full bg-[var(--chart-1)]" />
                SkewBook {TIER_SHORT_NAME[tierKey]}
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span className="h-0.5 w-3 bg-[var(--chart-3)]" />
                Passive v3 (±5% 1x/day)
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span className="h-0.5 w-3 border-b border-dotted border-destructive" />
                Passive v3 (±1% churn)
              </span>
              <span className="inline-flex items-center gap-1.5">
                <span className="h-0.5 w-3 border-b border-dashed border-muted-foreground" />
                50/50 HODL
              </span>
            </div>
            <span className="font-mono text-[10px] text-muted-foreground/80">
              Pool {ds.dataset.poolId.slice(0, 10)}… · Blocks{" "}
              {ds.dataset.fromBlock.toLocaleString()}–{ds.dataset.toBlock.toLocaleString()}
            </span>
          </div>

          {/* Synchronized Recharts Curve */}
          <ChartContainer
            config={CHART_CONFIG}
            initialDimension={{ width: 640, height: 210 }}
            className="h-[210px] w-full aspect-auto"
          >
            <ComposedChart data={points} margin={{ top: 8, right: 10, left: 0, bottom: 2 }}>
              <CartesianGrid strokeDasharray="3 3" vertical={false} stroke="var(--border)" opacity={0.45} />
              <XAxis
                dataKey="dayLabel"
                tickLine={false}
                axisLine={false}
                tickMargin={6}
                fontSize={11}
              />
              <YAxis
                domain={yBounds}
                tickLine={false}
                axisLine={false}
                width={52}
                fontSize={11}
                tickFormatter={(v: number) => `$${v.toFixed(0)}`}
              />
              <ReferenceLine
                x={activePoint.dayLabel}
                stroke="var(--primary)"
                strokeWidth={1.5}
                strokeDasharray="3 3"
              />
              <ChartTooltip
                content={({ active, payload }) => {
                  if (!active || !payload?.length) return null
                  const row = payload[0]?.payload as ChartPoint | undefined
                  if (!row) return null
                  return (
                    <div className="rounded-lg border border-border bg-popover/95 px-2.5 py-2 text-[11px] shadow-md">
                      <div className="mb-1 flex items-center justify-between gap-4 font-mono font-medium">
                        <span>{row.dayLabel}</span>
                        <span className="text-muted-foreground">ETH ${row.ethPrice.toFixed(2)}</span>
                      </div>
                      <div className="space-y-0.5 font-mono tabular-nums">
                        <div className="flex justify-between gap-4 text-emerald-400">
                          <span>SkewBook {TIER_SHORT_NAME[tierKey]}</span>
                          <span>{formatUsdc(row.skewbookTierNav)}</span>
                        </div>
                        <div className="flex justify-between gap-4 text-amber-400">
                          <span>Passive ±5%</span>
                          <span>{formatUsdc(row.passiveModerateNav)}</span>
                        </div>
                        <div className="flex justify-between gap-4 text-destructive">
                          <span>Passive ±1%</span>
                          <span>{formatUsdc(row.passiveNarrowNav)}</span>
                        </div>
                        <div className="flex justify-between gap-4 text-muted-foreground">
                          <span>HODL</span>
                          <span>{formatUsdc(row.hodlNav)}</span>
                        </div>
                      </div>
                    </div>
                  )
                }}
              />
              <Line
                type="monotone"
                dataKey="hodlNav"
                stroke="var(--muted-foreground)"
                strokeWidth={1.3}
                strokeDasharray="4 4"
                dot={false}
                isAnimationActive={false}
              />
              <Line
                type="monotone"
                dataKey="passiveNarrowNav"
                stroke="var(--destructive)"
                strokeWidth={1.6}
                strokeDasharray="2 3"
                dot={false}
                isAnimationActive={false}
              />
              <Line
                type="monotone"
                dataKey="passiveModerateNav"
                stroke="var(--chart-3)"
                strokeWidth={1.8}
                strokeDasharray="5 3"
                dot={false}
                isAnimationActive={false}
              />
              <Line
                type="monotone"
                dataKey="skewbookTierNav"
                stroke="var(--chart-1)"
                strokeWidth={2.4}
                dot={{ r: 2.5, fill: "var(--chart-1)" }}
                activeDot={{ r: 4.5 }}
                isAnimationActive={false}
              />
            </ComposedChart>
          </ChartContainer>

          {/* Interactive Epoch Scrubber */}
          <div className="flex flex-wrap items-center gap-3 rounded-lg border border-border/60 bg-background/50 px-3 py-2">
            <Button
              type="button"
              size="sm"
              variant="outline"
              onClick={handleTogglePlay}
              className="h-7 w-20 px-2 text-[11px]"
            >
              {isPlaying ? (
                <>
                  <Pause className="mr-1 size-3" /> Pause
                </>
              ) : (
                <>
                  <Play className="mr-1 size-3" /> Replay
                </>
              )}
            </Button>

            <div className="flex min-w-[160px] flex-1 items-center gap-2.5">
              <input
                type="range"
                aria-label="Replay day scrubber"
                min={0}
                max={Math.max(0, points.length - 1)}
                step={1}
                value={clampedIdx}
                onChange={(e) => {
                  setIsPlaying(false)
                  setEpochIdx(Number(e.target.value))
                }}
                className="h-1.5 flex-1 cursor-pointer accent-primary"
              />
              <span className="w-12 text-right font-mono text-xs font-semibold tabular-nums">
                {activePoint.dayLabel}
              </span>
            </div>

            <div className="flex flex-wrap items-center gap-3 font-mono text-[11px] tabular-nums">
              <span className="text-muted-foreground">
                ETH <strong className="text-foreground">${activePoint.ethPrice.toFixed(0)}</strong>
              </span>
              <span className="text-emerald-400">
                SkewBook <strong>{formatUsdc(activePoint.skewbookTierNav)}</strong>
              </span>
              <span className="text-amber-400">
                v3 ±5% <strong>{formatUsdc(activePoint.passiveModerateNav)}</strong>
              </span>
              <span className="text-muted-foreground">
                σ <strong>{activePoint.avgSigmaBps}</strong> bps
              </span>
              <span className="text-muted-foreground">
                Recentres <strong>0</strong> vs {activePoint.cumRecentresNarrow}
              </span>
            </div>
          </div>

          {/* 4-Tile Full-Week Evidence Summary (zero hardcoded strings) */}
          <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
            <div className="rounded-lg border border-border/60 bg-background/40 px-2.5 py-2">
              <div className="text-[10px] uppercase tracking-wide text-muted-foreground">
                vs Passive ±5%
              </div>
              <div className="mt-0.5 font-mono text-sm font-semibold text-emerald-400 tabular-nums">
                {vsModerateUsd >= 0 ? "+" : ""}
                ${vsModerateUsd.toFixed(2)} ({formatBpsSigned(vsModerateBps)})
              </div>
            </div>
            <div className="rounded-lg border border-border/60 bg-background/40 px-2.5 py-2">
              <div className="text-[10px] uppercase tracking-wide text-muted-foreground">
                vs Passive ±1%
              </div>
              <div className="mt-0.5 font-mono text-sm font-semibold text-emerald-400 tabular-nums">
                {vsNarrowUsd >= 0 ? "+" : ""}
                ${vsNarrowUsd.toFixed(2)} ({formatBpsSigned(vsNarrowBps)})
              </div>
            </div>
            <div className="rounded-lg border border-border/60 bg-background/40 px-2.5 py-2">
              <div className="text-[10px] uppercase tracking-wide text-muted-foreground">
                Rebalance Churn
              </div>
              <div className="mt-0.5 font-mono text-sm font-semibold text-foreground tabular-nums">
                {tierSummary.totalRecentres} vs {narSummary.totalRecentres} exits
              </div>
            </div>
            <div className="rounded-lg border border-border/60 bg-background/40 px-2.5 py-2">
              <div className="text-[10px] uppercase tracking-wide text-muted-foreground">
                Discount Fills
              </div>
              <div className="mt-0.5 font-mono text-sm font-semibold text-foreground tabular-nums">
                {tierSummary.totalDiscountFills} fills · {formatUsdc(Number(tierSummary.totalFeesUsdc))}
              </div>
            </div>
          </div>
        </TabsContent>

        <TabsContent value="lab" className="mt-0 space-y-3">
          {mode === "live" && (
            <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-amber-500/35 bg-amber-500/10 px-3 py-2 text-xs">
              <span className="flex items-center gap-2 text-amber-200">
                <AlertTriangle className="size-4 shrink-0 text-amber-400" />
                Live Unichain Sepolia reserves and σ come from on-chain state. Switch to Sim Sandbox
                to drag q / γ / σ sliders or trigger synthetic stress waves.
              </span>
              <Button type="button" size="sm" variant="secondary" onClick={onSwitchToSim}>
                Open Sim Sandbox
              </Button>
            </div>
          )}

          <div className="grid gap-3 md:grid-cols-3">
            {/* Inventory Skew q slider */}
            <div className="rounded-lg border border-border/60 bg-background/45 p-3">
              <div className="mb-1.5 flex items-center justify-between text-xs">
                <span className="font-medium text-foreground">Inventory Skew (q)</span>
                <span className="font-mono font-semibold text-primary tabular-nums">
                  {ethSkewBps >= 0 ? "+" : ""}
                  {(ethSkewBps / 100).toFixed(1)}% ETH
                </span>
              </div>
              <input
                type="range"
                aria-label="Simulated ETH inventory skew"
                disabled={mode !== "sim"}
                min={-7500}
                max={7500}
                step={250}
                value={Math.max(-7500, Math.min(7500, ethSkewBps))}
                onChange={(e) => onAdjustSim({ targetSkewEthRatioBps: Number(e.target.value) })}
                className="w-full cursor-pointer accent-primary disabled:opacity-45"
              />
              <p className="mt-1 text-[11px] text-muted-foreground">
                Positive q shifts reservation price below mid s so takers rebalance ETH back toward 50/50.
              </p>
            </div>

            {/* Risk aversion gamma slider */}
            <div className="rounded-lg border border-border/60 bg-background/45 p-3">
              <div className="mb-1.5 flex items-center justify-between text-xs">
                <span className="font-medium text-foreground">Risk Aversion (γ)</span>
                <span className="font-mono font-semibold text-primary tabular-nums">
                  {(gammaBps / 10_000).toFixed(2)}
                </span>
              </div>
              <input
                type="range"
                aria-label="Simulated gamma risk aversion"
                disabled={mode !== "sim"}
                min={2000}
                max={18000}
                step={500}
                value={Math.max(2000, Math.min(18000, gammaBps))}
                onChange={(e) => onAdjustSim({ gammaBps: Number(e.target.value) })}
                className="w-full cursor-pointer accent-primary disabled:opacity-45"
              />
              <p className="mt-1 text-[11px] text-muted-foreground">
                Higher γ steepens inventory skew sensitivity r = s − ½γqσ² and widens crisis spreads.
              </p>
            </div>

            {/* Volatility sigma slider */}
            <div className="rounded-lg border border-border/60 bg-background/45 p-3">
              <div className="mb-1.5 flex items-center justify-between text-xs">
                <span className="font-medium text-foreground">EWMA Vol (σ)</span>
                <span className="font-mono font-semibold text-primary tabular-nums">
                  {sigmaBps} bps · base {baseSpreadBps} bps
                </span>
              </div>
              <input
                type="range"
                aria-label="Simulated volatility sigma"
                disabled={mode !== "sim"}
                min={60}
                max={750}
                step={10}
                value={Math.max(60, Math.min(750, sigmaBps))}
                onChange={(e) => onAdjustSim({ sigmaBps: Number(e.target.value) })}
                className="w-full cursor-pointer accent-primary disabled:opacity-45"
              />
              <p className="mt-1 text-[11px] text-muted-foreground">
                Expands quadratic vol spread term ½κσ² and shifts quotes away from toxic flow.
              </p>
            </div>
          </div>

          {/* 1-click stress scenario wave triggers */}
          <div className="flex flex-wrap items-center gap-2 rounded-lg border border-border/60 bg-background/45 p-2.5">
            <span className="mr-1 text-[11px] font-medium text-muted-foreground">Stress triggers:</span>
            <Button
              type="button"
              size="sm"
              variant="outline"
              disabled={mode !== "sim"}
              onClick={() => onTriggerScenario("toxic-sell")}
              className="h-7 px-2.5 text-[11px]"
            >
              <TrendingDown className="mr-1 size-3 text-rose-400" />
              Toxic Sell Wave (3×2 ETH)
            </Button>
            <Button
              type="button"
              size="sm"
              variant="outline"
              disabled={mode !== "sim"}
              onClick={() => onTriggerScenario("vol-spike")}
              className="h-7 px-2.5 text-[11px]"
            >
              <Zap className="mr-1 size-3 text-amber-400" />
              Flash Vol Shock (-4%)
            </Button>
            <Button
              type="button"
              size="sm"
              variant="outline"
              disabled={mode !== "sim"}
              onClick={() => onTriggerScenario("mean-revert")}
              className="h-7 px-2.5 text-[11px]"
            >
              <TrendingUp className="mr-1 size-3 text-emerald-400" />
              Capture Taker Discount
            </Button>
            <Button
              type="button"
              size="sm"
              variant={oracleLive ? "outline" : "secondary"}
              disabled={mode !== "sim"}
              onClick={() => onTriggerScenario("toggle-stale")}
              className="h-7 px-2.5 text-[11px]"
            >
              <ShieldAlert className="mr-1 size-3 text-sky-400" />
              {oracleLive ? "Simulate Stale Pyth" : "Restore Live Pyth"}
            </Button>
            <Button
              type="button"
              size="sm"
              variant="ghost"
              disabled={mode !== "sim"}
              onClick={() => onTriggerScenario("reset")}
              className="ml-auto h-7 px-2.5 text-[11px]"
            >
              <RotateCcw className="mr-1 size-3" />
              Reset 50/50
            </Button>
          </div>
        </TabsContent>
      </Tabs>
    </section>
  )
}
