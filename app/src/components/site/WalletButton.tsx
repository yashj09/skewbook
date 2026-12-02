"use client"

import { WalletIcon } from "lucide-react"

import { Button } from "@/components/ui/button"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"

/** Demo needs no wallet: the button stays disabled and says why. */
export function WalletButton() {
  return (
    <Tooltip>
      <TooltipTrigger asChild>
        <span tabIndex={0} className="rounded-full outline-none focus-visible:ring-3 focus-visible:ring-ring/50">
          <Button variant="outline" size="sm" disabled className="max-sm:hidden">
            <WalletIcon data-icon="inline-start" />
            Connect
          </Button>
          <Button variant="outline" size="icon-sm" disabled aria-label="Connect wallet" className="sm:hidden">
            <WalletIcon />
          </Button>
        </span>
      </TooltipTrigger>
      <TooltipContent>Demo needs no wallet.</TooltipContent>
    </Tooltip>
  )
}
