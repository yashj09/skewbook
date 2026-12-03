"use client"

import { ChevronDownIcon } from "lucide-react"

import { Button } from "@/components/ui/button"
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuLabel,
  DropdownMenuRadioGroup,
  DropdownMenuRadioItem,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu"
import { useDesk, type Mode } from "@/lib/desk-state"
import { cn } from "@/lib/utils"

const MODES: Record<Mode, { label: string; hint: string }> = {
  demo: { label: "Demo", hint: "Simulated funds. No wallet needed." },
  testnet: { label: "Testnet", hint: "Real transactions on Unichain Sepolia." },
}

function isMode(value: string): value is Mode {
  return value === "demo" || value === "testnet"
}

/** Demo runs the real pricing code on simulated funds; Testnet reads and trades the deployed pools. */
export function ModeMenu() {
  const { mode, setMode, live } = useDesk()
  const live_ = mode === "testnet" && !live.error
  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button variant="outline" aria-label={`Mode: ${MODES[mode].label}`}>
          <span
            aria-hidden
            className={cn("size-1.5 rounded-full", live_ ? "bg-positive" : "bg-muted-foreground")}
          />
          {MODES[mode].label}
          <ChevronDownIcon data-icon="inline-end" />
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="w-64">
        <DropdownMenuLabel>Where your trades go</DropdownMenuLabel>
        <DropdownMenuRadioGroup value={mode} onValueChange={(next) => isMode(next) && setMode(next)}>
          {(Object.keys(MODES) as Mode[]).map((key) => (
            <DropdownMenuRadioItem key={key} value={key} className="items-start py-2">
              <span className="flex flex-col gap-0.5">
                <span>{MODES[key].label}</span>
                <span className="text-xs text-muted-foreground">{MODES[key].hint}</span>
              </span>
            </DropdownMenuRadioItem>
          ))}
        </DropdownMenuRadioGroup>
      </DropdownMenuContent>
    </DropdownMenu>
  )
}
