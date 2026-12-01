"use client"

import * as React from "react"
import { AlertTriangle, ExternalLink, RefreshCw } from "lucide-react"
import { useAccount } from "wagmi"

import { ActionTerminal } from "@/components/desk/ActionTerminal"
import { LiveSkewTape } from "@/components/desk/LiveSkewTape"
import { OnboardingPill } from "@/components/desk/OnboardingPill"
import { ReplayScrubber, type SimScenarioId } from "@/components/desk/ReplayScrubber"
import { SkewBookLadder, type LadderDraftOverlay } from "@/components/desk/SkewBookLadder"
import { TelemetryStrip, type AppMode } from "@/components/desk/TelemetryStrip"
import { TierComparison, type TierSummaryCard } from "@/components/desk/TierComparison"
import { Button } from "@/components/ui/button"
import { unichainSepoliaDeployment, type TierKey } from "@/generated/deployments"
import { buildQuoteLadder, type CurveParams } from "@/lib/as-math"
import { addressUrl } from "@/lib/chain"
import {
  adjustSimParamsLive,
  createInitialSimState,
  depositSimLiquidity,
  executeSimSwap,
  getSimMetrics,
  triggerSimScenario,
  tuneSimParams,
  withdrawSimLiquidity,
  type SimState,
} from "@/lib/sim-engine"
import {
  readAllLiveTelemetry,
  readRecentSkewBookEvents,
  readUserBalances,
  type LiveChainTelemetry,
  type LiveUserBalances,
  type OnChainTapeItem,
} from "@/lib/skewbook-chain"

const TIER_ORDER: readonly TierKey[] = ["safe", "balanced", "aggressive"]

