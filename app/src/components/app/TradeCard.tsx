"use client"

import * as React from "react"

import { PoolPanel } from "@/components/app/PoolPanel"
import { PoolSelect } from "@/components/app/parts"
import { SwapPanel } from "@/components/app/SwapPanel"
import { Card, CardAction, CardContent, CardHeader } from "@/components/ui/card"
import { Skeleton } from "@/components/ui/skeleton"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { useDesk } from "@/lib/desk-state"

export type Tab = "swap" | "pool"

export function isTab(value: unknown): value is Tab {
  return value === "swap" || value === "pool"
}

function Loading() {
  return (
    <div className="flex flex-col gap-3" aria-busy>
      <Skeleton className="h-28 w-full rounded-xl" />
      <Skeleton className="h-28 w-full rounded-xl" />
      <Skeleton className="h-12 w-full rounded-xl" />
    </div>
  )
}

/** The whole product in one card: swap against a pool, or provide liquidity to it. */
export function TradeCard({ initialTab = "swap", className }: { initialTab?: Tab; className?: string }) {
  const { pool } = useDesk()
  const [tab, setTab] = React.useState<Tab>(initialTab)

  return (
    <Card className={className}>
      <Tabs value={tab} onValueChange={(next) => isTab(next) && setTab(next)} className="gap-4">
        <CardHeader>
          <TabsList>
            <TabsTrigger value="swap" className="px-3">
              Swap
            </TabsTrigger>
            <TabsTrigger value="pool" className="px-3">
              Pool
            </TabsTrigger>
          </TabsList>
          <CardAction>
            <PoolSelect />
          </CardAction>
        </CardHeader>
        <CardContent>
          <TabsContent value="swap">{pool ? <SwapPanel pool={pool} /> : <Loading />}</TabsContent>
          <TabsContent value="pool">{pool ? <PoolPanel pool={pool} /> : <Loading />}</TabsContent>
        </CardContent>
      </Tabs>
    </Card>
  )
}
