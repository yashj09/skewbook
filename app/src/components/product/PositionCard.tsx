"use client"

import { DetailRow } from "@/components/product/Advanced"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Skeleton } from "@/components/ui/skeleton"
import { useDesk } from "@/lib/desk-state"
import { TIER_COPY, formatPct, formatUsd } from "@/lib/product-view"

/** The person's share of the selected pool and what it is worth at today's prices. */
export function PositionCard({ className }: { className?: string }) {
  const { mode, tierKey, pool, wallet } = useDesk()
  const position = pool?.position

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>Your position</CardTitle>
        <CardDescription>In the {TIER_COPY[tierKey].name} pool.</CardDescription>
      </CardHeader>
      <CardContent aria-live="polite">
        {!position ? (
          <Skeleton className="h-16 w-full" />
        ) : position.hasPosition ? (
          <dl className="flex flex-col gap-3 text-sm">
            <div className="flex flex-col gap-1">
              <dt className="text-muted-foreground">Worth</dt>
              <dd className="text-2xl font-extralight tabular-nums">{formatUsd(position.valueUsd)}</dd>
            </div>
            <DetailRow label="Your share of the pool">{formatPct(position.sharePct, position.sharePct < 0.1 ? 4 : 1)}</DetailRow>
            <DetailRow label="ETH">{position.eth.toFixed(3)}</DetailRow>
            <DetailRow label="USDC">{formatUsd(position.usdc)}</DetailRow>
          </dl>
        ) : (
          <p className="text-sm text-pretty text-muted-foreground">
            {mode === "testnet" && !wallet.connected
              ? "Connect a wallet to see your position on Unichain Sepolia."
              : "You have no position in this pool. Deposit to start earning from its spread."}
          </p>
        )}
      </CardContent>
    </Card>
  )
}
