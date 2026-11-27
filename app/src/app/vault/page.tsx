import type { Metadata } from "next"
import Link from "next/link"

import { VaultDashboard } from "@/components/vault/dashboard"
import { liveVault } from "@/lib/vault"

export const metadata: Metadata = { title: "Live vault" }

export default function VaultPage() {
  return (
    <VaultDashboard vault={liveVault} actions>
      <Link
        href="/sandbox"
        className="text-sm text-primary underline underline-offset-4"
      >
        View the example sandbox
      </Link>
    </VaultDashboard>
  )
}
