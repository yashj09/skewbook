import type { Metadata } from "next"
import { ListIcon } from "lucide-react"

import { PreviewStub } from "@/components/product/PreviewStub"

export const metadata: Metadata = { title: "Activity" }

export default function ActivityPage() {
  return (
    <div className="mx-auto max-w-2xl">
      <PreviewStub icon={ListIcon} title="Activity" badge="Next in this build">
        Every swap, deposit, withdrawal and tune, from Demo or from the chain.
      </PreviewStub>
    </div>
  )
}
