import { notFound } from "next/navigation"

import { DuskLanding } from "@/components/landing/dusk/Landing"
import { VantageLanding } from "@/components/landing/vantage/Landing"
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

  if (theme === "dusk") return <DuskLanding />
  if (theme === "vantage") return <VantageLanding />
  return <HybridLanding />
}