export default function Home() {
  const [mode, setMode] = React.useState<AppMode>("sim")
  const [tierKey, setTierKey] = React.useState<TierKey>("balanced")
  const [simState, setSimState] = React.useState<SimState>(() => createInitialSimState(2000))
  const [draftOverlay, setDraftOverlay] = React.useState<LadderDraftOverlay | null>(null)

  const [liveTelemetry, setLiveTelemetry] = React.useState<LiveChainTelemetry | null>(null)
  const [liveBalances, setLiveBalances] = React.useState<LiveUserBalances | null>(null)
  const [liveTape, setLiveTape] = React.useState<OnChainTapeItem[]>([])
  const [isLoadingLive, setIsLoadingLive] = React.useState<boolean>(false)
  const [liveError, setLiveError] = React.useState<string | null>(null)

  const { address, isConnected } = useAccount()

  const refreshLive = React.useCallback(async () => {
    setIsLoadingLive(true)
    setLiveError(null)
    try {
      const [telemetry, events, balances] = await Promise.all([
        readAllLiveTelemetry(),
        readRecentSkewBookEvents(8_000n),
        isConnected && address ? readUserBalances(address, tierKey) : Promise.resolve(null),
      ])
      setLiveTelemetry(telemetry)
      setLiveTape(events)
      setLiveBalances(balances)
    } catch (err) {
      setLiveError(
        err instanceof Error
          ? `Unichain Sepolia RPC error: ${err.message}`
          : "Unable to reach Unichain Sepolia RPC"
      )
    } finally {
      setIsLoadingLive(false)
    }
  }, [address, isConnected, tierKey])

  // Poll Unichain Sepolia every 8s while in Live mode
  React.useEffect(() => {
    if (mode !== "live") return
    let active = true
    const run = async () => {
      if (!active) return
      await refreshLive()
    }
    void Promise.resolve().then(run)
    const timer = window.setInterval(() => {
      void run()
    }, 8_000)
    return () => {
      active = false
      window.clearInterval(timer)
    }
  }, [mode, refreshLive])

  // Compute active desk view cleanly for either Sim Sandbox or Live Sepolia
  const desk = React.useMemo(() => {
    const weth0 = unichainSepoliaDeployment.wethIsCurrency0

    if (mode === "live" && liveTelemetry) {
      const liveTier = liveTelemetry.tiers[tierKey]
      const activeLadder = buildQuoteLadder({
        reserve0: liveTier.reserve0,
        reserve1: liveTier.reserve1,
        sqrtPriceX96: liveTier.oracleSqrtPriceX96,
        params: liveTier.curveParams,
        sigmaBps: liveTier.sigmaBps,
        wethIsCurrency0: weth0,
      })

      const tierCards: TierSummaryCard[] = TIER_ORDER.map((k) => {
        const lt = liveTelemetry.tiers[k]
        const ld = buildQuoteLadder({
          reserve0: lt.reserve0,
          reserve1: lt.reserve1,
          sqrtPriceX96: lt.oracleSqrtPriceX96,
          params: lt.curveParams,
          sigmaBps: lt.sigmaBps,
          wethIsCurrency0: weth0,
        })
        const wethEth = Number(lt.wethReserve) / 1e18
        const usdcUsd = Number(lt.usdcReserve) / 1e6
        return {
          key: k,
          label: lt.label,
          gammaBps: lt.curveParams.gammaBps,
          baseSpreadBps: lt.curveParams.baseSpreadBps,
          halfSpreadBps: ld.halfSpreadBps,
          ethSkewBps: ld.ethSkewBps,
          sigmaBps: lt.sigmaBps,
          tvlUsd: wethEth * ld.midUsd + usdcUsd,
          paused: lt.paused,
          oracleLive: lt.oracleLive,
          reservationUsd: ld.reservationUsd,
        }
      })

      return {
        midUsd: activeLadder.midUsd,
        reservationUsd: activeLadder.reservationUsd,
        reservationShiftBps: activeLadder.reservationShiftBps,
        halfSpreadBps: activeLadder.halfSpreadBps,
        ethSkewBps: activeLadder.ethSkewBps,
        wethReserveEth: Number(liveTier.wethReserve) / 1e18,
        usdcReserveUsd: Number(liveTier.usdcReserve) / 1e6,
        reserve0: liveTier.reserve0,
        reserve1: liveTier.reserve1,
        totalSupply: liveTier.totalSupply,
        sqrtPriceX96: liveTier.oracleSqrtPriceX96,
        sigmaBps: liveTier.sigmaBps,
        curveParams: liveTier.curveParams,
        mandate: liveTier.mandate,
        paused: liveTier.paused,
        oracleLive: liveTier.oracleLive,
        flashblockNumber: Number(liveTelemetry.flashblockNumber),
        levels: activeLadder.levels,
        tierCards,
        userNativeEth: liveBalances?.nativeEth ?? 0n,
        userWeth: liveBalances?.weth ?? 0n,
        userUsdc: liveBalances?.usdc ?? 0n,
        userShares: liveBalances?.shares ?? 0n,
        wethAllowanceRouter: liveBalances?.wethAllowanceRouter ?? 0n,
        usdcAllowanceRouter: liveBalances?.usdcAllowanceRouter ?? 0n,
        wethAllowanceHook: liveBalances?.wethAllowanceHook ?? 0n,
        usdcAllowanceHook: liveBalances?.usdcAllowanceHook ?? 0n,
      }
    }

    const simTier = simState.tiers[tierKey]
    const metrics = getSimMetrics(simTier)
    const tierCards: TierSummaryCard[] = TIER_ORDER.map((k) => {
      const st = simState.tiers[k]
      const mt = getSimMetrics(st)
      return {
        key: k,
        label: st.label,
        gammaBps: st.curveParams.gammaBps,
        baseSpreadBps: st.curveParams.baseSpreadBps,
        halfSpreadBps: mt.halfSpreadBps,
        ethSkewBps: mt.ethSkewBps,
        sigmaBps: st.sigmaBps,
        tvlUsd: mt.wethReserveEth * mt.midUsd + mt.usdcReserveUsd,
        paused: st.paused,
        oracleLive: st.oracleLive,
        reservationUsd: mt.reservationUsd,
      }
    })

    return {
      midUsd: metrics.midUsd,
      reservationUsd: metrics.reservationUsd,
      reservationShiftBps: metrics.reservationShiftBps,
      halfSpreadBps: metrics.halfSpreadBps,
      ethSkewBps: metrics.ethSkewBps,
      wethReserveEth: metrics.wethReserveEth,
      usdcReserveUsd: metrics.usdcReserveUsd,
      reserve0: simTier.reserve0,
      reserve1: simTier.reserve1,
      totalSupply: simTier.totalSupply,
      sqrtPriceX96: simTier.oracleSqrtPriceX96,
      sigmaBps: simTier.sigmaBps,
      curveParams: simTier.curveParams,
      mandate: simTier.mandate,
      paused: simTier.paused,
      oracleLive: simTier.oracleLive,
      flashblockNumber: simState.flashblock,
      levels: metrics.levels,
      tierCards,
      userNativeEth: 10n * 10n ** 18n,
      userWeth: simState.userWeth,
      userUsdc: simState.userUsdc,
      userShares: simTier.userShares,
      wethAllowanceRouter: 0n,
      usdcAllowanceRouter: 0n,
      wethAllowanceHook: 0n,
      usdcAllowanceHook: 0n,
    }
  }, [mode, liveTelemetry, liveBalances, simState, tierKey])

  // Sim mutation callbacks cleanly encapsulated
  const handleExecuteSimSwap = (side: "sellEth" | "buyEth", amountHuman: number) => {
    const res = executeSimSwap(simState, tierKey, side, amountHuman)
    if (res.error) return { ok: false, error: res.error }
    setSimState(res.state)
    return { ok: true }
  }

  const handleClaimSimFaucet = () => {
    setSimState((prev) => {
      const nextFb = prev.flashblock + 1
      return {
        ...prev,
        flashblock: nextFb,
        userWeth: prev.userWeth + 10n * 10n ** 18n,
        userUsdc: prev.userUsdc + 20_000n * 10n ** 6n,
        tape: [
          {
            id: `sim-faucet-${nextFb}`,
            kind: "Deposit" as const,
            tierKey,
            flashblock: nextFb,
            summary: "Faucet claimed +10.00 mWETH + 20,000 mUSDC",
          },
          ...prev.tape,
        ].slice(0, 30),
      }
    })
  }

  const handleDepositSim = (usdcAmtHuman: number, wethAmtHuman: number) => {
    const res = depositSimLiquidity(simState, tierKey, usdcAmtHuman, wethAmtHuman)
    if (res.error) return { ok: false, error: res.error }
    setSimState(res.state)
    return { ok: true }
  }

  const handleWithdrawSim = (fractionPct: number) => {
    const res = withdrawSimLiquidity(simState, tierKey, fractionPct)
    if (res.error) return { ok: false, error: res.error }
    setSimState(res.state)
    return { ok: true }
  }

  const handleTuneSimParams = (next: CurveParams, viaIntent: boolean) => {
    const res = tuneSimParams(simState, tierKey, next, viaIntent)
    if (res.error) return { ok: false, error: res.error }
    setSimState(res.state)
    return { ok: true }
  }

  const handleTestSimTune = (badParams: CurveParams): string | null => {
    const res = tuneSimParams(simState, tierKey, badParams, false)
    return res.error ?? null
  }

  const handleAdjustSim = (patch: {
    targetSkewEthRatioBps?: number
    gammaBps?: number
    sigmaBps?: number
    baseSpreadBps?: number
  }) => {
    setSimState((prev) => adjustSimParamsLive(prev, tierKey, patch))
  }

  const handleTriggerScenario = (scenario: SimScenarioId) => {
    setSimState((prev) => triggerSimScenario(prev, tierKey, scenario))
  }

  const activeTierDeployment =
    unichainSepoliaDeployment.tiers.find((t) => t.key === tierKey) ??
    unichainSepoliaDeployment.tiers[1]

  return (
    <div className="min-h-screen bg-background text-foreground">
      <TelemetryStrip
        mode={mode}
        onModeChange={setMode}
        tierKey={tierKey}
        onTierChange={setTierKey}
        midUsd={desk.midUsd}
        reservationUsd={desk.reservationUsd}
        reservationShiftBps={desk.reservationShiftBps}
        ethSkewBps={desk.ethSkewBps}
        sigmaBps={desk.sigmaBps}
        flashblockNumber={desk.flashblockNumber}
        oracleLive={desk.oracleLive}
        paused={desk.paused}
        isLoadingLive={isLoadingLive}
      />

      <main className="mx-auto max-w-[1440px] space-y-4 px-4 py-4">
        {mode === "live" && liveError && (
          <div className="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-rose-500/40 bg-rose-500/10 px-3.5 py-2 text-xs text-rose-200">
            <span className="flex items-center gap-2">
              <AlertTriangle className="size-4 text-rose-400" />
              {liveError}
            </span>
            <div className="flex items-center gap-2">
              <Button size="sm" variant="outline" onClick={() => void refreshLive()}>
                <RefreshCw className="mr-1 size-3" />
                Retry RPC
              </Button>
              <Button size="sm" variant="secondary" onClick={() => setMode("sim")}>
                Fallback to Sim Sandbox
              </Button>
            </div>
          </div>
        )}

        <OnboardingPill />

        {/* Core Trading Desk: ~62% SkewBook Ladder & Replay | ~38% Action Terminal */}
        <div className="grid gap-4 lg:grid-cols-[minmax(0,1.58fr)_minmax(340px,1fr)] lg:items-start">
          <div className="min-w-0 space-y-4">
            <SkewBookLadder
              midUsd={desk.midUsd}
              reservationUsd={desk.reservationUsd}
              reservationShiftBps={desk.reservationShiftBps}
              halfSpreadBps={desk.halfSpreadBps}
              ethSkewBps={desk.ethSkewBps}
              wethReserveEth={desk.wethReserveEth}
              usdcReserveUsd={desk.usdcReserveUsd}
              levels={desk.levels}
              oracleLive={desk.oracleLive}
              draftOverlay={draftOverlay}
            />

            <ReplayScrubber
              mode={mode}
              onSwitchToSim={() => setMode("sim")}
              tierKey={tierKey}
              ethSkewBps={desk.ethSkewBps}
              gammaBps={desk.curveParams.gammaBps}
              sigmaBps={desk.sigmaBps}
              baseSpreadBps={desk.curveParams.baseSpreadBps}
              oracleLive={desk.oracleLive}
              onAdjustSim={handleAdjustSim}
              onTriggerScenario={handleTriggerScenario}
            />
          </div>

          <div className="min-w-0 lg:sticky lg:top-16">
            <ActionTerminal
              mode={mode}
              tierKey={tierKey}
              midUsd={desk.midUsd}
              reserve0={desk.reserve0}
              reserve1={desk.reserve1}
              totalSupply={desk.totalSupply}
              sqrtPriceX96={desk.sqrtPriceX96}
              sigmaBps={desk.sigmaBps}
              curveParams={desk.curveParams}
              mandate={desk.mandate}
              paused={desk.paused}
              oracleLive={desk.oracleLive}
              userNativeEth={desk.userNativeEth}
              userWeth={desk.userWeth}
              userUsdc={desk.userUsdc}
              userShares={desk.userShares}
              wethAllowanceRouter={desk.wethAllowanceRouter}
              usdcAllowanceRouter={desk.usdcAllowanceRouter}
              wethAllowanceHook={desk.wethAllowanceHook}
              usdcAllowanceHook={desk.usdcAllowanceHook}
              onExecuteSimSwap={handleExecuteSimSwap}
              onClaimSimFaucet={handleClaimSimFaucet}
              onDepositSim={handleDepositSim}
              onWithdrawSim={handleWithdrawSim}
              onTuneSimParams={handleTuneSimParams}
              onTogglePauseSim={() => handleTriggerScenario("toggle-pause")}
              onTestSimTune={handleTestSimTune}
              onLiveTxConfirmed={refreshLive}
              onDraftOverlayChange={setDraftOverlay}
            />
          </div>
        </div>

        <TierComparison
          tiers={desk.tierCards}
          activeTierKey={tierKey}
          onSelectTier={setTierKey}
        />

        <LiveSkewTape
          mode={mode}
          simTape={simState.tape}
          liveTape={liveTape}
          isLoadingLive={isLoadingLive}
          onSelectTier={setTierKey}
        />

        {/* Verified Unichain Sepolia Deployment Footer */}
        <footer className="flex flex-wrap items-center justify-between gap-3 border-t border-border/60 pt-3 pb-6 font-mono text-[11px] text-muted-foreground">
          <span>
            SkewBook · Uniswap v4 Avellaneda–Stoikov Inventory-Skew Hook · Unichain Sepolia (1301)
          </span>
          <div className="flex flex-wrap items-center gap-3">
            <a
              href={addressUrl(activeTierDeployment.hook)}
              target="_blank"
              rel="noreferrer"
              className="inline-flex items-center gap-1 hover:text-foreground hover:underline"
            >
              Hook ({activeTierDeployment.key}) <ExternalLink className="size-3" />
            </a>
            <a
              href={addressUrl(unichainSepoliaDeployment.router)}
              target="_blank"
              rel="noreferrer"
              className="inline-flex items-center gap-1 hover:text-foreground hover:underline"
            >
              Router <ExternalLink className="size-3" />
            </a>
            <a
              href={addressUrl(unichainSepoliaDeployment.factory)}
              target="_blank"
              rel="noreferrer"
              className="inline-flex items-center gap-1 hover:text-foreground hover:underline"
            >
              Factory <ExternalLink className="size-3" />
            </a>
            <a
              href={addressUrl(unichainSepoliaDeployment.faucet)}
              target="_blank"
              rel="noreferrer"
              className="inline-flex items-center gap-1 hover:text-foreground hover:underline"
            >
              Faucet <ExternalLink className="size-3" />
            </a>
          </div>
        </footer>
      </main>
    </div>
  )
}
