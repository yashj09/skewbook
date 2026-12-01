"use client"

import * as React from "react"
import { ActivityIcon, AlertTriangleIcon, ShieldCheckIcon, WalletIcon } from "lucide-react"
import { useAccount, useConnect, useDisconnect, useSwitchChain } from "wagmi"

import { ThemeToggle } from "@/components/theme-toggle"
import { Button } from "@/components/ui/button"
import type { TierKey } from "@/generated/deployments"
import { browserWalletId } from "@/lib/browser-wallet"
import { chain } from "@/lib/chain"
import { cn } from "@/lib/utils"

export type AppMode = "sim" | "live"

interface TelemetryStripProps {
  mode: AppMode
  onModeChange: (mode: AppMode) => void
  tierKey: TierKey
  onTierChange: (tier: TierKey) => void
  midUsd: number
  reservationUsd: number
  reservationShiftBps: number
  ethSkewBps: number
  sigmaBps: number
  flashblockNumber: number
  oracleLive: boolean
  paused: boolean
  isLoadingLive: boolean
}

const TIER_PILLS: Array<{ key: TierKey; short: string; tag: string }> = [
  { key: "safe", short: "Safe", tag: "γ 0.6" },
  { key: "balanced", short: "Balanced", tag: "γ 1.0" },
  { key: "aggressive", short: "Aggressive", tag: "γ 1.4" },
]

