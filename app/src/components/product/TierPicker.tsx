"use client"

import * as React from "react"

import {
  Field,
  FieldContent,
  FieldDescription,
  FieldLabel,
  FieldLegend,
  FieldSet,
  FieldTitle,
} from "@/components/ui/field"
import { RadioGroup, RadioGroupItem } from "@/components/ui/radio-group"
import type { TierKey } from "@/generated/deployments"
import { useDemoState } from "@/lib/preview-state"
import { TIER_COPY, TIER_ORDER } from "@/lib/product-view"
import { cn } from "@/lib/utils"

function isTierKey(value: string): value is TierKey {
  return (TIER_ORDER as readonly string[]).includes(value)
}

/** One pool picker for the whole product: three plain names, one line each. */
export function TierPicker({
  legend = "Choose a pool",
  description,
  layout = "responsive",
  className,
}: {
  legend?: string
  description?: string
  /** "responsive" puts the three options side by side on wide screens. */
  layout?: "responsive" | "stacked"
  className?: string
}) {
  const { tierKey, setTierKey } = useDemoState()
  const id = React.useId()

  return (
    <FieldSet className={className}>
      <FieldLegend variant="label">{legend}</FieldLegend>
      {description && <FieldDescription>{description}</FieldDescription>}
      <RadioGroup
        value={tierKey}
        onValueChange={(next) => isTierKey(next) && setTierKey(next)}
        className={cn(layout === "responsive" && "md:grid-cols-3")}
      >
        {TIER_ORDER.map((key) => (
          <FieldLabel key={key} htmlFor={`${id}-${key}`}>
            <Field orientation="horizontal">
              <FieldContent>
                <FieldTitle>{TIER_COPY[key].name}</FieldTitle>
                <FieldDescription>{TIER_COPY[key].meaning}</FieldDescription>
              </FieldContent>
              <RadioGroupItem value={key} id={`${id}-${key}`} />
            </Field>
          </FieldLabel>
        ))}
      </RadioGroup>
    </FieldSet>
  )
}
