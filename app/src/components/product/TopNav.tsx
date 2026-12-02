"use client"

import Link from "next/link"
import { usePathname } from "next/navigation"
import { ScaleIcon, WalletIcon } from "lucide-react"

import { ModeSwitch } from "@/components/product/ModeSwitch"
import { ThemeToggle } from "@/components/theme-toggle"
import { Button } from "@/components/ui/button"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"
import { THEME_META, themePath, type ThemeKey } from "@/lib/themes"

const SECTIONS = [
  { label: "Trade", sub: "trade" },
  { label: "Earn", sub: "earn" },
  { label: "Performance", sub: "performance" },
  { label: "Curator", sub: "curator" },
] as const

function Links({ theme }: { theme: ThemeKey }) {
  const pathname = usePathname()
  return (
    <>
      {SECTIONS.map(({ label, sub }) => {
        const href = themePath(theme, sub)
        const current = pathname === href
        return (
          <Button key={sub} asChild size="sm" variant={current ? "secondary" : "ghost"}>
            <Link href={href} aria-current={current ? "page" : undefined}>
              {label}
            </Link>
          </Button>
        )
      })}
    </>
  )
}

/** Logo, section links, the Demo/Testnet switch, wallet and, on Hybrid only, the light/dark toggle. */
export function TopNav({ theme }: { theme: ThemeKey }) {
  return (
    <header className="sticky top-0 z-40 border-b bg-background">
      <div className="mx-auto flex h-14 max-w-6xl items-center gap-2 px-4 sm:gap-4 sm:px-6">
        <Link
          href={themePath(theme)}
          className="flex items-center gap-2 rounded-md text-base font-semibold outline-none focus-visible:ring-3 focus-visible:ring-ring/50"
        >
          <ScaleIcon aria-hidden className="size-5 text-primary" />
          SkewBook
        </Link>

        <nav aria-label="Main" className="hidden items-center gap-1 md:flex">
          <Links theme={theme} />
        </nav>

        <div className="ml-auto flex items-center gap-1 sm:gap-2">
          <ModeSwitch />
          <Tooltip>
            <TooltipTrigger asChild>
              <span
                tabIndex={0}
                className="rounded-lg outline-none focus-visible:ring-3 focus-visible:ring-ring/50"
              >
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

      <nav
        aria-label="Main"
        className="mx-auto flex max-w-6xl items-center gap-1 overflow-x-auto px-3 pb-2 md:hidden"
      >
        <Links theme={theme} />
      </nav>
    </header>
  )
}
