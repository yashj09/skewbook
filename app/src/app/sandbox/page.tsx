import type { Metadata } from "next"

import { ComingSoon } from "@/components/coming-soon"
import { TextLink } from "@/components/landing/primitives"
import { sandboxDeployment } from "@/generated/deployments"
import { addressUrl } from "@/lib/chain"

export const metadata: Metadata = { title: "Sandbox" }

export default function SandboxPage() {
  return (
    <ComingSoon
      title="Your own sandbox vault is coming soon"
      description="It will deploy a Charter vault you own in two transactions, so you can run each attack yourself."
    >
      <p className="text-sm text-muted-foreground">
        Until then, the example sandbox is on{" "}
        <TextLink href={addressUrl(sandboxDeployment.exampleCharter)}>
          Uniscan
        </TextLink>
        .
      </p>
    </ComingSoon>
  )
}
