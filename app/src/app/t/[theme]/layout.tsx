import type { Metadata } from "next"
import Link from "next/link"
import { notFound } from "next/navigation"

import { ThemeRoot } from "@/components/product/ThemeRoot"
import { Toaster } from "@/components/ui/sonner"
import { TooltipProvider } from "@/components/ui/tooltip"
import { DemoStateProvider } from "@/lib/desk-state"
import { THEME_FONT_CLASS } from "@/lib/theme-fonts"
import { THEMES, THEME_META, isThemeKey } from "@/lib/themes"

export const dynamicParams = false

export function generateStaticParams() {
  return THEMES.map((theme) => ({ theme }))
}

export async function generateMetadata({
  params,
}: {
  params: Promise<{ theme: string }>
}): Promise<Metadata> {
  const { theme } = await params
  if (!isThemeKey(theme)) return {}
  return { title: THEME_META[theme].name, robots: { index: false } }
}

export default async function ThemeLayout({
  children,
  params,
}: {
  children: React.ReactNode
  params: Promise<{ theme: string }>
}) {
  const { theme } = await params
  if (!isThemeKey(theme)) notFound()

  return (
    <ThemeRoot theme={theme} fontClassName={THEME_FONT_CLASS[theme]}>
      <TooltipProvider>
        <DemoStateProvider>
          <div className="flex min-h-svh flex-col">
            <div className="flex-1">{children}</div>
            <footer className="border-t px-4 py-6 text-center text-sm text-muted-foreground">
              Design preview in Demo mode, with simulated funds.{" "}
              <Link
                href="/t"
                className="rounded-sm text-foreground underline underline-offset-4 outline-none focus-visible:ring-3 focus-visible:ring-ring/50"
              >
                Compare the three looks
              </Link>
            </footer>
          </div>
          <Toaster
            position="bottom-center"
            theme={THEME_META[theme].darkOnly ? "dark" : undefined}
          />
        </DemoStateProvider>
      </TooltipProvider>
    </ThemeRoot>
  )
}
