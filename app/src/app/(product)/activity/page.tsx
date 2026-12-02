import type { Metadata } from "next"

import { ActivityTable } from "@/components/product/ActivityTable"

export const metadata: Metadata = {
  title: "Activity",
  description: "Every trade, deposit, withdrawal, tune and safety event on the pools, newest first.",
}

export default function ActivityPage() {
  return (
    <div className="rise-in flex flex-col gap-8">
      <div className="flex max-w-2xl flex-col gap-3">
        <h1 className="text-3xl">Activity</h1>
        <p className="text-base text-pretty text-muted-foreground">
          Every trade, deposit, withdrawal, tune and safety event on the three pools, newest
          first. In Testnet each row links to its transaction on Uniscan.
        </p>
      </div>
      <ActivityTable />
    </div>
  )
}
