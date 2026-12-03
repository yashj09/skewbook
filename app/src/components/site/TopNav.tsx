"use client"

import Link from "next/link"
import { usePathname } from "next/navigation"

import { ModeMenu } from "@/components/site/ModeMenu"
import { ThemeToggle } from "@/components/site/ThemeToggle"
import { WalletButton } from "@/components/site/WalletButton"
import { Button } from "@/components/ui/button"
import { useDesk } from "@/lib/desk-state"

const SECTIONS = [
  { label: "App", href: "/app" },
  { label: "Curator", href: "/curator" },
] as const

function Logo() {
  return (
    <svg aria-hidden viewBox="0 0 24 24" className="size-6">
      <rect width="24" height="24" rx="7" className="fill-foreground" />
      <path d="M6 15.5 18 8.5" strokeWidth="2.2" strokeLinecap="round" className="stroke-background" />
      <circle cx="12" cy="12" r="2.2" className="fill-primary" />
    </svg>
  )
}

/** Wordmark, two sections, and on the right: theme, mode, and the wallet once it can be used. */
export function TopNav() {
  const pathname = usePathname()
  const { mode } = useDesk()

  return (
    <header className="sticky top-0 z-40 border-b bg-background/80 backdrop-blur-md">
      <div className="site-container flex h-14 items-center gap-1 sm:gap-2">
        <Link
          href="/"
          className="mr-2 flex items-center gap-2 rounded-md font-semibold tracking-tight outline-none focus-visible:ring-3 focus-visible:ring-ring/50 sm:mr-4"
        >
          <Logo />
          <span className="max-[25rem]:sr-only">SkewBook</span>
        </Link>
        <nav aria-label="Main" className="flex items-center gap-1">
          {SECTIONS.map(({ label, href }) => {
            const current = pathname === href
            return (
              <Button key={href} asChild variant={current ? "secondary" : "ghost"}>
                <Link href={href} aria-current={current ? "page" : undefined}>
                  {label}
                </Link>
              </Button>
            )
          })}
        </nav>
        <div className="ml-auto flex items-center gap-1 sm:gap-2">
          <ThemeToggle />
          <ModeMenu />
          {mode === "testnet" && <WalletButton />}
        </div>
      </div>
    </header>
  )
}
