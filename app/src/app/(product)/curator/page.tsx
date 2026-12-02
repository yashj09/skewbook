import type { Metadata } from "next"

import "@/components/landing/vantage/vantage.css"

import { CuratorDesk } from "@/components/product/CuratorDesk"

export const metadata: Metadata = {
  title: "Curator",
  description:
    "The limits LPs approved, the curator's tuning inside them, the guardian's pause, and tests that try to break the rules.",
}

export default function CuratorPage() {
  return (
    <div className="rise-in flex flex-col gap-8">
      <div className="flex max-w-2xl flex-col gap-3">
        <h1 className="text-3xl">Curator</h1>
        <p className="text-base text-pretty text-muted-foreground">
          Liquidity providers approve each pool&rsquo;s limits. A curator tunes the pool inside
          them, and a guardian can pause trading but never withdrawals.
        </p>
      </div>
      <CuratorDesk />
    </div>
  )
}