export function TelemetryStrip({
  mode,
  onModeChange,
  tierKey,
  onTierChange,
  midUsd,
  reservationUsd,
  reservationShiftBps,
  ethSkewBps,
  sigmaBps,
  flashblockNumber,
  oracleLive,
  paused,
  isLoadingLive,
}: TelemetryStripProps) {
  const { address, chainId, isConnected } = useAccount()
  const { connect, connectors } = useConnect()
  const { disconnect } = useDisconnect()
  const { switchChain, isPending: isSwitching } = useSwitchChain()

  const wrongChain = isConnected && chainId !== chain.id
  const ethPct = Math.max(0, Math.min(100, Math.round(50 + ethSkewBps / 200)))
  const usdcPct = 100 - ethPct

  const connectPreferred = () => {
    const injected = connectors.find((c) => c.id !== browserWalletId)
    const fallback = connectors.find((c) => c.id === browserWalletId)
    const target = injected ?? fallback ?? connectors[0]
    if (target) connect({ connector: target })
  }

  return (
    <header className="sticky top-0 z-30 border-b border-border bg-card/95 backdrop-blur supports-[backdrop-filter]:bg-card/85">
      <div className="mx-auto flex max-w-[1440px] flex-wrap items-center justify-between gap-3 px-4 py-2">
        {/* Brand + Curated Risk Tiers */}
        <div className="flex items-center gap-3">
          <div className="flex items-center gap-2">
            <div className="flex size-7 items-center justify-center rounded-md border border-primary/40 bg-primary/10 font-mono text-xs font-bold text-primary">
              SB
            </div>
            <div className="leading-tight">
              <div className="flex items-center gap-1.5 text-sm font-semibold tracking-tight">
                <span>SkewBook</span>
                <span className="rounded bg-muted px-1.5 py-0.5 font-mono text-[10px] font-medium text-muted-foreground">
                  v4 Hook · 0x2AC8
                </span>
              </div>
              <p className="hidden font-mono text-[10px] text-muted-foreground sm:block">
                Unichain {mode === "live" ? "Sepolia 1301" : "Sim Sandbox"} · FB #
                {flashblockNumber.toLocaleString()}
              </p>
            </div>
          </div>

          <div className="hidden h-5 w-px bg-border md:block" />

          <div
            className="flex items-center rounded-md border border-border bg-muted/60 p-0.5"
            role="tablist"
            aria-label="Curated Hook Tiers"
          >
            {TIER_PILLS.map((t) => (
              <button
                key={t.key}
                type="button"
                role="tab"
                aria-selected={tierKey === t.key}
                onClick={() => onTierChange(t.key)}
                className={cn(
                  "rounded px-2.5 py-1 text-xs font-medium transition-colors",
                  tierKey === t.key
                    ? "bg-background text-foreground shadow-xs"
                    : "text-muted-foreground hover:text-foreground"
                )}
              >
                <span>{t.short}</span>{" "}
                <span className="font-mono text-[10px] opacity-75">{t.tag}</span>
              </button>
            ))}
          </div>
        </div>

        {/* Inline Monospace Telemetry Pulse */}
        <div className="hidden items-center gap-4 font-mono text-xs tabular-nums xl:flex">
          <div className="flex items-center gap-1.5">
            <span
              className={cn(
                "size-2 rounded-full",
                oracleLive ? "bg-emerald-500" : "bg-amber-500"
              )}
              title={
                oracleLive
                  ? "Live Pyth Oracle active"
                  : "Pyth aged -> SkewOracle truncated TWAP fallback active"
              }
            />
            <span className="text-muted-foreground">Mid s</span>
            <span className="font-semibold">${midUsd.toFixed(2)}</span>
          </div>

          <div className="flex items-center gap-1.5">
            <span className="text-muted-foreground">Res r</span>
            <span className="font-semibold text-primary">
              ${reservationUsd.toFixed(2)}
            </span>
            <span
              className={cn(
                "rounded px-1 text-[10px]",
                reservationShiftBps > 0
                  ? "bg-amber-500/15 text-amber-400"
                  : reservationShiftBps < 0
                    ? "bg-emerald-500/15 text-emerald-400"
                    : "text-muted-foreground"
              )}
            >
              {reservationShiftBps >= 0 ? `-${reservationShiftBps}` : `+${-reservationShiftBps}`} bps
            </span>
          </div>

          <div className="flex items-center gap-2">
            <span className="text-muted-foreground">Inv</span>
            <div className="flex h-2 w-16 overflow-hidden rounded-full bg-muted">
              <div
                className="bg-emerald-500 transition-all"
                style={{ width: `${ethPct}%` }}
              />
              <div
                className="bg-sky-500 transition-all"
                style={{ width: `${usdcPct}%` }}
              />
            </div>
            <span>
              {ethPct}%/{usdcPct}% ({ethSkewBps >= 0 ? `+${ethSkewBps}` : ethSkewBps})
            </span>
          </div>

          <div className="flex items-center gap-1.5">
            <ActivityIcon className="size-3.5 text-muted-foreground" />
            <span className="text-muted-foreground">Vol σ</span>
            <span className="font-semibold">{sigmaBps} bps</span>
            {paused && (
              <span className="ml-1 inline-flex items-center gap-1 rounded bg-rose-500/15 px-1.5 py-0.5 text-[10px] font-semibold text-rose-400">
                <AlertTriangleIcon className="size-3" />
                PAUSED
              </span>
            )}
          </div>
        </div>

        {/* Mode Toggle + Wallet + Theme */}
        <div className="flex items-center gap-2">
          <div
            className="flex items-center rounded-md border border-border bg-muted/60 p-0.5"
            role="group"
            aria-label="Execution Mode"
          >
            <button
              type="button"
              onClick={() => onModeChange("sim")}
              className={cn(
                "rounded px-2.5 py-1 text-xs font-medium transition-colors",
                mode === "sim"
                  ? "bg-primary text-primary-foreground shadow-xs"
                  : "text-muted-foreground hover:text-foreground"
              )}
            >
              Sim Sandbox
            </button>
            <button
              type="button"
              onClick={() => onModeChange("live")}
              className={cn(
                "inline-flex items-center gap-1.5 rounded px-2.5 py-1 text-xs font-medium transition-colors",
                mode === "live"
                  ? "bg-emerald-600 text-white shadow-xs"
                  : "text-muted-foreground hover:text-foreground"
              )}
            >
              <span
                className={cn(
                  "size-1.5 rounded-full",
                  mode === "live"
                    ? isLoadingLive
                      ? "animate-pulse bg-amber-200"
                      : "bg-emerald-200"
                    : "bg-emerald-500"
                )}
              />
              Live Sepolia
            </button>
          </div>

          {wrongChain ? (
            <Button
              size="sm"
              variant="destructive"
              disabled={isSwitching}
              onClick={() => switchChain({ chainId: chain.id })}
            >
              {isSwitching ? "Switching..." : "Switch to 1301"}
            </Button>
          ) : isConnected && address ? (
            <Button
              size="sm"
              variant="outline"
              className="font-mono text-xs"
              onClick={() => disconnect()}
              title="Click to disconnect wallet"
            >
              <ShieldCheckIcon className="mr-1.5 size-3.5 text-emerald-500" />
              {address.slice(0, 6)}…{address.slice(-4)}
            </Button>
          ) : (
            <Button size="sm" variant="outline" onClick={connectPreferred}>
              <WalletIcon className="mr-1.5 size-3.5" />
              Connect
            </Button>
          )}

          <ThemeToggle />
        </div>
      </div>
    </header>
  )
}
