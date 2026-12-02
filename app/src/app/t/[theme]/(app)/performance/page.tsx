import type { Metadata } from "next"
import { ChartLineIcon } from "lucide-react"

import { PreviewStub } from "@/components/product/PreviewStub"

export const metadata: Metadata = { title: "Performance" }

export default function PerformancePage() {
  return (
    <div className="mx-auto max-w-2xl">
      <PreviewStub icon={ChartLineIcon} title="Performance">
        Both replayed weeks, including the one where a wide passive position did better, get
        their own view once a look is chosen.
      </PreviewStub>
    </div>
  )
}
