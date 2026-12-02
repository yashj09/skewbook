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
import { useDemoState } from "@/lib/desk-state"
import {
  TIER_COPY,
  TIER_ORDER,
  buildTierReplay,
  formatSignedUsd,
} from "@/lib/product-view"
import { cn } from "@/lib/utils"

function isTierKey(value: string): value is TierKey {
  return (TIER_ORDER as readonly string[]).includes(value)
}

/** How a pool did over the two replayed weeks against simply holding both tokens, per $1,000. */
function ReplayFigures({ tierKey }: { tierKey: TierKey }) {
  const replay = buildTierReplay(tierKey)
  return (
    <dl className="mt-1 flex flex-col gap-1 text-sm">
      <div className="flex items-baseline justify-between gap-4">
        <dt className="text-muted-foreground">Sell-off week against holding</dt>
        <dd className="font-mono tabular-nums">{formatSignedUsd(replay.selloffVsHoldUsd)}</dd>
      </div>
      <div className="flex items-baseline justify-between gap-4">
        <dt className="text-muted-foreground">Rally week against holding</dt>
        <dd className="font-mono tabular-nums">{formatSignedUsd(replay.rallyVsHoldUsd)}</dd>
      </div>
      <div className="flex items-baseline justify-between gap-4">
        <dt className="text-muted-foreground">Manual rebalances</dt>
        <dd className="font-mono tabular-nums">{replay.manualRebalances}</dd>
      </div>
    </dl>
  )
}

/** One pool picker for the whole product: three plain names, one line each. */
export function TierPicker({
  legend = "Choose a pool",
  description,
  layout = "responsive",
  replay = false,
  className,
}: {
  legend?: string
  description?: string
  /** "responsive" puts the three options side by side on wide screens. */
  layout?: "responsive" | "stacked"
  /** Adds each pool's replayed result against holding, per $1,000. */
  replay?: boolean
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
                {replay && <ReplayFigures tierKey={key} />}
              </FieldContent>
              <RadioGroupItem value={key} id={`${id}-${key}`} />
            </Field>
          </FieldLabel>
        ))}
      </RadioGroup>
    </FieldSet>
  )
}
