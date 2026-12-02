"use client"

import * as React from "react"
import { ChevronDownIcon } from "lucide-react"

import { ContractList } from "@/components/site/ContractList"
import { Button } from "@/components/ui/button"
import { Collapsible, CollapsibleContent, CollapsibleTrigger } from "@/components/ui/collapsible"
import { cn } from "@/lib/utils"

/** One quiet line, with every deployed address behind the "Contracts" disclosure. */
export function SiteFooter() {
  const [open, setOpen] = React.useState(false)
  return (
    <footer className="mt-auto border-t">
      <Collapsible open={open} onOpenChange={setOpen} className="site-container py-6">
        <div className="flex flex-wrap items-center justify-between gap-x-6 gap-y-2">
          <p className="text-sm text-muted-foreground">
            SkewBook on Unichain Sepolia. Demo mode uses simulated funds.
          </p>
          <CollapsibleTrigger asChild>
            <Button variant="ghost" size="sm" className="-mr-2.5">
              Contracts
              <ChevronDownIcon
                data-icon="inline-end"
                className={cn("transition-transform duration-150", open && "rotate-180")}
              />
            </Button>
          </CollapsibleTrigger>
        </div>
        <CollapsibleContent className="pt-4">
          <ContractList full className="max-w-3xl" />
        </CollapsibleContent>
      </Collapsible>
    </footer>
  )
}
