import type { Metadata } from "next"

import { ComingSoon } from "@/components/coming-soon"
import { TextLink } from "@/components/landing/primitives"
import { liveDeployment } from "@/generated/deployments"
import { addressUrl } from "@/lib/chain"

export const metadata: Metadata = { title: "Live vault" }

export default function VaultPage() {
  return (
    <ComingSoon
      title="The live vault dashboard is coming soon"
      description={`It will read the demo Charter on ${liveDeployment.network} with no wallet needed.`}
    >
      <p className="text-sm text-muted-foreground">
        Until then, the vault is on{" "}
        <TextLink href={addressUrl(liveDeployment.charter)}>Uniscan</TextLink>.
      </p>
    </ComingSoon>
  )
}
