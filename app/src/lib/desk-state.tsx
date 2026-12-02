"use client"

import * as React from "react"
import type { Address } from "viem"
import { useConnection } from "wagmi"

import type { TierKey } from "@/generated/deployments"
import type { CurveParams } from "@/lib/as-math"
import { chain } from "@/lib/chain"
import {
  TIER_ORDER,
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
  tuneSimParams,
  withdrawSimLiquidity,
  type SimState,
  type SimTierState,
} from "@/lib/sim-engine"
import {
  readAllLiveTelemetry,
  readSkewBookEventsBetween,
  readUserBalances,
  type LiveChainTelemetry,
  type LiveUserBalances,
  type OnChainTapeItem,
} from "@/lib/skewbook-chain"
import { tierFromSnapshot } from "@/lib/testnet"

export type Mode = "demo" | "testnet"

export type Outcome = { ok: true } | { ok: false; message: string }

/** What a deposit or withdrawal actually moved, in whole tokens. */
export type LiquidityOutcome =
  | { ok: true; eth: number; usdc: number }
  | { ok: false; message: string }

export type StressScenario = "toxic-sell" | "vol-spike" | "toggle-stale" | "reset"

/** One pool as the views read it: the engine's shape plus the lean and the person's share. */
export interface PoolView {
  tier: SimTierState
  lean: LeanView
  position: PositionView
}

export interface LiveState {
  telemetry: LiveChainTelemetry | null
  balances: LiveUserBalances | null
  /** Pool events found so far, newest first. */
  tape: OnChainTapeItem[]
  /** The blocks the tape has read, oldest and newest; null before the first scan lands. */
  tapeRange: { from: bigint; to: bigint } | null
  loading: boolean
  /** The last read failed; the views keep the previous numbers while this is set. */
  error: string | null
  refresh: () => Promise<void>
  /** Reads the TAPE_LOOKBACK_BLOCKS before the oldest block read so far. */
  loadEarlier: () => Promise<void>
  loadingEarlier: boolean
}

export interface DemoActions {
  setEthShare: (pct: number) => void
  swap: (side: SwapSide, amount: number) => Outcome
  /** Adds `ethAmount` ETH plus the matching USDC to the selected pool. */
  deposit: (ethAmount: number) => LiquidityOutcome
  /** Takes back `fractionPct` percent of the person's shares in the selected pool. */
  withdraw: (fractionPct: number) => LiquidityOutcome
  /** Runs one of the engine's stress scenarios. Returns false when nothing changed. */
  stress: (scenario: StressScenario) => boolean
  /** Sets how hard the pool leans and how volatile the market is, directly. */
  adjust: (patch: { gammaBps?: number; sigmaBps?: number }) => void
  /** A curator tune, checked against the mandate. Returns the mandate's error, if any. */
  tune: (next: CurveParams, viaIntent: boolean) => Outcome
  /** Checks a tune against the mandate without applying it. Returns the error, or null if it would pass. */
  checkTune: (next: CurveParams) => string | null
  togglePause: () => void
}

interface Desk {
  mode: Mode
  setMode: (mode: Mode) => void
  tierKey: TierKey
  setTierKey: (key: TierKey) => void
  /** The selected pool in the current mode; null in Testnet until the first read lands. */
  pool: PoolView | null
  /** All three pools in the current mode, in TIER_ORDER. */
  pools: Record<TierKey, SimTierState> | null
  /** The Demo pool, whatever the mode: the landing page always shows the demo. */
  demoPool: PoolView
  sim: SimState
  walletEth: number
  walletUsdc: number
  /** True for a moment after a jump in the balance, so visuals can ease into place. */
  easing: boolean
  demo: DemoActions
  live: LiveState
  wallet: { address: Address | undefined; connected: boolean; rightChain: boolean }
}

const DeskContext = React.createContext<Desk | null>(null)

const EASE_MS = 700
const POLL_MS = 8_000
export const TAPE_LOOKBACK_BLOCKS = 8_000n
const TAPE_LIMIT = 100

function mergeTape(current: OnChainTapeItem[], found: OnChainTapeItem[]): OnChainTapeItem[] {
  const byId = new Map(current.map((item) => [item.id, item]))
  for (const item of found) byId.set(item.id, item)
  return [...byId.values()]
    .sort((a, b) => Number(b.blockNumber - a.blockNumber))
    .slice(0, TAPE_LIMIT)
}

/** Toasts for actions share this id, so a new one replaces the last instead of stacking. */
export const ACTION_TOAST_ID = "desk-action"

function poolView(tier: SimTierState): PoolView {
  return { tier, lean: buildLeanView(tier), position: buildPosition(tier) }
}

