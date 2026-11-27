import Link from "next/link"
import { Layers2Icon } from "lucide-react"

import { ThemeToggle } from "@/components/theme-toggle"
import { NAV_LINKS } from "@/lib/site"

function SiteHeader() {
  return (
    <header className="sticky top-0 z-40 border-b bg-background/90 backdrop-blur">
      <div className="mx-auto flex min-h-15 max-w-6xl flex-wrap items-center justify-between gap-x-6 px-4 sm:px-6">
        <Link
          href="/"
          className="inline-flex items-center gap-2.5 rounded-sm py-3 text-xl font-semibold tracking-tight focus-visible:outline-2 focus-visible:outline-ring"
        >
          <span className="grid size-8 place-items-center rounded-[0.65rem] bg-primary text-primary-foreground">
            <Layers2Icon className="size-4" aria-hidden="true" />
          </span>
          Charter
        </Link>
        <nav
          aria-label="Sections"
          className="order-last flex w-full flex-wrap gap-x-5 pb-2 text-sm sm:order-none sm:w-auto sm:gap-7 sm:pb-0"
        >
          {NAV_LINKS.map((link) => (
            <Link
              key={link.href}
              href={link.href}
              className="rounded-sm py-2 text-muted-foreground hover:text-foreground focus-visible:outline-2 focus-visible:outline-ring"
            >
              {link.label}
            </Link>
          ))}
        </nav>
        <ThemeToggle />
      </div>
    </header>
  )
}

export { SiteHeader }
