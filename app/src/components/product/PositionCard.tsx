"use client"

import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { useDemoState } from "@/lib/desk-state"
import { TIER_COPY, formatPct, formatUsd } from "@/lib/product-view"

function Row({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div className="flex items-baseline justify-between gap-4">
      <dt className="text-muted-foreground">{label}</dt>
      <dd className="text-right font-mono tabular-nums">{children}</dd>
    </div>
  )
}

/** The person's share of the selected pool and what it is worth at today's prices. */
export function PositionCard({ className }: { className?: string }) {
  const { tierKey, position } = useDemoState()

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>Your position</CardTitle>
        <CardDescription>In the {TIER_COPY[tierKey].name} pool.</CardDescription>
      </CardHeader>
      <CardContent aria-live="polite">
        {position.hasPosition ? (
          <dl className="flex flex-col gap-3 text-sm">
            <div className="flex flex-col gap-1">
              <dt className="text-muted-foreground">Worth</dt>
              <dd className="font-mono text-3xl font-semibold tabular-nums">
                {formatUsd(position.valueUsd)}
              </dd>
            </div>
            <Row label="Your share of the pool">{formatPct(position.sharePct, 1)}</Row>
            <Row label="ETH">{position.eth.toFixed(3)}</Row>
            <Row label="USDC">{formatUsd(position.usdc)}</Row>
          </dl>
        ) : (
          <p className="text-sm text-pretty text-muted-foreground">
            You have no position in this pool. Deposit to start earning from its spread.
          </p>
        )}
      </CardContent>
    </Card>
  )
}
