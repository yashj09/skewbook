"use client"

import { PriceLean } from "@/components/product/PriceLean"
import { SwapCard } from "@/components/product/SwapCard"
import { TierPicker } from "@/components/product/TierPicker"
import { TopNav, type NavLink } from "@/components/product/TopNav"

const LINKS: readonly NavLink[] = [
  { label: "Trade", href: "#", current: true },
  { label: "Earn", href: "/preview/earn" },
  { label: "Performance", href: "/preview/hybrid#performance" },
  { label: "Curator", href: "/preview/hybrid#curator" },
]

export default function TradePreview() {
  return (
    <>
      <TopNav links={LINKS} />
      <main className="mx-auto flex max-w-md flex-col gap-6 px-4 py-8 sm:py-12">
        <h1 className="sr-only">Trade</h1>
        <PriceLean variant="strip" />
        <SwapCard />
        <TierPicker
          layout="stacked"
          legend="Pool"
          description="Three pools trade this pair. They differ in how hard they lean the price."
        />
        <p className="text-center text-xs text-muted-foreground">
          In this preview, Earn opens the earn-first direction; Performance and Curator open
          those sections of the hybrid direction.
        </p>
      </main>
    </>
  )
}
