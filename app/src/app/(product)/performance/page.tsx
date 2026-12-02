import type { Metadata } from "next"
import { ChartLineIcon } from "lucide-react"

import { PreviewStub } from "@/components/product/PreviewStub"

export const metadata: Metadata = { title: "Performance" }

export default function PerformancePage() {
  return (
    <div className="mx-auto max-w-2xl">
      <PreviewStub icon={ChartLineIcon} title="Performance" badge="Next in this build">
        Both replayed weeks, including the one where a wide passive position did better, with the replay
        scrubber and the stress controls.
      </PreviewStub>
    </div>
  )
}
