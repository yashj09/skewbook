import { notFound } from "next/navigation"

import { HybridLanding } from "@/components/landing/hybrid/Landing"
import { isThemeKey } from "@/lib/themes"

/** The landing page of each look: same content, a different design per theme. */
export default async function ThemeLanding({
  params,
}: {
  params: Promise<{ theme: string }>
}) {
  const { theme } = await params
  if (!isThemeKey(theme)) notFound()

  // Dusk and Vantage get their own landing pages in the commits that follow.
  return <HybridLanding />
}
