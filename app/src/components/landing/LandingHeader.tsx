"use client"

import * as React from "react"
import Link from "next/link"
import { ScaleIcon, WalletIcon } from "lucide-react"

import { ThemeToggle } from "@/components/theme-toggle"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"
import { cn } from "@/lib/utils"
import { THEME_META, themePath, type ThemeKey } from "@/lib/themes"

/**
 * The landing pages' own header: logo, Trade and Earn, the Demo badge and the wallet stub,
 * matching the product nav. On Dusk it sits over the photograph and turns to slate glass
 * once the page scrolls past it (`data-stuck`).
 */
export function LandingHeader({
  theme,
  stuckAfter,
  className,
}: {
  theme: ThemeKey
  /** Scroll distance in px after which the header leaves the photograph (Dusk only). */
  stuckAfter?: number
  className?: string
}) {
  const [stuck, setStuck] = React.useState(false)

  React.useEffect(() => {
    if (stuckAfter === undefined) return
    let frame = 0
    const update = () => {
      frame = 0
      setStuck(window.scrollY > stuckAfter)
    }
    const onScroll = () => {
      if (frame === 0) frame = window.requestAnimationFrame(update)
    }
    update()
    window.addEventListener("scroll", onScroll, { passive: true })
    return () => {
      window.removeEventListener("scroll", onScroll)
      if (frame !== 0) window.cancelAnimationFrame(frame)
    }
  }, [stuckAfter])

  return (
    <header
      data-landing-header
      data-stuck={stuckAfter === undefined ? undefined : stuck}
      className={cn("lp-header", className)}
    >
      <div className="lp-header__bar">
        <Link href={themePath(theme)} className="lp-header__logo">
          <ScaleIcon aria-hidden className="size-5" />
          <span className="max-[26rem]:sr-only">SkewBook</span>
        </Link>

        <nav aria-label="Main" className="lp-header__nav">
          <Button asChild size="sm" variant="ghost">
            <Link href={themePath(theme, "trade")}>Trade</Link>
          </Button>
          <Button asChild size="sm" variant="ghost">
            <Link href={themePath(theme, "earn")}>Earn</Link>
          </Button>
        </nav>

        <div className="lp-header__end">
          <Badge variant="outline">Demo</Badge>
          <Tooltip>
            <TooltipTrigger asChild>
              <span tabIndex={0} className="lp-header__connect">
                <Button variant="outline" size="sm" disabled className="max-sm:hidden">
                  <WalletIcon data-icon="inline-start" />
                  Connect
                </Button>
                <Button
                  variant="outline"
                  size="icon-sm"
                  disabled
                  aria-label="Connect wallet"
                  className="sm:hidden"
                >
                  <WalletIcon />
                </Button>
              </span>
            </TooltipTrigger>
            <TooltipContent>Demo needs no wallet. Connecting arrives with Testnet.</TooltipContent>
          </Tooltip>
          {!THEME_META[theme].darkOnly && <ThemeToggle />}
        </div>
      </div>
    </header>
  )
}
