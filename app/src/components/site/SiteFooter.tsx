"use client"

import * as React from "react"
import { ChevronDownIcon } from "lucide-react"

import { ContractList } from "@/components/site/ContractList"
import { Button } from "@/components/ui/button"
import { Collapsible, CollapsibleContent, CollapsibleTrigger } from "@/components/ui/collapsible"
import { cn } from "@/lib/utils"

const REPO_URL = "https://github.com/yashj09/skewbook"

/** One quiet line, with every deployed address behind the "Contracts" disclosure. */
export function SiteFooter() {
  const [open, setOpen] = React.useState(false)
  return (
    <footer className="mt-auto border-t">
      <Collapsible open={open} onOpenChange={setOpen} className="site-container py-6">
        <div className="flex flex-wrap items-center justify-between gap-x-6 gap-y-2">
          <p className="text-sm text-muted-foreground">SkewBook · Uniswap v4 hook on Unichain Sepolia</p>
          <div className="flex items-center gap-1">
            <Button asChild variant="ghost" size="sm">
              <a href={REPO_URL} target="_blank" rel="noreferrer">
                GitHub
              </a>
            </Button>
            <CollapsibleTrigger asChild>
              <Button variant="ghost" size="sm">
                Contracts
                <ChevronDownIcon
                  data-icon="inline-end"
                  className={cn("transition-transform duration-150", open && "rotate-180")}
                />
              </Button>
            </CollapsibleTrigger>
          </div>
        </div>
        <CollapsibleContent className="pt-4">
          <ContractList full className="max-w-3xl" />
        </CollapsibleContent>
      </Collapsible>
    </footer>
  )
}
