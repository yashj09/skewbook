"use client"

import type { Address } from "viem"
import { Bar, BarChart, CartesianGrid, Cell, ReferenceLine, XAxis, YAxis } from "recharts"
import { useReadContract, useReadContracts } from "wagmi"

import { Badge } from "@/components/ui/badge"
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card"
import {
  ChartContainer,
  ChartTooltip,
  type ChartConfig,
} from "@/components/ui/chart"
import {
  Empty,
  EmptyDescription,
  EmptyHeader,
  EmptyTitle,
} from "@/components/ui/empty"
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table"
import { charterAbi } from "@/generated/abis"
import { addressUrl, chain } from "@/lib/chain"
import {
  buildTrackRecordSummary,
  formatBps,
  formatSignedTokenAmount,
  formatTokenAmount,
  formatWadRatio,
  shortAddress,
  ZERO,
  type TrackRecordRow,
} from "@/lib/track-record"

const chartConfig = {
  alphaNumber: {
    label: "Cumulative alpha",
    color: "var(--chart-3)",
  },
} satisfies ChartConfig

function axisTick(value: number): string {
  if (Math.abs(value) < 1e-6) return "0"
  return Math.abs(value) < 1 ? value.toFixed(2) : value.toFixed(1)
}

function alphaToneClass(value: bigint): string {
  if (value > ZERO) return "text-emerald-600 dark:text-emerald-400"
  if (value < ZERO) return "text-destructive"
  return ""
}

function EscrowStatusBadge({ row }: { row: TrackRecordRow }) {
  switch (row.escrow.kind) {
    case "none":
      return <Badge variant="outline">No fee</Badge>
    case "escrowed":
      return (
        <Badge
          variant="secondary"
          title={`${formatTokenAmount(row.escrow.shares)} escrowed shares`}
        >
          Vests ep. #{row.escrow.vestsAt}
        </Badge>
      )
    case "cleared":
      return <Badge variant="outline">Cleared</Badge>
    case "unknown":
      return <Badge variant="outline">Settled</Badge>
  }
}

function AlphaTooltip({
  active,
  payload,
}: {
  active?: boolean
  payload?: ReadonlyArray<{ payload?: TrackRecordRow }>
}) {
  const row = active ? payload?.[0]?.payload : undefined
  if (!row) return null

  return (
    <div className="grid min-w-44 gap-1.5 rounded-lg border border-border/50 bg-background px-3 py-2 text-xs shadow-xl">
      <div className="font-medium">Epoch #{row.epochIndex}</div>
      <div className="grid gap-1 tabular-nums">
        <div className="flex items-center justify-between gap-4">
          <span className="text-muted-foreground">Cumulative alpha</span>
          <span className="font-mono font-medium">
            {formatSignedTokenAmount(row.alpha)}
          </span>
        </div>
        <div className="flex items-center justify-between gap-4">
          <span className="text-muted-foreground">Ratio Δ</span>
          <span className="font-mono">{formatBps(row.ratioDeltaBps)}</span>
        </div>
        <div className="flex items-center justify-between gap-4">
          <span className="text-muted-foreground">Swap fees</span>
          <span className="font-mono">{formatTokenAmount(row.fees)}</span>
        </div>
        <div className="flex items-center justify-between gap-4">
          <span className="text-muted-foreground">Drawdown</span>
          <span className="font-mono">{formatBps(row.drawdownBps, false, 0)}</span>
        </div>
        <div className="flex items-center justify-between gap-4">
          <span className="text-muted-foreground">Fee paid</span>
          <span className="font-mono">{formatTokenAmount(row.feePaid)}</span>
        </div>
      </div>
    </div>
  )
}

