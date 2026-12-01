"use client"

import * as React from "react"
import { ArrowDownUp, PiggyBank, ShieldCheck, Wallet } from "lucide-react"

import { CuratorTab, type MandateBounds } from "@/components/desk/CuratorTab"
import type { LadderDraftOverlay } from "@/components/desk/SkewBookLadder"
import { SwapTab } from "@/components/desk/SwapTab"
import { VaultTab } from "@/components/desk/VaultTab"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import type { TierKey } from "@/generated/deployments"
import type { CurveParams } from "@/lib/as-math"

export interface ActionTerminalProps {
  mode: "sim" | "live"
  tierKey: TierKey
  midUsd: number
  reserve0: bigint
  reserve1: bigint
  totalSupply: bigint
  sqrtPriceX96: bigint
  sigmaBps: number
  curveParams: CurveParams
  mandate: MandateBounds
  paused: boolean
  oracleLive: boolean
  userNativeEth: bigint
  userWeth: bigint
  userUsdc: bigint
  userShares: bigint
  wethAllowanceRouter: bigint
  usdcAllowanceRouter: bigint
  wethAllowanceHook: bigint
  usdcAllowanceHook: bigint
  onExecuteSimSwap: (
    side: "sellEth" | "buyEth",
    amountHuman: number
  ) => { ok: boolean; error?: string }
  onClaimSimFaucet: () => void
  onDepositSim: (usdcAmtHuman: number, wethAmtHuman: number) => { ok: boolean; error?: string }
  onWithdrawSim: (fractionPct: number) => { ok: boolean; error?: string }
  onTuneSimParams: (next: CurveParams, viaIntent: boolean) => { ok: boolean; error?: string }
  onTogglePauseSim: () => void
  onTestSimTune: (badParams: CurveParams) => string | null
  onLiveTxConfirmed: () => Promise<void> | void
  onDraftOverlayChange: (overlay: LadderDraftOverlay | null) => void
}

export function ActionTerminal({
  mode,
  tierKey,
  midUsd,
  reserve0,
  reserve1,
  totalSupply,
  sqrtPriceX96,
  sigmaBps,
  curveParams,
  mandate,
  paused,
  oracleLive,
  userNativeEth,
  userWeth,
  userUsdc,
  userShares,
  wethAllowanceRouter,
  usdcAllowanceRouter,
  wethAllowanceHook,
  usdcAllowanceHook,
  onExecuteSimSwap,
  onClaimSimFaucet,
  onDepositSim,
  onWithdrawSim,
  onTuneSimParams,
  onTogglePauseSim,
  onTestSimTune,
  onLiveTxConfirmed,
  onDraftOverlayChange,
}: ActionTerminalProps) {
  const [activeTab, setActiveTab] = React.useState<"swap" | "vault" | "curator">("swap")

  return (
    <aside
      aria-label="Execution and curation terminal"
      className="flex flex-col rounded-xl border border-border/80 bg-card/85 p-3.5 shadow-sm backdrop-blur-sm"
    >
      {/* Active Wallet / Sim Balance Strip */}
      <div className="mb-3 flex flex-wrap items-center justify-between gap-2 rounded-lg border border-border/60 bg-background/50 px-2.5 py-1.5 font-mono text-[11px] tabular-nums">
        <span className="inline-flex items-center gap-1.5 text-muted-foreground">
          <Wallet className="size-3.5 text-primary" />
          {mode === "sim" ? "Sim Wallet" : "Wallet"}
        </span>
        <div className="flex flex-wrap items-center gap-3">
          <span>
            <strong className="text-foreground">{(Number(userWeth) / 1e18).toFixed(2)}</strong>{" "}
            <span className="text-muted-foreground">mWETH</span>
          </span>
          <span>
            <strong className="text-foreground">
              ${Math.round(Number(userUsdc) / 1e6).toLocaleString()}
            </strong>{" "}
            <span className="text-muted-foreground">mUSDC</span>
          </span>
          {mode === "live" && (
            <span>
              <strong className="text-foreground">
                {(Number(userNativeEth) / 1e18).toFixed(3)}
              </strong>{" "}
              <span className="text-muted-foreground">ETH</span>
            </span>
          )}
        </div>
      </div>

      <Tabs
        value={activeTab}
        onValueChange={(v) => setActiveTab(v as "swap" | "vault" | "curator")}
        className="gap-3"
      >
        <TabsList className="grid h-8 w-full grid-cols-3 bg-muted/70">
          <TabsTrigger value="swap" className="text-xs font-medium">
            <ArrowDownUp className="size-3.5" />
            <span>Swap</span>
          </TabsTrigger>
          <TabsTrigger value="vault" className="text-xs font-medium">
            <PiggyBank className="size-3.5" />
            <span>Vault (LP)</span>
          </TabsTrigger>
          <TabsTrigger value="curator" className="text-xs font-medium">
            <ShieldCheck className="size-3.5" />
            <span>Curator</span>
          </TabsTrigger>
        </TabsList>

        <TabsContent value="swap" className="mt-0">
          <SwapTab
            mode={mode}
            tierKey={tierKey}
            midUsd={midUsd}
            reserve0={reserve0}
            reserve1={reserve1}
            sqrtPriceX96={sqrtPriceX96}
            sigmaBps={sigmaBps}
            curveParams={curveParams}
            paused={paused}
            oracleLive={oracleLive}
            userNativeEth={userNativeEth}
            userWeth={userWeth}
            userUsdc={userUsdc}
            wethAllowanceRouter={wethAllowanceRouter}
            usdcAllowanceRouter={usdcAllowanceRouter}
            onExecuteSimSwap={onExecuteSimSwap}
            onLiveTxConfirmed={onLiveTxConfirmed}
            onDraftOverlayChange={onDraftOverlayChange}
            onGoToVaultTab={() => setActiveTab("vault")}
          />
        </TabsContent>

        <TabsContent value="vault" className="mt-0">
          <VaultTab
            mode={mode}
            tierKey={tierKey}
            midUsd={midUsd}
            reserve0={reserve0}
            reserve1={reserve1}
            totalSupply={totalSupply}
            userShares={userShares}
            userWeth={userWeth}
            userUsdc={userUsdc}
            wethAllowanceHook={wethAllowanceHook}
            usdcAllowanceHook={usdcAllowanceHook}
            paused={paused}
            onClaimSimFaucet={onClaimSimFaucet}
            onDepositSim={onDepositSim}
            onWithdrawSim={onWithdrawSim}
            onLiveTxConfirmed={onLiveTxConfirmed}
          />
        </TabsContent>

        <TabsContent value="curator" className="mt-0">
          <CuratorTab
            mode={mode}
            tierKey={tierKey}
            curveParams={curveParams}
            mandate={mandate}
            paused={paused}
            onTuneSimParams={onTuneSimParams}
            onTogglePauseSim={onTogglePauseSim}
            onTestSimTune={onTestSimTune}
            onLiveTxConfirmed={onLiveTxConfirmed}
          />
        </TabsContent>
      </Tabs>
    </aside>
  )
}
