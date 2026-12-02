"use client"

import { ToggleGroup, ToggleGroupItem } from "@/components/ui/toggle-group"
import { useDesk, type Mode } from "@/lib/desk-state"

function isMode(value: string): value is Mode {
  return value === "demo" || value === "testnet"
}

/** Demo runs the pricing engine on simulated funds; Testnet reads and trades the real pools. */
export function ModeSwitch() {
  const { mode, setMode } = useDesk()
  return (
    <ToggleGroup
      type="single"
      variant="outline"
      size="sm"
      spacing={0}
      value={mode}
      onValueChange={(next) => isMode(next) && setMode(next)}
      aria-label="Mode"
    >
      <ToggleGroupItem value="demo">Demo</ToggleGroupItem>
      <ToggleGroupItem value="testnet">Testnet</ToggleGroupItem>
    </ToggleGroup>
  )
}
