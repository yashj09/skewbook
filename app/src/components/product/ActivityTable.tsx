"use client"

import { ExternalLinkIcon, HistoryIcon } from "lucide-react"
import Link from "next/link"
import { toast } from "sonner"

import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Empty, EmptyContent, EmptyDescription, EmptyHeader, EmptyMedia, EmptyTitle } from "@/components/ui/empty"
import { Skeleton } from "@/components/ui/skeleton"
import { Spinner } from "@/components/ui/spinner"
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table"
import { buildActivityRows, type ActivityRow } from "@/lib/activity"
import { ACTION_TOAST_ID, TAPE_LOOKBACK_BLOCKS, useDesk } from "@/lib/desk-state"
import { plainChainError } from "@/lib/testnet"

/** Unichain Sepolia makes about one block a second. */
function aboutHours(blocks: bigint): string {
  const hours = Number(blocks) / 3600
  return hours < 1.5 ? "about an hour" : `about ${Math.round(hours)} hours`
}

function TxLink({ row }: { row: ActivityRow }) {
  if (!row.href) return <span className="text-muted-foreground">Demo</span>
  return (
    <a
      href={row.href}
      target="_blank"
      rel="noreferrer"
      className="inline-flex items-center gap-1.5 rounded-sm text-foreground underline-offset-4 hover:text-primary hover:underline"
      aria-label={`View block ${row.block.toLocaleString("en-US")} transaction on Uniscan`}
    >
      Uniscan
      <ExternalLinkIcon aria-hidden className="size-3.5" />
    </a>
  )
}

function Rows({ rows }: { rows: ActivityRow[] }) {
  return (
    <>
      <Table className="text-sm max-md:hidden">
        <TableHeader>
          <TableRow className="hover:bg-transparent">
            <TableHead className="text-muted-foreground">Kind</TableHead>
            <TableHead className="text-muted-foreground">Pool</TableHead>
            <TableHead className="text-muted-foreground">What happened</TableHead>
            <TableHead className="text-right text-muted-foreground">Block</TableHead>
            <TableHead className="text-right text-muted-foreground">Link</TableHead>
          </TableRow>
        </TableHeader>
        <TableBody>
          {rows.map((row) => (
            <TableRow key={row.id} className="hover:bg-transparent">
              <TableCell>
                <Badge variant="outline">{row.kind}</Badge>
              </TableCell>
              <TableCell>{row.pool}</TableCell>
              <TableCell className="whitespace-normal">{row.summary}</TableCell>
              <TableCell className="text-right tabular-nums">{row.block.toLocaleString("en-US")}</TableCell>
              <TableCell className="text-right">
                <TxLink row={row} />
              </TableCell>
            </TableRow>
          ))}
        </TableBody>
      </Table>
      <ul className="flex flex-col divide-y divide-border border-y md:hidden">
        {rows.map((row) => (
          <li key={row.id} className="flex flex-col gap-2 py-4">
            <span className="flex items-center justify-between gap-3 text-sm">
              <span className="flex items-center gap-2">
                <Badge variant="outline">{row.kind}</Badge>
                {row.pool}
              </span>
              <TxLink row={row} />
            </span>
            <span className="text-sm text-pretty">{row.summary}</span>
            <span className="text-xs text-muted-foreground tabular-nums">
              Block {row.block.toLocaleString("en-US")}
            </span>
          </li>
        ))}
      </ul>
    </>
  )
}

/** Demo executions, or the pools' on-chain events, newest first. */
export function ActivityTable() {
  const { mode, sim, live } = useDesk()

  if (mode === "demo") {
    const rows = buildActivityRows({ mode: "demo", tape: sim.tape })
    return rows.length === 0 ? (
      <Empty className="border">
        <EmptyHeader>
          <EmptyMedia variant="icon">
            <HistoryIcon />
          </EmptyMedia>
          <EmptyTitle>Nothing has happened in Demo yet</EmptyTitle>
          <EmptyDescription>Make a trade or simulate a sell-off and it shows up here.</EmptyDescription>
        </EmptyHeader>
        <EmptyContent>
          <Button asChild>
            <Link href="/trade">Make a trade</Link>
          </Button>
        </EmptyContent>
      </Empty>
    ) : (
      <Rows rows={rows} />
    )
  }

  const range = live.tapeRange
  if (!range) {
    return (
      <div className="flex flex-col gap-3" aria-busy>
        <Skeleton className="h-10 w-full" />
        <Skeleton className="h-10 w-full" />
        <Skeleton className="h-10 w-full" />
      </div>
    )
  }

  const rows = buildActivityRows({ mode: "testnet", tape: live.tape })
  const scanned = range.to - range.from + 1n
  const loadEarlier = () =>
    live.loadEarlier().catch((err) => {
      const { message, detail } = plainChainError(err)
      toast.error(message, { id: ACTION_TOAST_ID, description: detail })
    })
  const earlier = (
    <Button variant="outline" onClick={() => void loadEarlier()} disabled={live.loadingEarlier || range.from === 0n}>
      {live.loadingEarlier && <Spinner data-icon="inline-start" />}
      Look {TAPE_LOOKBACK_BLOCKS.toLocaleString("en-US")} blocks earlier
    </Button>
  )
  const span = (
    <>
      blocks {range.from.toLocaleString("en-US")} to {range.to.toLocaleString("en-US")} ({aboutHours(scanned)})
    </>
  )

  if (rows.length === 0) {
    return (
      <Empty className="border">
        <EmptyHeader>
          <EmptyMedia variant="icon">
            <HistoryIcon />
          </EmptyMedia>
          <EmptyTitle>No pool activity in this stretch</EmptyTitle>
          <EmptyDescription>
            No trades, deposits, withdrawals or tunes on the three pools in {span}.
          </EmptyDescription>
        </EmptyHeader>
        <EmptyContent>{earlier}</EmptyContent>
      </Empty>
    )
  }

  return (
    <div className="flex flex-col gap-4">
      <Rows rows={rows} />
      <div className="flex flex-wrap items-center justify-between gap-3">
        <p className="text-xs text-muted-foreground tabular-nums">Read from {span}.</p>
        {earlier}
      </div>
    </div>
  )
}
