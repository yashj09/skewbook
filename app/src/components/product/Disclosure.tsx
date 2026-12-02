"use client"

import * as React from "react"
import { ChevronDownIcon } from "lucide-react"

import { Button } from "@/components/ui/button"
import { Collapsible, CollapsibleContent, CollapsibleTrigger } from "@/components/ui/collapsible"
import { cn } from "@/lib/utils"

/** A quiet section trigger with its content in flow beneath it, closed by default. */
export function Disclosure({
  label,
  children,
  className,
}: {
  label: string
  children: React.ReactNode
  className?: string
}) {
  const [open, setOpen] = React.useState(false)
  return (
    <Collapsible open={open} onOpenChange={setOpen} className={cn("flex flex-col gap-6", className)}>
      <CollapsibleTrigger asChild>
        <Button variant="outline" className="self-start">
          {label}
          <ChevronDownIcon
            data-icon="inline-end"
            className={cn("transition-transform duration-150 motion-reduce:transition-none", open && "rotate-180")}
          />
        </Button>
      </CollapsibleTrigger>
      <CollapsibleContent className="flex flex-col gap-12">{children}</CollapsibleContent>
    </Collapsible>
  )
}
