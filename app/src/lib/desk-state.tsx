"use client"

import * as React from "react"

import type { TierKey } from "@/generated/deployments"
import {
  buildDepositQuote,
  buildLeanView,
  buildPosition,
  plainLiquidityError,
  plainSwapError,
  skewBpsFromEthShare,
  type LeanView,
  type PositionView,
  type SwapSide,
} from "@/lib/product-view"
import {
  adjustSimParamsLive,
  createInitialSimState,
  depositSimLiquidity,
  executeSimSwap,
  triggerSimScenario,
  withdrawSimLiquidity,
  type SimState,
  type SimTierState,
} from "@/lib/sim-engine"

export type SwapOutcome = { ok: true } | { ok: false; message: string }

/** What a deposit or withdrawal actually moved, in whole tokens. */
export type LiquidityOutcome =
  | { ok: true; eth: number; usdc: number }
  | { ok: false; message: string }

interface DemoState {
  sim: SimState
  tierKey: TierKey
  tier: SimTierState
  lean: LeanView
  /** The person's share of the selected pool. */
  position: PositionView
  walletEth: number
  walletUsdc: number
  /** True for a moment after a jump in the balance, so visuals can ease into place. */
  easing: boolean
  setTierKey: (key: TierKey) => void
  setEthShare: (pct: number) => void
  swap: (side: SwapSide, amount: number) => SwapOutcome
  /** Adds `ethAmount` ETH plus the matching USDC to the selected pool. */
  deposit: (ethAmount: number) => LiquidityOutcome
  /** Takes back `fractionPct` percent of the person's shares in the selected pool. */
  withdraw: (fractionPct: number) => LiquidityOutcome
  /** Runs the engine's toxic-sell scenario. Returns false when the demo wallet is spent. */
  simulateSelloff: () => boolean
  reset: () => void
}

const DemoStateContext = React.createContext<DemoState | null>(null)

const EASE_MS = 700

/** Toasts for Demo actions share this id, so a new one replaces the last instead of stacking. */
export const DEMO_TOAST_ID = "demo-action"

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
      position: buildPosition(tier),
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
      deposit: (ethAmount) => {
        const quote = buildDepositQuote(tier, ethAmount)
        if (!quote.ok) return { ok: false, message: quote.message }
        const res = depositSimLiquidity(sim, tierKey, quote.usdcAmount, quote.ethAmount)
        if (res.error) return { ok: false, message: plainLiquidityError(res.error) }
        setSim(res.state)
        return {
          ok: true,
          eth: Number(sim.userWeth - res.state.userWeth) / 1e18,
          usdc: Number(sim.userUsdc - res.state.userUsdc) / 1e6,
        }
      },
      withdraw: (fractionPct) => {
        const res = withdrawSimLiquidity(sim, tierKey, fractionPct)
        if (res.error) return { ok: false, message: plainLiquidityError(res.error) }
        setSim(res.state)
        return {
          ok: true,
          eth: Number(res.state.userWeth - sim.userWeth) / 1e18,
          usdc: Number(res.state.userUsdc - sim.userUsdc) / 1e6,
        }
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
