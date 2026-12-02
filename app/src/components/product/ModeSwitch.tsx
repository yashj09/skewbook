"use client"

import { ToggleGroup, ToggleGroupItem } from "@/components/ui/toggle-group"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"

/**
 * Demo / Testnet switch. In the previews only Demo works: Testnet is shown, disabled,
 * with the reason on hover or focus.
 */
export function ModeSwitch() {
  return (
    <ToggleGroup
      type="single"
      variant="outline"
      size="sm"
      spacing={0}
      value="demo"
      aria-label="Mode"
    >
      <ToggleGroupItem value="demo">Demo</ToggleGroupItem>
      <Tooltip>
        <TooltipTrigger asChild>
          <span tabIndex={0} className="rounded-r-lg outline-none focus-visible:ring-3 focus-visible:ring-ring/50">
            <ToggleGroupItem value="testnet" disabled>
              Testnet
            </ToggleGroupItem>
          </span>
        </TooltipTrigger>
        <TooltipContent>Testnet mode is switched on in the full build.</TooltipContent>
      </Tooltip>
    </ToggleGroup>
  )
}
