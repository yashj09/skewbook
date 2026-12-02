import Link from "next/link"
import { notFound } from "next/navigation"

import { PriceLean } from "@/components/product/PriceLean"
import { TopNav } from "@/components/product/TopNav"
import { Button } from "@/components/ui/button"
import { isThemeKey, themePath } from "@/lib/themes"

/**
 * TEMPORARY landing: the old hybrid hero, reused for all three themes. The themed
 * landing pages replace this file.
 */
export default async function ThemeLanding({
  params,
}: {
  params: Promise<{ theme: string }>
}) {
  const { theme } = await params
  if (!isThemeKey(theme)) notFound()

  return (
    <>
      <TopNav theme={theme} />
      <main className="mx-auto w-full max-w-6xl px-4 py-10 sm:px-6 lg:py-16">
        <section className="grid items-center gap-10 lg:grid-cols-[5fr_6fr] lg:gap-14">
          <div className="flex flex-col gap-6">
            <h1 className="text-4xl font-semibold tracking-tight text-balance sm:text-5xl">
              A pool that rebalances itself by leaning its price
            </h1>
            <p className="text-base text-pretty text-muted-foreground">
              SkewBook is a Uniswap v4 pool that quotes its own prices. When its vault holds
              too much of one token, that token gets cheaper to buy and costlier to sell, so
              traders pull the vault back into balance. Nobody re-centres liquidity by hand.
            </p>
            <div className="flex flex-wrap gap-3">
              <Button asChild size="lg">
                <Link href={themePath(theme, "trade")}>Open the app</Link>
              </Button>
              <Button asChild size="lg" variant="outline">
                <Link href={themePath(theme, "earn")}>Earn as an LP</Link>
              </Button>
            </div>
          </div>
          <PriceLean />
        </section>
      </main>
    </>
  )
}
