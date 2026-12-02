"use client"

import Link from "next/link"
import { ScaleIcon, WalletIcon } from "lucide-react"

import { ModeSwitch } from "@/components/product/ModeSwitch"
import { ThemeToggle } from "@/components/theme-toggle"
import { Button } from "@/components/ui/button"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"

export interface NavLink {
  label: string
  href: string
  current?: boolean
}

function Links({ links }: { links: readonly NavLink[] }) {
  return (
    <>
      {links.map((link) => (
        <Button
          key={link.label}
          asChild
          size="sm"
          variant={link.current ? "secondary" : "ghost"}
        >
          <a href={link.href} aria-current={link.current ? "page" : undefined}>
            {link.label}
          </a>
        </Button>
      ))}
    </>
  )
}

/** Logo, section links, the Demo/Testnet switch, wallet and theme. */
export function TopNav({ links = [] }: { links?: readonly NavLink[] }) {
  return (
    <header className="sticky top-0 z-40 border-b bg-background">
      <div className="mx-auto flex h-14 max-w-6xl items-center gap-2 px-4 sm:gap-4 sm:px-6">
        <Link
          href="/preview/hybrid"
          className="flex items-center gap-2 rounded-md text-base font-semibold outline-none focus-visible:ring-3 focus-visible:ring-ring/50"
        >
          <ScaleIcon aria-hidden className="size-5 text-primary" />
          SkewBook
        </Link>

        {links.length > 0 && (
          <nav aria-label="Main" className="hidden items-center gap-1 md:flex">
            <Links links={links} />
          </nav>
        )}

        <div className="ml-auto flex items-center gap-1 sm:gap-2">
          <ModeSwitch />
          <Tooltip>
            <TooltipTrigger asChild>
              <span tabIndex={0} className="rounded-lg outline-none focus-visible:ring-3 focus-visible:ring-ring/50">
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
          <ThemeToggle />
        </div>
      </div>

      {links.length > 0 && (
        <nav
          aria-label="Main"
          className="mx-auto flex max-w-6xl items-center gap-1 overflow-x-auto px-3 pb-2 md:hidden"
        >
          <Links links={links} />
        </nav>
      )}
    </header>
  )
}
