"use client"

import * as React from "react"
import {
  ArrowDownUp,
  CheckCircle2,
  ExternalLink,
  Fuel,
  Loader2,
  ShieldAlert,
  Sparkles,
  Wallet,
} from "lucide-react"
import { maxUint256, type Hex } from "viem"
import { useAccount, useConnect, useSwitchChain, useWriteContract } from "wagmi"

import type { LadderDraftOverlay } from "@/components/desk/SkewBookLadder"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { demoTokenAbi, pythAbi, skewBookRouterAbi } from "@/generated/abis"
import { unichainSepoliaDeployment, type TierKey } from "@/generated/deployments"
import {
  quoteSwap,
  reservationShiftBps as computeShiftBps,
  varianceFactorWad,
  type CurveParams,
} from "@/lib/as-math"
import { browserWalletId } from "@/lib/browser-wallet"
import { chain, txUrl } from "@/lib/chain"
import { fetchLatestPythEthUsd } from "@/lib/pyth"
import {
  decodeSkewBookError,
  getTierConfig,
  quoteLiveTierViaV4Quoter,
  sepoliaPublicClient,
} from "@/lib/skewbook-chain"
import { cn } from "@/lib/utils"

// TickMath bounds from v4-core TickMath.sol (+1 / -1)
const MIN_SQRT_PRICE_LIMIT = 4295128740n
const MAX_SQRT_PRICE_LIMIT = 1461446703485210103287273052203988822378723970341n

export interface SwapTabProps {
  mode: "sim" | "live"
  tierKey: TierKey
  midUsd: number
  reserve0: bigint
  reserve1: bigint
  sqrtPriceX96: bigint
  sigmaBps: number
  curveParams: CurveParams
  paused: boolean
  oracleLive: boolean
  userNativeEth: bigint
  userWeth: bigint
  userUsdc: bigint
  wethAllowanceRouter: bigint
  usdcAllowanceRouter: bigint
  onExecuteSimSwap: (
    side: "sellEth" | "buyEth",
    amountHuman: number
  ) => { ok: boolean; error?: string }
  onLiveTxConfirmed: () => Promise<void> | void
  onDraftOverlayChange: (overlay: LadderDraftOverlay | null) => void
  onGoToVaultTab?: () => void
}

const SELL_PRESETS = ["0.5", "1", "2.5", "5"] as const
const BUY_PRESETS = ["500", "1000", "2500", "5000"] as const

function parseHumanAmount(input: string, decimals: number): bigint {
  const clean = input.trim()
  if (!clean || !/^\d+(\.\d+)?$/.test(clean)) return 0n
  const [whole, frac = ""] = clean.split(".")
  const fracPadded = (frac + "0".repeat(decimals)).slice(0, decimals)
  return BigInt(whole) * 10n ** BigInt(decimals) + BigInt(fracPadded)
}

