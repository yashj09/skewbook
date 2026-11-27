import type { Metadata } from "next"

import { VaultDashboard } from "@/components/vault/dashboard"
import { exampleVault } from "@/lib/vault"

export const metadata: Metadata = { title: "Sandbox" }

export default function SandboxPage() {
  return <VaultDashboard vault={exampleVault} />
}
