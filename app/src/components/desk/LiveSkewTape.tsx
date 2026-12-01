"use client"

import * as React from "react"
import { Activity, ExternalLink, Radio } from "lucide-react"

import { Badge } from "@/components/ui/badge"
import type { TierKey } from "@/generated/deployments"
import { txUrl } from "@/lib/chain"
import type { SimTapeItem } from "@/lib/sim-engine"
import type { OnChainTapeItem } from "@/lib/skewbook-chain"
import { cn } from "@/lib/utils"

export interface LiveSkewTapeProps {
  mode: "sim" | "live"
  simTape: SimTapeItem[]
  liveTape: OnChainTapeItem[]
  isLoadingLive: boolean
  onSelectTier?: (tier: TierKey) => void
}

const KIND_STYLE: Record<string, string> = {
  Swap: "border-primary/40 bg-primary/10 text-primary",
  Tune: "border-violet-500/40 bg-violet-500/10 text-violet-300",
  Deposit: "border-emerald-500/40 bg-emerald-500/10 text-emerald-300",
  Withdraw: "border-sky-500/40 bg-sky-500/10 text-sky-300",
  Guardrail: "border-amber-500/40 bg-amber-500/10 text-amber-300",
}

export function LiveSkewTape({
  mode,
  simTape,
  liveTape,
  isLoadingLive,
  onSelectTier,
}: LiveSkewTapeProps) {
  const rows = mode === "sim" ? simTape : liveTape

  return (
    <section
      aria-label="Live skew execution tape"
      className="rounded-xl border border-border/80 bg-card/85 p-3.5 shadow-sm backdrop-blur-sm"
    >
      <div className="mb-2.5 flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <Radio
            className={cn(
              "size-3.5",
              mode === "live" ? "text-emerald-400" : "text-primary"
            )}
          />
          <h2 className="text-xs font-semibold uppercase tracking-wider text-muted-foreground">
            {mode === "sim"
              ? "Sim Execution & Skew Tape"
              : "Unichain Sepolia On-Chain Tape (Last 8k Blocks)"}
          </h2>
        </div>

        <span className="font-mono text-[10px] text-muted-foreground tabular-nums">
          {mode === "live" && isLoadingLive
            ? "Syncing Unichain RPC..."
            : `${rows.length} recent ${rows.length === 1 ? "event" : "events"}`}
        </span>
      </div>

      {rows.length === 0 ? (
        <div className="flex items-center justify-center gap-2 rounded-lg border border-dashed border-border/70 bg-background/35 py-6 text-xs text-muted-foreground">
          <Activity className="size-4 opacity-70" />
          <span>
            {mode === "sim"
              ? "No simulator events yet — execute a Swap or trigger Toxic Sell Wave to watch AS skew shifts."
              : "No recent SkewBook events in the lookback window — execute a testnet swap or faucet LP deposit above."}
          </span>
        </div>
      ) : (
        <div className="max-h-56 space-y-1.5 overflow-y-auto pr-1">
          {rows.map((item) => {
            const blockLabel =
              "flashblock" in item
                ? `FB #${item.flashblock.toLocaleString()}`
                : `Blk #${item.blockNumber.toString()}`
            const txHash = "txHash" in item ? item.txHash : undefined

            return (
              <div
                key={item.id}
                className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-border/60 bg-background/45 px-2.5 py-1.5 text-xs"
              >
                <div className="flex flex-wrap items-center gap-2">
                  <Badge
                    variant="outline"
                    className={cn(
                      "font-mono text-[10px] uppercase",
                      KIND_STYLE[item.kind] ?? ""
                    )}
                  >
                    {item.kind}
                  </Badge>

                  <button
                    type="button"
                    onClick={() => onSelectTier?.(item.tierKey)}
                    className="rounded bg-muted px-1.5 py-0.5 font-mono text-[10px] capitalize text-muted-foreground hover:text-foreground"
                  >
                    {item.tierKey}
                  </button>

                  <span className="font-mono text-[11px] text-foreground">
                    {item.summary}
                  </span>

                  {item.usedFallback && (
                    <Badge
                      variant="outline"
                      className="border-amber-500/40 bg-amber-500/10 font-mono text-[9px] text-amber-300"
                    >
                      TWAP Fallback
                    </Badge>
                  )}
                </div>

                <div className="flex items-center gap-2.5 font-mono text-[10px] text-muted-foreground tabular-nums">
                  {item.sigmaBps !== undefined && <span>σ={item.sigmaBps} bps</span>}
                  <span>{blockLabel}</span>
                  {txHash && (
                    <a
                      href={txUrl(txHash)}
                      target="_blank"
                      rel="noreferrer"
                      className="inline-flex items-center gap-1 text-primary hover:underline"
                    >
                      Tx <ExternalLink className="size-2.5" />
                    </a>
                  )}
                </div>
              </div>
            )
          })}
        </div>
      )}
    </section>
  )
}