export function SwapTab({
  mode,
  tierKey,
  midUsd,
  reserve0,
  reserve1,
  sqrtPriceX96,
  sigmaBps,
  curveParams,
  paused,
  oracleLive,
  userNativeEth,
  userWeth,
  userUsdc,
  wethAllowanceRouter,
  usdcAllowanceRouter,
  onExecuteSimSwap,
  onLiveTxConfirmed,
  onDraftOverlayChange,
  onGoToVaultTab,
}: SwapTabProps) {
  const [side, setSide] = React.useState<"sellEth" | "buyEth">("sellEth")
  const [amountInput, setAmountInput] = React.useState<string>("1")
  const [txBusy, setTxBusy] = React.useState<string | null>(null)
  const [statusMsg, setStatusMsg] = React.useState<{
    kind: "ok" | "err"
    text: string
    hash?: Hex
  } | null>(null)
  const [quoterResult, setQuoterResult] = React.useState<{
    key: string
    amountOut: bigint
    gasEstimate: bigint
  } | null>(null)

  const { address, chainId, isConnected } = useAccount()
  const { connect, connectors } = useConnect()
  const { switchChainAsync } = useSwitchChain()
  const { writeContractAsync } = useWriteContract()

  const weth0 = unichainSepoliaDeployment.wethIsCurrency0
  // On Unichain Sepolia: currency0 = DemoUSDC (6dp), currency1 = DemoWETH (18dp).
  // sellEth sends WETH -> USDC (zeroForOne = weth0); buyEth sends USDC -> WETH (zeroForOne = !weth0).
  const zeroForOne = side === "sellEth" ? weth0 : !weth0
  const inDecimals = side === "sellEth" ? 18 : 6
  const outDecimals = side === "sellEth" ? 6 : 18
  const inSymbol = side === "sellEth" ? "mWETH" : "mUSDC"
  const outSymbol = side === "sellEth" ? "mUSDC" : "mWETH"
  const amountInRaw = parseHumanAmount(amountInput, inDecimals)
  const amountNum = Number(amountInput) || 0

  const localQuote = React.useMemo(() => {
    if (paused) {
      return { ok: false as const, error: "Paused() — swaps halted; LP exit remains ungated" }
    }
    if (amountInRaw <= 0n || sqrtPriceX96 <= 0n) {
      return { ok: false as const, error: "Enter a swap size above zero" }
    }
    try {
      const q = quoteSwap(
        reserve0,
        reserve1,
        sqrtPriceX96,
        curveParams,
        sigmaBps,
        zeroForOne,
        -amountInRaw
      )
      const inHuman = Number(q.amountIn) / 10 ** inDecimals
      const outHuman = Number(q.amountOut) / 10 ** outDecimals
      const execPriceUsd = side === "sellEth" ? outHuman / inHuman : inHuman / outHuman

      // Passive v3 +/-5 bps constant-mid reference baseline (before gas/IL)
      const passiveMidOutHuman =
        side === "sellEth"
          ? inHuman * midUsd * (1 - 0.0005)
          : (inHuman / midUsd) * (1 - 0.0005)
      const deltaVsPassiveHuman = outHuman - passiveMidOutHuman
      const deltaVsPassiveUsd =
        side === "sellEth" ? deltaVsPassiveHuman : deltaVsPassiveHuman * midUsd

      const preEthSkewBps = weth0 ? q.preSkewBps : -q.preSkewBps
      const postEthSkewBps = weth0 ? q.postSkewBps : -q.postSkewBps
      const varWad = varianceFactorWad(sigmaBps)
      const postRawShift = computeShiftBps(q.postSkewBps, curveParams, varWad)
      const postEthShiftSign = weth0 ? postRawShift : -postRawShift
      const postReservationUsd = midUsd * (1 - postEthShiftSign / 10_000)

      return {
        ok: true as const,
        q,
        inHuman,
        outHuman,
        execPriceUsd,
        deltaVsPassiveUsd,
        preEthSkewBps,
        postEthSkewBps,
        postReservationUsd,
      }
    } catch (err) {
      const { detail } = decodeSkewBookError(err)
      return { ok: false as const, error: detail }
    }
  }, [
    paused,
    amountInRaw,
    sqrtPriceX96,
    reserve0,
    reserve1,
    curveParams,
    sigmaBps,
    zeroForOne,
    inDecimals,
    outDecimals,
    side,
    midUsd,
    weth0,
  ])

  // Broadcast live pre-trade overlay onto SkewBookLadder SVG
  React.useEffect(() => {
    if (!localQuote.ok) {
      onDraftOverlayChange(null)
      return
    }
    onDraftOverlayChange({
      side,
      execPriceUsd: localQuote.execPriceUsd,
      effectiveSpreadBps: localQuote.q.effectiveSpreadBps,
      postReservationUsd: localQuote.postReservationUsd,
      ethSkewAfter: localQuote.postEthSkewBps,
    })
  }, [localQuote, side, onDraftOverlayChange])

  // Clear preview on unmount
  React.useEffect(() => () => onDraftOverlayChange(null), [onDraftOverlayChange])

  // In Live Sepolia mode, verify quotes on-chain via V4Quoter (debounced)
  const quoteLookupKey = `${mode}-${tierKey}-${zeroForOne}-${amountInRaw.toString()}`
  React.useEffect(() => {
    if (mode !== "live" || !localQuote.ok || amountInRaw <= 0n) return
    let cancelled = false
    const timer = window.setTimeout(() => {
      quoteLiveTierViaV4Quoter(tierKey, zeroForOne, amountInRaw)
        .then((res) => {
          if (!cancelled) {
            setQuoterResult({
              key: quoteLookupKey,
              amountOut: res.amountOut,
              gasEstimate: res.gasEstimate,
            })
          }
        })
        .catch(() => {
          // Graceful fallback: localQuote remains bit-accurate via ASMath port
        })
    }, 260)
    return () => {
      cancelled = true
      window.clearTimeout(timer)
    }
  }, [mode, tierKey, zeroForOne, amountInRaw, localQuote.ok, quoteLookupKey])

  const activeQuoter = quoterResult?.key === quoteLookupKey ? quoterResult : null
  const displayOutHuman = activeQuoter
    ? Number(activeQuoter.amountOut) / 10 ** outDecimals
    : localQuote.ok
      ? localQuote.outHuman
      : 0

  const userBalanceRaw = side === "sellEth" ? userWeth : userUsdc
  const routerAllowanceRaw = side === "sellEth" ? wethAllowanceRouter : usdcAllowanceRouter
  const needsApproval =
    mode === "live" && isConnected && amountInRaw > 0n && routerAllowanceRaw < amountInRaw
  const hasInsufficientBalance = amountInRaw > userBalanceRaw

  const handleSideSwitch = (nextSide: "sellEth" | "buyEth") => {
    setSide(nextSide)
    setStatusMsg(null)
    setAmountInput(nextSide === "sellEth" ? "1" : "2000")
  }

  const handleMax = () => {
    if (side === "sellEth") {
      const safeEth = Math.max(0, Math.floor((Number(userWeth) / 1e18) * 1000) / 1000)
      setAmountInput(String(safeEth))
    } else {
      const safeUsdc = Math.max(0, Math.floor(Number(userUsdc) / 1e6))
      setAmountInput(String(safeUsdc))
    }
  }

  const handleConnect = () => {
    const injected = connectors.find((c) => c.id !== browserWalletId)
    const fallback = connectors.find((c) => c.id === browserWalletId)
    const target = injected ?? fallback ?? connectors[0]
    if (target) connect({ connector: target })
  }

  const handleSimSwap = () => {
    setStatusMsg(null)
    const res = onExecuteSimSwap(side, amountNum)
    if (!res.ok) {
      setStatusMsg({ kind: "err", text: res.error ?? "Sim swap failed" })
      return
    }
    setStatusMsg({
      kind: "ok",
      text: `Sim executed ${amountNum} ${inSymbol} -> ${displayOutHuman.toFixed(side === "sellEth" ? 2 : 4)} ${outSymbol}`,
    })
  }

  const handleLiveApprove = async () => {
    if (!address) return
    setStatusMsg(null)
    setTxBusy(`Approving ${inSymbol} for SkewBookRouter...`)
    try {
      if (chainId !== chain.id) await switchChainAsync({ chainId: chain.id })
      const tokenAddr =
        side === "sellEth"
          ? unichainSepoliaDeployment.demoWeth
          : unichainSepoliaDeployment.demoUsdc
      const hash = await writeContractAsync({
        address: tokenAddr,
        abi: demoTokenAbi,
        functionName: "approve",
        args: [unichainSepoliaDeployment.router, maxUint256],
      })
      await sepoliaPublicClient.waitForTransactionReceipt({ hash })
      await onLiveTxConfirmed()
      setStatusMsg({ kind: "ok", text: `Approved ${inSymbol} for router`, hash })
    } catch (err) {
      const { detail } = decodeSkewBookError(err)
      setStatusMsg({ kind: "err", text: detail })
    } finally {
      setTxBusy(null)
    }
  }

  const handleLiveSwap = async () => {
    if (!address || !localQuote.ok) return
    setStatusMsg(null)
    setTxBusy("Fetching Pyth Hermes VAA...")
    try {
      if (chainId !== chain.id) await switchChainAsync({ chainId: chain.id })
      const tierCfg = getTierConfig(tierKey)
      const pyth = await fetchLatestPythEthUsd(4000)

      const rawOutTarget = activeQuoter ? activeQuoter.amountOut : localQuote.q.amountOut
      // 1% slippage protection around live quote
      const minAmountOut = (rawOutTarget * 99n) / 100n
      const deadline = BigInt(Math.floor(Date.now() / 1000) + 300)
      const swapParams = {
        zeroForOne,
        amountSpecified: -amountInRaw,
        sqrtPriceLimitX96: zeroForOne ? MIN_SQRT_PRICE_LIMIT : MAX_SQRT_PRICE_LIMIT,
      }

      let hash: Hex
      if (pyth.ok && pyth.vaaUpdateData.length > 0) {
        setTxBusy("Querying Pyth fee & submitting v4 swap...")
        const fee = await sepoliaPublicClient.readContract({
          address: unichainSepoliaDeployment.pyth,
          abi: pythAbi,
          functionName: "getUpdateFee",
          args: [pyth.vaaUpdateData],
        })
        hash = await writeContractAsync({
          address: unichainSepoliaDeployment.router,
          abi: skewBookRouterAbi,
          functionName: "swapExactWithPyth",
          args: [
            tierCfg.poolKey,
            unichainSepoliaDeployment.pyth,
            pyth.vaaUpdateData,
            swapParams,
            minAmountOut,
            deadline,
          ],
          value: fee,
        })
      } else {
        setTxBusy("Submitting v4 swap (TWAP fallback oracle)...")
        hash = await writeContractAsync({
          address: unichainSepoliaDeployment.router,
          abi: skewBookRouterAbi,
          functionName: "swap",
          args: [tierCfg.poolKey, swapParams, minAmountOut, deadline],
        })
      }

      setTxBusy("Confirming Unichain Flashblock...")
      await sepoliaPublicClient.waitForTransactionReceipt({ hash })
      await onLiveTxConfirmed()
      setStatusMsg({
        kind: "ok",
        text: `Confirmed on-chain swap (${pyth.ok ? "Pyth VAA bundled" : "SkewOracle fallback"})`,
        hash,
      })
    } catch (err) {
      const { detail } = decodeSkewBookError(err)
      setStatusMsg({ kind: "err", text: detail })
    } finally {
      setTxBusy(null)
    }
  }

  const presets = side === "sellEth" ? SELL_PRESETS : BUY_PRESETS
  const isTakerDiscount = localQuote.ok && localQuote.q.effectiveSpreadBps < 0

  return (
    <div className="space-y-3">
      {/* Direction toggle */}
      <div className="grid grid-cols-2 gap-1.5 rounded-lg border border-border/70 bg-muted/50 p-1">
        <button
          type="button"
          onClick={() => handleSideSwitch("sellEth")}
          className={cn(
            "rounded-md px-2.5 py-1.5 text-xs font-medium transition-colors",
            side === "sellEth"
              ? "bg-background text-rose-400 shadow-xs"
              : "text-muted-foreground hover:text-foreground"
          )}
        >
          Sell mWETH → mUSDC
        </button>
        <button
          type="button"
          onClick={() => handleSideSwitch("buyEth")}
          className={cn(
            "rounded-md px-2.5 py-1.5 text-xs font-medium transition-colors",
            side === "buyEth"
              ? "bg-background text-emerald-400 shadow-xs"
              : "text-muted-foreground hover:text-foreground"
          )}
        >
          Buy mWETH ← mUSDC
        </button>
      </div>

      {/* Input size box */}
      <div className="rounded-lg border border-border/70 bg-background/55 p-3">
        <div className="mb-1.5 flex items-center justify-between text-[11px] text-muted-foreground">
          <span>You pay ({inSymbol})</span>
          <button
            type="button"
            onClick={handleMax}
            className="font-mono hover:text-foreground tabular-nums"
          >
            Bal:{" "}
            {(Number(userBalanceRaw) / 10 ** inDecimals).toFixed(side === "sellEth" ? 3 : 2)}{" "}
            <span className="text-primary underline">Max</span>
          </button>
        </div>

        <div className="flex items-center gap-2">
          <input
            type="text"
            inputMode="decimal"
            aria-label={`Swap input amount in ${inSymbol}`}
            value={amountInput}
            onChange={(e) => {
              setStatusMsg(null)
              setAmountInput(e.target.value)
            }}
            placeholder={side === "sellEth" ? "1.0" : "2000"}
            className="w-full bg-transparent font-mono text-xl font-semibold text-foreground outline-none tabular-nums"
          />
          <Badge variant="outline" className="shrink-0 font-mono text-xs">
            {inSymbol}
          </Badge>
        </div>

        <div className="mt-2.5 flex flex-wrap items-center gap-1.5">
          {presets.map((p) => (
            <button
              key={p}
              type="button"
              onClick={() => {
                setStatusMsg(null)
                setAmountInput(p)
              }}
              className={cn(
                "rounded border px-2 py-0.5 font-mono text-[11px] transition-colors tabular-nums",
                amountInput === p
                  ? "border-primary bg-primary/15 text-primary"
                  : "border-border/70 text-muted-foreground hover:border-border hover:text-foreground"
              )}
            >
              {p} {side === "sellEth" ? "ETH" : "USDC"}
            </button>
          ))}
        </div>
      </div>

      {/* Pre-Trade Skew Reaction Card */}
      {localQuote.ok ? (
        <div className="space-y-2 rounded-lg border border-border/70 bg-background/45 p-3 text-xs">
          <div className="flex items-center justify-between">
            <span className="inline-flex items-center gap-1.5 font-medium text-muted-foreground">
              <ArrowDownUp className="size-3.5 text-primary" />
              Pre-Trade Skew Reaction
            </span>
            {isTakerDiscount ? (
              <Badge className="bg-emerald-500/20 font-mono text-[10px] text-emerald-300 hover:bg-emerald-500/25">
                <Sparkles className="mr-1 size-3" />
                Taker Discount {localQuote.q.effectiveSpreadBps} bps
              </Badge>
            ) : (
              <Badge variant="outline" className="font-mono text-[10px] text-amber-300 tabular-nums">
                Spread +{localQuote.q.effectiveSpreadBps} bps
              </Badge>
            )}
          </div>

          <div className="grid grid-cols-2 gap-y-1.5 font-mono text-[11px] tabular-nums">
            <span className="text-muted-foreground">Est. Output ({outSymbol})</span>
            <span className="text-right font-semibold text-foreground">
              {displayOutHuman.toFixed(side === "sellEth" ? 2 : 5)} {outSymbol}
            </span>

            <span className="text-muted-foreground">Effective Fill Price</span>
            <span className="text-right text-foreground">
              ${localQuote.execPriceUsd.toFixed(2)} / mWETH
            </span>

            <span className="text-muted-foreground">vs Passive ±5 bps Pool</span>
            <span
              className={cn(
                "text-right font-medium",
                localQuote.deltaVsPassiveUsd >= 0 ? "text-emerald-400" : "text-amber-400"
              )}
            >
              {localQuote.deltaVsPassiveUsd >= 0 ? "+" : "-"}$
              {Math.abs(localQuote.deltaVsPassiveUsd).toFixed(2)}{" "}
              {localQuote.deltaVsPassiveUsd >= 0 ? "(discount)" : "(toxic fee)"}
            </span>

            <span className="text-muted-foreground">Post-Trade Skew q&apos;</span>
            <span className="text-right text-foreground">
              {(localQuote.preEthSkewBps / 100).toFixed(1)}% →{" "}
              <strong className="text-primary">
                {(localQuote.postEthSkewBps / 100).toFixed(1)}%
              </strong>
            </span>

            <span className="text-muted-foreground">Reservation Shift r&apos;</span>
            <span className="text-right text-foreground">
              ${localQuote.postReservationUsd.toFixed(2)}
            </span>
          </div>

          <div className="flex flex-wrap items-center justify-between gap-2 border-t border-border/50 pt-1.5 text-[10px] text-muted-foreground">
            <span>{oracleLive ? "Pyth Live Price" : "SkewOracle Truncated TWAP Fallback"}</span>
            {activeQuoter && (
              <span className="inline-flex items-center gap-1 font-mono text-emerald-400 tabular-nums">
                <Fuel className="size-3" />
                V4Quoter verified · {activeQuoter.gasEstimate.toLocaleString()} gas
              </span>
            )}
          </div>
        </div>
      ) : (
        <div className="flex items-start gap-2 rounded-lg border border-rose-500/40 bg-rose-500/10 p-3 text-xs text-rose-300">
          <ShieldAlert className="mt-0.5 size-4 shrink-0" />
          <div className="font-mono text-[11px]">{localQuote.error}</div>
        </div>
      )}

      {/* Action Button */}
      {mode === "sim" ? (
        <Button
          type="button"
          className="w-full"
          disabled={!localQuote.ok || hasInsufficientBalance}
          onClick={handleSimSwap}
        >
          {hasInsufficientBalance
            ? `Insufficient Sim ${inSymbol} (Reset or Claim Faucet in Vault)`
            : `Execute Sim Swap (0 gas · ${tierKey})`}
        </Button>
      ) : !isConnected ? (
        <Button type="button" className="w-full" onClick={handleConnect}>
          <Wallet className="mr-1.5 size-4" />
          Connect Browser Test Wallet for Live Sepolia
        </Button>
      ) : hasInsufficientBalance ? (
        <div className="space-y-1.5">
          <Button type="button" className="w-full" variant="secondary" onClick={onGoToVaultTab}>
            Claim 10 mWETH + 20,000 mUSDC Faucet in Vault Tab
          </Button>
          {userNativeEth === 0n && (
            <p className="text-center text-[11px] text-amber-400">
              Wallet holds 0.0000 Sepolia ETH for gas — switch to Sim Sandbox for 0-gas swaps or
              fund this address with Unichain Sepolia ETH.
            </p>
          )}
        </div>
      ) : needsApproval ? (
        <Button
          type="button"
          className="w-full"
          disabled={Boolean(txBusy) || !localQuote.ok}
          onClick={handleLiveApprove}
        >
          {txBusy ? (
            <>
              <Loader2 className="mr-1.5 size-4 animate-spin" />
              {txBusy}
            </>
          ) : (
            `1. Approve ${inSymbol} for SkewBookRouter`
          )}
        </Button>
      ) : (
        <Button
          type="button"
          className="w-full"
          disabled={Boolean(txBusy) || !localQuote.ok}
          onClick={handleLiveSwap}
        >
          {txBusy ? (
            <>
              <Loader2 className="mr-1.5 size-4 animate-spin" />
              {txBusy}
            </>
          ) : (
            `Swap via Pyth Hermes + Unichain v4 Router`
          )}
        </Button>
      )}

      {statusMsg && (
        <div
          className={cn(
            "flex items-center justify-between gap-2 rounded-lg border px-2.5 py-2 text-[11px]",
            statusMsg.kind === "ok"
              ? "border-emerald-500/40 bg-emerald-500/10 text-emerald-300"
              : "border-rose-500/40 bg-rose-500/10 text-rose-300"
          )}
        >
          <span className="flex items-center gap-1.5 font-mono">
            {statusMsg.kind === "ok" ? (
              <CheckCircle2 className="size-3.5 shrink-0" />
            ) : (
              <ShieldAlert className="size-3.5 shrink-0" />
            )}
            {statusMsg.text}
          </span>
          {statusMsg.hash && (
            <a
              href={txUrl(statusMsg.hash)}
              target="_blank"
              rel="noreferrer"
              className="inline-flex shrink-0 items-center gap-1 font-mono underline hover:text-foreground"
            >
              Uniscan <ExternalLink className="size-3" />
            </a>
          )}
        </div>
      )}
    </div>
  )
}
