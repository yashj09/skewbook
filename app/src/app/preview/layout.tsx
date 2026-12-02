import type { Metadata } from "next"
import Link from "next/link"

import { Toaster } from "@/components/ui/sonner"
import { TooltipProvider } from "@/components/ui/tooltip"
import { DemoStateProvider } from "@/lib/preview-state"

export const metadata: Metadata = {
  title: "Design previews",
  robots: { index: false },
}

export default function PreviewLayout({ children }: { children: React.ReactNode }) {
  return (
    <TooltipProvider>
      <DemoStateProvider>
        <div className="flex min-h-screen flex-col bg-background text-foreground">
          <div className="flex-1">{children}</div>
          <footer className="border-t px-4 py-6 text-center text-sm text-muted-foreground">
            Design preview in Demo mode, with simulated funds.{" "}
            <Link href="/preview" className="text-foreground underline underline-offset-4">
              See all four directions
            </Link>
          </footer>
        </div>
        <Toaster position="bottom-center" />
      </DemoStateProvider>
    </TooltipProvider>
  )
}
