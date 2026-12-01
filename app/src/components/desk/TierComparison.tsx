"use client"

import * as React from "react"
import { ArrowUpRight, Layers, PauseCircle, Shield } from "lucide-react"

import { Badge } from "@/components/ui/badge"
import { unichainSepoliaDeployment, type TierKey } from "@/generated/deployments"
import { addressUrl } from "@/lib/chain"
import { cn } from "@/lib/utils"

export interface TierSummaryCard {
  key: TierKey
  label: string
  gammaBps: number
  baseSpreadBps: number
  halfSpreadBps: number
  ethSkewBps: number
  sigmaBps: number
  tvlUsd: number
  paused: boolean
  oracleLive: boolean
  reservationUsd: number
}

export interface TierComparisonProps {
  tiers: TierSummaryCard[]
  activeTierKey: TierKey
  onSelectTier: (tier: TierKey) => void
}

const TIER_DESCRIPTION: Record<TierKey, string> = {
  safe: "Conservative skew sensitivity for lower impermanent divergence.",
  balanced: "Default AS calibration — outperformed passive v3 ±5% & ±1% across both 160k replay weeks.",
  aggressive: "High γ=1.40 inventory defense — widest crisis protection & deepest taker discounts.",
}

export function TierComparison({
  tiers,
  activeTierKey,
  onSelectTier,
}: TierComparisonProps) {
  const hookMap = React.useMemo(
    () => new Map(unichainSepoliaDeployment.tiers.map((t) => [t.key, t.hook])),
    []
  )

  return (
    <section
      aria-label="Multi-tier curated vault comparison"
      className="space-y-2"
    >
      <div className="flex items-center justify-between">
        <div className="flex items-center gap-2">
          <Layers className="size-3.5 text-primary" />
          <h2 className="text-xs font-semibold uppercase tracking-wider text-muted-foreground">
            Curated SkewBook Hook Tiers (1 Hook Factory · 3 Risk Mandates)
          </h2>
        </div>
        <span className="hidden font-mono text-[10px] text-muted-foreground sm:inline">
          Click any tier to load its curve &amp; order book
        </span>
      </div>

      <div className="grid gap-2.5 md:grid-cols-3">
        {tiers.map((t) => {
          const isSelected = t.key === activeTierKey
          const hookAddress = hookMap.get(t.key)

          return (
            <div
              key={t.key}
              role="button"
              tabIndex={0}
              onClick={() => onSelectTier(t.key)}
              onKeyDown={(e) => {
                if (e.key === "Enter" || e.key === " ") {
                  e.preventDefault()
                  onSelectTier(t.key)
                }
              }}
              className={cn(
                "cursor-pointer rounded-xl border p-3 text-left transition-all",
                isSelected
                  ? "border-primary/70 bg-card shadow-sm ring-1 ring-primary/35"
                  : "border-border/70 bg-card/65 hover:border-border hover:bg-card/90"
              )}
            >
              <div className="mb-1.5 flex items-center justify-between gap-2">
                <div className="flex items-center gap-1.5">
                  <Shield className="size-3.5 text-primary" />
                  <span className="text-sm font-semibold text-foreground">{t.label}</span>
                </div>
                <div className="flex items-center gap-1">
                  {t.paused && (
                    <Badge variant="destructive" className="px-1.5 py-0 font-mono text-[9px]">
                      <PauseCircle className="mr-0.5 size-2.5" />
                      PAUSED
                    </Badge>
                  )}
                  {isSelected && (
                    <Badge className="bg-primary/20 px-1.5 py-0 font-mono text-[9px] text-primary hover:bg-primary/25">
                      ACTIVE
                    </Badge>
                  )}
                </div>
              </div>

              <p className="mb-2.5 line-clamp-2 text-[11px] text-muted-foreground">
                {TIER_DESCRIPTION[t.key]}
              </p>

              <div className="grid grid-cols-2 gap-x-3 gap-y-1 font-mono text-[11px] tabular-nums">
                <div className="flex justify-between">
                  <span className="text-muted-foreground">Res r</span>
                  <span className="font-medium text-foreground">${t.reservationUsd.toFixed(2)}</span>
                </div>
                <div className="flex justify-between">
                  <span className="text-muted-foreground">Half-spd</span>
                  <span className="font-medium text-foreground">{t.halfSpreadBps} bps</span>
                </div>
                <div className="flex justify-between">
                  <span className="text-muted-foreground">Skew q</span>
                  <span
                    className={cn(
                      "font-medium",
                      Math.abs(t.ethSkewBps) > 400 ? "text-amber-400" : "text-foreground"
                    )}
                  >
                    {t.ethSkewBps >= 0 ? "+" : ""}
                    {t.ethSkewBps} bps
                  </span>
                </div>
                <div className="flex justify-between">
                  <span className="text-muted-foreground">Vault TVL</span>
                  <span className="font-medium text-foreground">
                    ${Math.round(t.tvlUsd).toLocaleString()}
                  </span>
                </div>
              </div>

              {hookAddress && (
                <div className="mt-2 flex items-center justify-between border-t border-border/50 pt-1.5 font-mono text-[10px] text-muted-foreground">
                  <span>
                    γ={(t.gammaBps / 10_000).toFixed(2)} · σ={t.sigmaBps} bps
                  </span>
                  <a
                    href={addressUrl(hookAddress)}
                    target="_blank"
                    rel="noreferrer"
                    onClick={(e) => e.stopPropagation()}
                    className="inline-flex items-center gap-0.5 hover:text-primary hover:underline"
                  >
                    {hookAddress.slice(0, 6)}…{hookAddress.slice(-4)}
                    <ArrowUpRight className="size-2.5" />
                  </a>
                </div>
              )}
            </div>
          )
        })}
      </div>
    </section>
  )
}
