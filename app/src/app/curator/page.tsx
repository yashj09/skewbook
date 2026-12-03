import type { Metadata } from "next"

import { CuratorDesk } from "@/components/product/CuratorDesk"

export const metadata: Metadata = {
  title: "Curator",
  description: "Tune a pool inside the limits LPs approved, pause it, or try to break the rules.",
}

export default function CuratorPage() {
  return (
    <main className="site-container flex flex-1 flex-col items-center gap-8 py-8 sm:py-14">
      <div className="flex w-full max-w-xl flex-col gap-2">
        <h1 className="text-3xl font-semibold tracking-tight">Curator</h1>
        <p className="text-pretty text-muted-foreground">
          LPs approve each pool&rsquo;s limits. The curator tunes inside them; the guardian can pause
          trading, never withdrawals.
        </p>
      </div>
      <CuratorDesk className="rise-in w-full max-w-xl" />
    </main>
  )
}
