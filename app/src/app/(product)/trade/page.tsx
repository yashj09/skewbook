import type { Metadata } from "next"

import { PriceLean } from "@/components/product/PriceLean"
import { SwapCard } from "@/components/product/SwapCard"
import { TierPicker } from "@/components/product/TierPicker"

export const metadata: Metadata = {
  title: "Trade",
  description: "Swap ETH and USDC at a price that leans toward whatever rebalances the pool.",
}

export default function TradePage() {
  return (
    <div className="rise-in flex flex-col gap-8">
      <div className="flex max-w-2xl flex-col gap-3">
        <h1 className="text-3xl">Trade ETH and USDC</h1>
        <p className="text-base text-pretty text-muted-foreground">
          Trades that bring the vault back into balance get a better price than a normal pool.
          Trades that tilt it further pay more.
        </p>
      </div>

      <div className="grid items-start gap-6 lg:grid-cols-[minmax(0,28rem)_minmax(0,1fr)] lg:gap-10">
        <SwapCard />
        <div className="flex min-w-0 flex-col gap-6">
          <PriceLean variant="strip" />
          <TierPicker
            layout="stacked"
            legend="Pool"
            description="Three pools trade this pair. They differ in how hard they lean the price."
          />
        </div>
      </div>
    </div>
  )
}
