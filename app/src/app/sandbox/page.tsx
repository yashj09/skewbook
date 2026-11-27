import type { Metadata } from "next"

import { VaultDashboard } from "@/components/vault/dashboard"
import { PersonalSandbox } from "@/components/vault/personal-sandbox"
import { exampleVault } from "@/lib/vault"

export const metadata: Metadata = { title: "Sandbox" }

export default function SandboxPage() {
  return (
    <VaultDashboard vault={exampleVault}>
      <PersonalSandbox />
    </VaultDashboard>
  )
}
