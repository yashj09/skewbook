"use client"

import * as React from "react"

import type { TierKey } from "@/generated/deployments"
import {
  buildLeanView,
  plainSwapError,
  skewBpsFromEthShare,
  type LeanView,
  type SwapSide,
} from "@/lib/product-view"
import {
  adjustSimParamsLive,
  createInitialSimState,
  executeSimSwap,
  triggerSimScenario,
  type SimState,
  type SimTierState,
} from "@/lib/sim-engine"

export type SwapOutcome = { ok: true } | { ok: false; message: string }

interface DemoState {
  sim: SimState
  tierKey: TierKey
  tier: SimTierState
  lean: LeanView
  walletEth: number
  walletUsdc: number
  /** True for a moment after a jump in the balance, so visuals can ease into place. */
  easing: boolean
  setTierKey: (key: TierKey) => void
  setEthShare: (pct: number) => void
  swap: (side: SwapSide, amount: number) => SwapOutcome
  /** Runs the engine's toxic-sell scenario. Returns false when the demo wallet is spent. */
  simulateSelloff: () => boolean
  reset: () => void
}

const DemoStateContext = React.createContext<DemoState | null>(null)

const EASE_MS = 700

/** Demo-mode state shared by the product blocks: one sim engine, one selected pool. */
export function DemoStateProvider({ children }: { children: React.ReactNode }) {
  const [sim, setSim] = React.useState<SimState>(() => createInitialSimState(2000))
  const [tierKey, setTierKey] = React.useState<TierKey>("balanced")
  const [easing, setEasing] = React.useState(false)
  const easeTimer = React.useRef<number | null>(null)

  const ease = React.useCallback(() => {
    setEasing(true)
    if (easeTimer.current !== null) window.clearTimeout(easeTimer.current)
    easeTimer.current = window.setTimeout(() => setEasing(false), EASE_MS)
  }, [])

  React.useEffect(
    () => () => {
      if (easeTimer.current !== null) window.clearTimeout(easeTimer.current)
    },
    []
  )

  const value = React.useMemo<DemoState>(() => {
    const tier = sim.tiers[tierKey]
    return {
      sim,
      tierKey,
      tier,
      lean: buildLeanView(tier),
      walletEth: Number(sim.userWeth) / 1e18,
      walletUsdc: Number(sim.userUsdc) / 1e6,
      easing,
      setTierKey,
      setEthShare: (pct) =>
        setSim((prev) =>
          adjustSimParamsLive(prev, tierKey, {
            targetSkewEthRatioBps: skewBpsFromEthShare(pct),
          })
        ),
      swap: (side, amount) => {
        const res = executeSimSwap(sim, tierKey, side, amount)
        if (res.error) return { ok: false, message: plainSwapError(res.error) }
        ease()
        setSim(res.state)
        return { ok: true }
      },
      simulateSelloff: () => {
        const next = triggerSimScenario(sim, tierKey, "toxic-sell")
        if (next === sim) return false
        ease()
        setSim(next)
        return true
      },
      reset: () => {
        ease()
        setSim((prev) => triggerSimScenario(prev, tierKey, "reset"))
      },
    }
  }, [sim, tierKey, easing, ease])

  return <DemoStateContext.Provider value={value}>{children}</DemoStateContext.Provider>
}

export function useDemoState(): DemoState {
  const ctx = React.useContext(DemoStateContext)
  if (!ctx) throw new Error("useDemoState must be used inside DemoStateProvider")
  return ctx
}