/** The Demo and Testnet state of the product, shared by every route. */
export function DeskProvider({ children }: { children: React.ReactNode }) {
  const [mode, setMode] = React.useState<Mode>("demo")
  const [sim, setSim] = React.useState<SimState>(() => createInitialSimState(2000))
  const [tierKey, setTierKey] = React.useState<TierKey>("balanced")
  const [easing, setEasing] = React.useState(false)
  const easeTimer = React.useRef<number | null>(null)

  const [telemetry, setTelemetry] = React.useState<LiveChainTelemetry | null>(null)
  const [balances, setBalances] = React.useState<LiveUserBalances | null>(null)
  const [tape, setTape] = React.useState<OnChainTapeItem[]>([])
  const [tapeRange, setTapeRange] = React.useState<{ from: bigint; to: bigint } | null>(null)
  const tapeRangeRef = React.useRef<{ from: bigint; to: bigint } | null>(null)
  const [loading, setLoading] = React.useState(false)
  const [loadingEarlier, setLoadingEarlier] = React.useState(false)
  const [liveError, setLiveError] = React.useState<string | null>(null)

  const { address, chainId, isConnected } = useConnection()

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

  const setRange = React.useCallback((range: { from: bigint; to: bigint }) => {
    tapeRangeRef.current = range
    setTapeRange(range)
  }, [])

  // Ported from the old desk: one read of all three pools and, with a wallet, its balances and
  // allowances for the selected pool. The tape then reads only the blocks it has not seen yet
  // (the public RPC caps log ranges and rate-limits bursts); a failed tape read is retried on
  // the next poll from the same block.
  const refresh = React.useCallback(async () => {
    setLoading(true)
    try {
      const [nextTelemetry, nextBalances] = await Promise.all([
        readAllLiveTelemetry(),
        isConnected && address ? readUserBalances(address, tierKey) : Promise.resolve(null),
      ])
      setTelemetry(nextTelemetry)
      setBalances(nextBalances)
      setLiveError(null)

      const latest = nextTelemetry.blockNumber
      const range = tapeRangeRef.current
      const from = range
        ? range.to + 1n
        : latest >= TAPE_LOOKBACK_BLOCKS
          ? latest - TAPE_LOOKBACK_BLOCKS + 1n
          : 0n
      if (from <= latest) {
        const found = await readSkewBookEventsBetween(from, latest).catch(() => null)
        if (found) {
          setTape((current) => mergeTape(current, found))
          setRange({ from: range?.from ?? from, to: latest })
        }
      }
    } catch (err) {
      setLiveError(
        err instanceof Error && err.message
          ? err.message.split("\n")[0]
          : "Unichain Sepolia did not answer."
      )
    } finally {
      setLoading(false)
    }
  }, [address, isConnected, tierKey, setRange])

  const loadEarlier = React.useCallback(async () => {
    const range = tapeRangeRef.current
    if (!range || range.from === 0n) return
    setLoadingEarlier(true)
    try {
      const from = range.from > TAPE_LOOKBACK_BLOCKS ? range.from - TAPE_LOOKBACK_BLOCKS : 0n
      const found = await readSkewBookEventsBetween(from, range.from - 1n)
      setTape((current) => mergeTape(current, found))
      setRange({ from, to: tapeRangeRef.current?.to ?? range.to })
    } finally {
      setLoadingEarlier(false)
    }
  }, [setRange])

  // Poll Unichain Sepolia every 8 s while in Testnet mode.
  React.useEffect(() => {
    if (mode !== "testnet") return
    let active = true
    const run = () => {
      if (active) void refresh()
    }
    void Promise.resolve().then(run)
    const timer = window.setInterval(run, POLL_MS)
    return () => {
      active = false
      window.clearInterval(timer)
    }
  }, [mode, refresh])

  const value = React.useMemo<Desk>(() => {
    const demoPool = poolView(sim.tiers[tierKey])

    let pools: Record<TierKey, SimTierState> | null = sim.tiers
    if (mode === "testnet") {
      pools = telemetry
        ? (Object.fromEntries(
            TIER_ORDER.map((key) => [
              key,
              tierFromSnapshot(
                telemetry.tiers[key],
                key === tierKey ? (balances?.shares ?? 0n) : 0n
              ),
            ])
          ) as Record<TierKey, SimTierState>)
        : null
    }
    const pool = pools ? (mode === "demo" ? demoPool : poolView(pools[tierKey])) : null

    const walletEth =
      mode === "demo" ? Number(sim.userWeth) / 1e18 : Number(balances?.weth ?? 0n) / 1e18
    const walletUsdc =
      mode === "demo" ? Number(sim.userUsdc) / 1e6 : Number(balances?.usdc ?? 0n) / 1e6

    const tier = sim.tiers[tierKey]
    const demo: DemoActions = {
      setEthShare: (pct) =>
        setSim((prev) =>
          adjustSimParamsLive(prev, tierKey, { targetSkewEthRatioBps: skewBpsFromEthShare(pct) })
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
      stress: (scenario) => {
        const next =
          scenario === "reset"
            ? createInitialSimState(2000)
            : triggerSimScenario(sim, tierKey, scenario)
        if (next === sim) return false
        ease()
        setSim(next)
        return true
      },
      adjust: (patch) => setSim((prev) => adjustSimParamsLive(prev, tierKey, patch)),
      tune: (next, viaIntent) => {
        const res = tuneSimParams(sim, tierKey, next, viaIntent)
        if (res.error) return { ok: false, message: res.error }
        ease()
        setSim(res.state)
        return { ok: true }
      },
      checkTune: (next) => tuneSimParams(sim, tierKey, next, false).error ?? null,
      togglePause: () => setSim((prev) => triggerSimScenario(prev, tierKey, "toggle-pause")),
    }

    return {
      mode,
      setMode,
      tierKey,
      setTierKey,
      pool,
      pools,
      demoPool,
      sim,
      walletEth,
      walletUsdc,
      easing,
      demo,
      live: {
        telemetry,
        balances,
        tape,
        tapeRange,
        loading,
        error: liveError,
        refresh,
        loadEarlier,
        loadingEarlier,
      },
      wallet: { address, connected: isConnected, rightChain: chainId === chain.id },
    }
  }, [
    mode,
    sim,
    tierKey,
    telemetry,
    balances,
    tape,
    tapeRange,
    loading,
    loadingEarlier,
    liveError,
    refresh,
    loadEarlier,
    easing,
    ease,
    address,
    isConnected,
    chainId,
  ])

  return <DeskContext.Provider value={value}>{children}</DeskContext.Provider>
}

export function useDesk(): Desk {
  const ctx = React.useContext(DeskContext)
  if (!ctx) throw new Error("useDesk must be used inside DeskProvider")
  return ctx
}
