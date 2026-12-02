"use client"

import * as React from "react"
import Link from "next/link"
import { usePathname } from "next/navigation"
import { FileTextIcon, MenuIcon, ScaleIcon } from "lucide-react"

import { ContractList } from "@/components/site/ContractList"
import { ModeSwitch } from "@/components/site/ModeSwitch"
import { WalletButton } from "@/components/site/WalletButton"
import { Button } from "@/components/ui/button"
import {
  Popover,
  PopoverContent,
  PopoverDescription,
  PopoverHeader,
  PopoverTitle,
  PopoverTrigger,
} from "@/components/ui/popover"
import { Separator } from "@/components/ui/separator"
import {
  Sheet,
  SheetContent,
  SheetDescription,
  SheetHeader,
  SheetTitle,
  SheetTrigger,
} from "@/components/ui/sheet"

export const SECTIONS = [
  { label: "Trade", href: "/trade" },
  { label: "Earn", href: "/earn" },
  { label: "Performance", href: "/performance" },
  { label: "Curator", href: "/curator" },
  { label: "Activity", href: "/activity" },
] as const

function ContractsPopover({ className }: { className?: string }) {
  return (
    <Popover>
      <PopoverTrigger asChild>
        <Button variant="ghost" size="sm" className={className}>
          <FileTextIcon data-icon="inline-start" />
          Contracts
        </Button>
      </PopoverTrigger>
      <PopoverContent align="end" className="w-96 max-w-[calc(100vw-2rem)] p-4">
        <PopoverHeader>
          <PopoverTitle>Live on Unichain Sepolia</PopoverTitle>
          <PopoverDescription>Every deployed contract, opened on Uniscan.</PopoverDescription>
        </PopoverHeader>
        <ContractList />
      </PopoverContent>
    </Popover>
  )
}

function MobileMenu({ pathname }: { pathname: string }) {
  const [open, setOpen] = React.useState(false)
  return (
    <Sheet open={open} onOpenChange={setOpen}>
      <SheetTrigger asChild>
        <Button variant="outline" size="icon" aria-label="Open menu" className="lg:hidden">
          <MenuIcon />
        </Button>
      </SheetTrigger>
      <SheetContent side="right" className="w-[min(22rem,100vw)] overflow-y-auto">
        <SheetHeader>
          <SheetTitle>Menu</SheetTitle>
          <SheetDescription className="sr-only">Sections and deployed contracts</SheetDescription>
        </SheetHeader>
        <nav aria-label="Main" className="flex flex-col gap-1 px-4">
          {SECTIONS.map(({ label, href }) => {
            const current = pathname === href
            return (
              <Button
                key={href}
                asChild
                variant={current ? "secondary" : "ghost"}
                className="h-11 justify-start px-4 text-base"
              >
                <Link
                  href={href}
                  aria-current={current ? "page" : undefined}
                  onClick={() => setOpen(false)}
                >
                  {label}
                </Link>
              </Button>
            )
          })}
        </nav>
        <Separator />
        <div className="flex flex-col gap-2 px-4 pb-6">
          <p className="text-sm text-muted-foreground">Contracts on Unichain Sepolia</p>
          <ContractList />
        </div>
      </SheetContent>
    </Sheet>
  )
}

/** One nav for the landing and the product: sections, the Demo/Testnet switch, the wallet and the contracts. */
export function TopNav() {
  const pathname = usePathname()

  return (
    <header className="sticky top-0 z-40 border-b bg-background">
      <div className="site-container flex h-14 items-center gap-2 sm:gap-3">
        <Link
          href="/"
          className="flex items-center gap-2 rounded-sm text-lg font-normal tracking-tight outline-none focus-visible:ring-3 focus-visible:ring-ring/50"
        >
          <ScaleIcon aria-hidden className="size-5 text-primary" />
          <span className="max-[23rem]:sr-only">SkewBook</span>
        </Link>

        <nav aria-label="Main" className="ml-4 hidden items-center gap-1 lg:flex">
          {SECTIONS.map(({ label, href }) => {
            const current = pathname === href
            return (
              <Button key={href} asChild size="sm" variant={current ? "secondary" : "ghost"}>
                <Link href={href} aria-current={current ? "page" : undefined}>
                  {label}
                </Link>
              </Button>
            )
          })}
        </nav>

        <div className="ml-auto flex items-center gap-2">
          <ContractsPopover className="hidden xl:inline-flex" />
          <ModeSwitch />
          <WalletButton />
          <MobileMenu pathname={pathname} />
        </div>
      </div>
    </header>
  )
}
