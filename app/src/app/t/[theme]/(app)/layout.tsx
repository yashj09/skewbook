import { notFound } from "next/navigation"

import { TopNav } from "@/components/product/TopNav"
import { isThemeKey } from "@/lib/themes"

/** Product views (Trade, Earn, Performance, Curator): the nav plus one centred column. */
export default async function AppLayout({
  children,
  params,
}: {
  children: React.ReactNode
  params: Promise<{ theme: string }>
}) {
  const { theme } = await params
  if (!isThemeKey(theme)) notFound()

  return (
    <>
      <TopNav theme={theme} />
      <main className="mx-auto w-full max-w-6xl px-4 py-8 sm:px-6 sm:py-12">{children}</main>
    </>
  )
}