export function TrackRecord({ address }: { address: Address }) {
  const contract = {
    address,
    abi: charterAbi,
    chainId: chain.id,
  } as const

  const vaultReads = useReadContracts({
    contracts: [
      { ...contract, functionName: "epoch" },
      { ...contract, functionName: "aumCap" },
      { ...contract, functionName: "tenure" },
      { ...contract, functionName: "escrow" },
    ],
    query: { refetchInterval: 15_000 },
  })

  const epochData = vaultReads.data?.[0]?.result
  const aumCapData = vaultReads.data?.[1]?.result
  const tenureData = vaultReads.data?.[2]?.result
  const escrowData = vaultReads.data?.[3]?.result

  const curator = epochData?.curator
  const recordsRead = useReadContract({
    ...contract,
    functionName: "trackRecord",
    args: curator ? [curator] : undefined,
    query: {
      enabled: Boolean(curator),
      refetchInterval: 15_000,
    },
  })

  if (vaultReads.isError || recordsRead.isError) {
    return (
      <section aria-labelledby="curator-track-record-heading" className="space-y-3">
        <h2 id="curator-track-record-heading" className="font-heading text-lg font-medium">
          Curator track record
        </h2>
        <Card size="sm">
          <CardContent className="text-muted-foreground">
            Unable to read curator track record from RPC right now.
          </CardContent>
        </Card>
      </section>
    )
  }

  if (
    !epochData ||
    aumCapData === undefined ||
    !recordsRead.data ||
    vaultReads.isPending ||
    recordsRead.isPending
  ) {
    return (
      <section aria-labelledby="curator-track-record-heading" className="space-y-3">
        <h2 id="curator-track-record-heading" className="font-heading text-lg font-medium">
          Curator track record
        </h2>
        <Card size="sm">
          <CardContent className="text-muted-foreground">
            Loading on-chain track record…
          </CardContent>
        </Card>
      </section>
    )
  }

  const summary = buildTrackRecordSummary({
    curator: epochData.curator,
    currentEpochIndex: epochData.index,
    aumCap: aumCapData,
    pay: epochData.pay,
    tenure: tenureData,
    escrow: escrowData ?? [],
    records: recordsRead.data,
  })

  const perfFeePct = Number((epochData.pay.perfFeeBps / 100).toFixed(2))

  return (
    <section aria-labelledby="curator-track-record-heading" className="space-y-4">
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <div>
          <h2 id="curator-track-record-heading" className="font-heading text-lg font-medium">
            Curator track record
          </h2>
          <p className="text-sm text-muted-foreground">
            Curator{" "}
            <a
              href={addressUrl(summary.curator)}
              target="_blank"
              rel="noreferrer"
              className="font-mono underline underline-offset-4 hover:text-foreground"
            >
              {shortAddress(summary.curator)}
            </a>{" "}
            · {perfFeePct}% performance fee · {epochData.pay.vestEpochs}-epoch escrow
          </p>
        </div>
        <Badge variant="outline" className="tabular-nums">
          {summary.positiveEpochs} positive {summary.positiveEpochs === 1 ? "epoch" : "epochs"}
        </Badge>
      </div>

      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Card size="sm">
          <CardHeader>
            <CardDescription>AUM cap</CardDescription>
            <CardTitle className="font-mono text-lg tabular-nums">
              {formatTokenAmount(summary.aumCap)}
            </CardTitle>
          </CardHeader>
          <CardContent className="text-xs text-muted-foreground tabular-nums">
            {epochData.pay.aumCapStep > ZERO
              ? `Base ${formatTokenAmount(epochData.pay.aumCapBase)} + ${formatTokenAmount(epochData.pay.aumCapStep)}/pos epoch`
              : "Fixed deposit cap"}
          </CardContent>
        </Card>

        <Card size="sm">
          <CardHeader>
            <CardDescription>Relative HWM</CardDescription>
            <CardTitle className="font-mono text-lg tabular-nums">
              {formatWadRatio(summary.relativeHighWaterMark)}
            </CardTitle>
          </CardHeader>
          <CardContent className="text-xs text-muted-foreground tabular-nums">
            Open ratio {formatWadRatio(summary.ratioAtOpen)}
          </CardContent>
        </Card>

        <Card size="sm">
          <CardHeader>
            <CardDescription>Cumulative alpha</CardDescription>
            <CardTitle
              className={`font-mono text-lg tabular-nums ${alphaToneClass(summary.cumulativeAlpha)}`}
            >
              {formatSignedTokenAmount(summary.cumulativeAlpha)}
            </CardTitle>
          </CardHeader>
          <CardContent className="text-xs text-muted-foreground tabular-nums">
            NAV − HODL across {summary.settledCount} settled{" "}
            {summary.settledCount === 1 ? "epoch" : "epochs"}
          </CardContent>
        </Card>

        <Card size="sm">
          <CardHeader>
            <CardDescription>Escrowed fee shares</CardDescription>
            <CardTitle className="font-mono text-lg tabular-nums">
              {formatTokenAmount(summary.escrowedShares)}
            </CardTitle>
          </CardHeader>
          <CardContent className="text-xs text-muted-foreground tabular-nums">
            {summary.escrowedShares > ZERO && summary.nextVestEpoch !== null
              ? `Next vest at epoch #${summary.nextVestEpoch}`
              : "No live tranches in escrow"}
          </CardContent>
        </Card>
      </div>

      {summary.rows.length === 0 ? (
        <Card>
          <CardContent>
            <Empty>
              <EmptyHeader>
                <EmptyTitle>No settled epochs yet</EmptyTitle>
                <EmptyDescription>
                  Vault is in epoch #{summary.currentEpochIndex}. On-chain alpha,
                  ratio change, drawdown, and escrowed fee tranches appear once the
                  first epoch settles.
                </EmptyDescription>
              </EmptyHeader>
            </Empty>
          </CardContent>
        </Card>
      ) : (
        <>
          <Card>
            <CardHeader>
              <CardTitle>Cumulative alpha by epoch</CardTitle>
              <CardDescription>
                End-of-epoch NAV minus HODL basket across settled epochs
              </CardDescription>
            </CardHeader>
            <CardContent>
              <ChartContainer config={chartConfig} className="h-56 w-full">
                <BarChart
                  accessibilityLayer
                  data={[...summary.rows]}
                  margin={{ top: 8, right: 12, bottom: 0, left: 4 }}
                >
                  <CartesianGrid vertical={false} />
                  <XAxis dataKey="label" tickLine={false} axisLine={false} />
                  <YAxis
                    width={56}
                    tickLine={false}
                    axisLine={false}
                    tickFormatter={axisTick}
                  />
                  <ReferenceLine y={0} stroke="var(--border)" />
                  <ChartTooltip content={<AlphaTooltip />} />
                  <Bar dataKey="alphaNumber" radius={[4, 4, 0, 0]} maxBarSize={56}>
                    {summary.rows.map((row) => (
                      <Cell
                        key={row.epochIndex}
                        fill={
                          row.alphaNumber >= 0
                            ? "var(--chart-3)"
                            : "var(--destructive)"
                        }
                      />
                    ))}
                  </Bar>
                </BarChart>
              </ChartContainer>
            </CardContent>
          </Card>

          <Card>
            <CardHeader>
              <CardTitle>Settled epochs</CardTitle>
              <CardDescription>
                Fees minted at new ratio highs remain in escrow for{" "}
                {epochData.pay.vestEpochs} settlements and burn pro-rata if alpha
                is given back.
              </CardDescription>
            </CardHeader>
            <CardContent>
              <Table>
                <TableHeader>
                  <TableRow>
                    <TableHead>Epoch</TableHead>
                    <TableHead className="text-right">Swap fees</TableHead>
                    <TableHead className="text-right">Cum. alpha</TableHead>
                    <TableHead className="text-right">Ratio Δ</TableHead>
                    <TableHead className="text-right">Drawdown</TableHead>
                    <TableHead className="text-right">Fee paid</TableHead>
                    <TableHead className="text-right">Escrow</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {summary.rows.map((row) => (
                    <TableRow key={row.epochIndex}>
                      <TableCell className="font-mono font-medium tabular-nums">
                        #{row.epochIndex}
                      </TableCell>
                      <TableCell className="text-right font-mono tabular-nums">
                        {formatTokenAmount(row.fees)}
                      </TableCell>
                      <TableCell
                        className={`text-right font-mono tabular-nums ${alphaToneClass(row.alpha)}`}
                      >
                        {formatSignedTokenAmount(row.alpha)}
                      </TableCell>
                      <TableCell
                        className={`text-right font-mono tabular-nums ${alphaToneClass(row.ratioChange)}`}
                      >
                        {formatBps(row.ratioDeltaBps)}
                      </TableCell>
                      <TableCell className="text-right font-mono tabular-nums text-muted-foreground">
                        {formatBps(row.drawdownBps, false, 0)}
                      </TableCell>
                      <TableCell className="text-right font-mono tabular-nums">
                        {formatTokenAmount(row.feePaid)}
                      </TableCell>
                      <TableCell className="text-right">
                        <EscrowStatusBadge row={row} />
                      </TableCell>
                    </TableRow>
                  ))}
                </TableBody>
              </Table>
            </CardContent>
          </Card>
        </>
      )}
    </section>
  )
}
