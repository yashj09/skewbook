import type { Metadata } from "next"

import { RecentActivity } from "@/components/app/RecentActivity"
import { TestnetNotice } from "@/components/app/TestnetNotice"
import { TradeCard } from "@/components/app/TradeCard"

export const metadata: Metadata = {
  title: "App",
  description: "Swap ETH and USDC, or deposit into a pool that rebalances itself.",
}

/** `/app?tab=pool` opens on the Pool tab; old /earn links land there. */
export default async function AppPage({ searchParams }: { searchParams: Promise<{ tab?: string | string[] }> }) {
  const { tab } = await searchParams
  const initialTab = tab === "pool" ? "pool" : "swap"
  return (
    <main className="site-container flex flex-1 flex-col items-center gap-8 py-8 sm:py-14">
      <h1 className="sr-only">SkewBook app</h1>
      <TestnetNotice className="w-full max-w-md" />
      <TradeCard initialTab={initialTab} className="rise-in w-full max-w-md" />
      <RecentActivity className="w-full max-w-md" />
    </main>
  )
}
