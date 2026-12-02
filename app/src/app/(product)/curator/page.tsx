import type { Metadata } from "next"
import { ShieldCheckIcon } from "lucide-react"

import { PreviewStub } from "@/components/product/PreviewStub"

export const metadata: Metadata = { title: "Curator" }

export default function CuratorPage() {
  return (
    <div className="mx-auto max-w-2xl">
      <PreviewStub icon={ShieldCheckIcon} title="Curator" badge="Next in this build">
        The limits liquidity providers approved, the tuning controls, the guardian pause and
        the &ldquo;try to break the rules&rdquo; tests.
      </PreviewStub>
    </div>
  )
}
