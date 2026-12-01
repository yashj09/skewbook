"use client"

import * as React from "react"
import {
  CheckCircle2,
  Droplets,
  ExternalLink,
  Loader2,
  LockOpen,
  PiggyBank,
  ShieldAlert,
  Wallet,
} from "lucide-react"
import { maxUint256, type Hex } from "viem"
import { useAccount, useConnect, useSwitchChain, useWriteContract } from "wagmi"

import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { demoTokenAbi, skewBookAbi, skewBookFaucetAbi } from "@/generated/abis"
import { unichainSepoliaDeployment, type TierKey } from "@/generated/deployments"
import { browserWalletId } from "@/lib/browser-wallet"
import { chain, txUrl } from "@/lib/chain"
import { decodeSkewBookError, getTierConfig, sepoliaPublicClient } from "@/lib/skewbook-chain"
import { cn } from "@/lib/utils"

export interface VaultTabProps {
  mode: "sim" | "live"
  tierKey: TierKey
  midUsd: number
  reserve0: bigint // currency0 = mUSDC (6dp)
  reserve1: bigint // currency1 = mWETH (18dp)
  totalSupply: bigint
  userShares: bigint
  userWeth: bigint
  userUsdc: bigint
  wethAllowanceHook: bigint
  usdcAllowanceHook: bigint
  paused: boolean
  onClaimSimFaucet: () => void
  onDepositSim: (usdcAmtHuman: number, wethAmtHuman: number) => { ok: boolean; error?: string }
  onWithdrawSim: (fractionPct: number) => { ok: boolean; error?: string }
  onLiveTxConfirmed: () => Promise<void> | void
}

const DEPOSIT_ETH_PRESETS = ["0.5", "1", "2.5"] as const
const WITHDRAW_PCT_PRESETS = [25, 50, 100] as const

export function VaultTab({
  mode,
  tierKey,
  midUsd,
  reserve0,
  reserve1,
  totalSupply,
  userShares,
  userWeth,
  userUsdc,
  wethAllowanceHook,
  usdcAllowanceHook,
  paused,
  onClaimSimFaucet,
  onDepositSim,
  onWithdrawSim,
  onLiveTxConfirmed,
}: VaultTabProps) {
  const [wethInput, setWethInput] = React.useState<string>("1")
  const [withdrawPct, setWithdrawPct] = React.useState<number>(25)
  const [txBusy, setTxBusy] = React.useState<string | null>(null)
  const [statusMsg, setStatusMsg] = React.useState<{
    kind: "ok" | "err"
    text: string
    hash?: Hex
  } | null>(null)

  const { address, chainId, isConnected } = useAccount()
  const { connect, connectors } = useConnect()
  const { switchChainAsync } = useSwitchChain()
  const { writeContractAsync } = useWriteContract()

  const tierCfg = getTierConfig(tierKey)
  const weth0 = unichainSepoliaDeployment.wethIsCurrency0
  const poolWethRaw = weth0 ? reserve0 : reserve1
  const poolUsdcRaw = weth0 ? reserve1 : reserve0

  // Proportional user position
  const claimableUsdcRaw = totalSupply > 0n ? (userShares * poolUsdcRaw) / totalSupply : 0n
  const claimableWethRaw = totalSupply > 0n ? (userShares * poolWethRaw) / totalSupply : 0n
  const claimableWeth = Number(claimableWethRaw) / 1e18
  const claimableUsdc = Number(claimableUsdcRaw) / 1e6
  const claimableTotalUsd = claimableWeth * midUsd + claimableUsdc
  const poolSharePct =
    totalSupply > 0n ? (Number(userShares) / Number(totalSupply)) * 100 : 0

  // Compute proportional deposit amounts from ETH side
  const desiredWethFloat = Math.max(0, Number(wethInput) || 0)
  const wantWethRaw = BigInt(Math.round(desiredWethFloat * 1e6)) * 10n ** 12n
  const wantUsdcRaw =
    poolWethRaw > 0n && wantWethRaw > 0n
      ? (wantWethRaw * poolUsdcRaw) / poolWethRaw + 1n
      : BigInt(Math.round(desiredWethFloat * midUsd * 1e6))
  const desiredUsdcFloat = Number(wantUsdcRaw) / 1e6

  const estDepositShares = React.useMemo(() => {
    if (wantWethRaw <= 0n || wantUsdcRaw <= 0n || poolWethRaw <= 0n || poolUsdcRaw <= 0n || totalSupply <= 0n) {
      return 0n
    }
    const sWeth = (wantWethRaw * totalSupply) / poolWethRaw
    const sUsdc = (wantUsdcRaw * totalSupply) / poolUsdcRaw
    return sWeth < sUsdc ? sWeth : sUsdc
  }, [wantWethRaw, wantUsdcRaw, poolWethRaw, poolUsdcRaw, totalSupply])

  // Withdraw preview
  const sharesToBurn = (userShares * BigInt(withdrawPct)) / 100n
  const wdWeth = totalSupply > 0n ? Number((sharesToBurn * poolWethRaw) / totalSupply) / 1e18 : 0
  const wdUsdc = totalSupply > 0n ? Number((sharesToBurn * poolUsdcRaw) / totalSupply) / 1e6 : 0

  const insufficientDeposit = wantWethRaw > userWeth || wantUsdcRaw > userUsdc
  const needsWethApprove =
    mode === "live" && isConnected && wantWethRaw > 0n && wethAllowanceHook < wantWethRaw
  const needsUsdcApprove =
    mode === "live" && isConnected && wantUsdcRaw > 0n && usdcAllowanceHook < wantUsdcRaw

  const connectPreferred = () => {
    const injected = connectors.find((c) => c.id !== browserWalletId)
    const fallback = connectors.find((c) => c.id === browserWalletId)
    const target = injected ?? fallback ?? connectors[0]
    if (target) connect({ connector: target })
  }

  const handleFaucet = async () => {
    setStatusMsg(null)
    if (mode === "sim") {
      onClaimSimFaucet()
      setStatusMsg({ kind: "ok", text: "Credited +10 mWETH & +20,000 mUSDC to Sim wallet" })
      return
    }
    if (!address) return
    setTxBusy("Claiming test mWETH + mUSDC from SkewBookFaucet...")
    try {
      if (chainId !== chain.id) await switchChainAsync({ chainId: chain.id })
      const hash = await writeContractAsync({
        address: unichainSepoliaDeployment.faucet,
        abi: skewBookFaucetAbi,
        functionName: "claim",
      })
      await sepoliaPublicClient.waitForTransactionReceipt({ hash })
      await onLiveTxConfirmed()
      setStatusMsg({ kind: "ok", text: "Faucet claimed (+10 mWETH + 20,000 mUSDC)", hash })
    } catch (err) {
      const { detail } = decodeSkewBookError(err)
      setStatusMsg({ kind: "err", text: detail })
    } finally {
      setTxBusy(null)
    }
  }

  const handleApproveHookToken = async (token: "weth" | "usdc") => {
    if (!address) return
    setStatusMsg(null)
    const symbol = token === "weth" ? "mWETH" : "mUSDC"
    const tokenAddr =
      token === "weth"
        ? unichainSepoliaDeployment.demoWeth
        : unichainSepoliaDeployment.demoUsdc
    setTxBusy(`Approving ${symbol} for ${tierCfg.label} Hook...`)
    try {
      if (chainId !== chain.id) await switchChainAsync({ chainId: chain.id })
      const hash = await writeContractAsync({
        address: tokenAddr,
        abi: demoTokenAbi,
        functionName: "approve",
        args: [tierCfg.hook, maxUint256],
      })
      await sepoliaPublicClient.waitForTransactionReceipt({ hash })
      await onLiveTxConfirmed()
      setStatusMsg({ kind: "ok", text: `Approved ${symbol} for ${tierCfg.label} Vault`, hash })
    } catch (err) {
      const { detail } = decodeSkewBookError(err)
      setStatusMsg({ kind: "err", text: detail })
    } finally {
      setTxBusy(null)
    }
  }

  const handleDeposit = async () => {
    setStatusMsg(null)
    if (mode === "sim") {
      const res = onDepositSim(desiredUsdcFloat, desiredWethFloat)
      setStatusMsg(
        res.ok
          ? {
              kind: "ok",
              text: `Deposited ${desiredWethFloat.toFixed(2)} mWETH + $${desiredUsdcFloat.toFixed(0)}`,
            }
          : { kind: "err", text: res.error ?? "Deposit failed" }
      )
      return
    }
    if (!address) return
    setTxBusy(`Depositing proportional liquidity into ${tierCfg.label}...`)
    try {
      if (chainId !== chain.id) await switchChainAsync({ chainId: chain.id })
      const amount0Desired = weth0 ? wantWethRaw : wantUsdcRaw
      const amount1Desired = weth0 ? wantUsdcRaw : wantWethRaw
      const minShares = (estDepositShares * 95n) / 100n
      const hash = await writeContractAsync({
        address: tierCfg.hook,
        abi: skewBookAbi,
        functionName: "deposit",
        args: [amount0Desired, amount1Desired, minShares, address],
      })
      await sepoliaPublicClient.waitForTransactionReceipt({ hash })
      await onLiveTxConfirmed()
      setStatusMsg({ kind: "ok", text: `Deposited into ${tierCfg.label} LP vault`, hash })
    } catch (err) {
      const { detail } = decodeSkewBookError(err)
      setStatusMsg({ kind: "err", text: detail })
    } finally {
      setTxBusy(null)
    }
  }

  const handleWithdraw = async () => {
    setStatusMsg(null)
    if (mode === "sim") {
      const res = onWithdrawSim(withdrawPct)
      setStatusMsg(
        res.ok
          ? {
              kind: "ok",
              text: `Ungated withdraw (${withdrawPct}%): +${wdWeth.toFixed(3)} mWETH + $${wdUsdc.toFixed(0)}`,
            }
          : { kind: "err", text: res.error ?? "Withdraw failed" }
      )
      return
    }
    if (!address || sharesToBurn <= 0n) return
    setTxBusy(`Executing ungated LP withdraw (${withdrawPct}%)...`)
    try {
      if (chainId !== chain.id) await switchChainAsync({ chainId: chain.id })
      const hash = await writeContractAsync({
        address: tierCfg.hook,
        abi: skewBookAbi,
        functionName: "withdraw",
        args: [sharesToBurn, 0n, 0n, address],
      })
      await sepoliaPublicClient.waitForTransactionReceipt({ hash })
      await onLiveTxConfirmed()
      setStatusMsg({ kind: "ok", text: `Withdrew ${withdrawPct}% of LP shares`, hash })
    } catch (err) {
      const { detail } = decodeSkewBookError(err)
      setStatusMsg({ kind: "err", text: detail })
    } finally {
      setTxBusy(null)
    }
  }

  return (
    <div className="space-y-3">
      {/* Position & Ungated Guarantee Header */}
      <div className="rounded-lg border border-border/70 bg-background/55 p-3">
        <div className="mb-2 flex flex-wrap items-center justify-between gap-2">
          <span className="inline-flex items-center gap-1.5 text-xs font-medium text-foreground">
            <PiggyBank className="size-3.5 text-primary" />
            Your {tierCfg.label} Position
          </span>
          <Badge className="bg-emerald-500/15 font-mono text-[10px] text-emerald-300 hover:bg-emerald-500/20">
            <LockOpen className="mr-1 size-3" />
            Ungated Exit {paused ? "(Pool Paused)" : ""}
          </Badge>
        </div>

        <div className="grid grid-cols-3 gap-2 font-mono text-xs tabular-nums">
          <div>
            <div className="text-[10px] text-muted-foreground">Share of Pool</div>
            <div className="font-semibold text-foreground">{poolSharePct.toFixed(2)}%</div>
          </div>
          <div>
            <div className="text-[10px] text-muted-foreground">Claimable ETH / USDC</div>
            <div className="font-semibold text-foreground">
              {claimableWeth.toFixed(2)} + ${claimableUsdc.toFixed(0)}
            </div>
          </div>
          <div className="text-right">
            <div className="text-[10px] text-muted-foreground">Mark Value</div>
            <div className="font-semibold text-emerald-400">
              ${claimableTotalUsd.toLocaleString("en-US", { maximumFractionDigits: 0 })}
            </div>
          </div>
        </div>
      </div>

      {/* 1-Click Testnet Faucet */}
      <div className="flex items-center justify-between gap-2 rounded-lg border border-border/60 bg-muted/35 px-3 py-2">
        <div className="text-[11px] leading-tight">
          <div className="font-medium text-foreground">Testnet Faucet Drip</div>
          <div className="font-mono text-[10px] text-muted-foreground tabular-nums">
            +10.0 mWETH + 20,000 mUSDC
          </div>
        </div>
        <Button
          type="button"
          size="sm"
          variant="outline"
          disabled={Boolean(txBusy) || (mode === "live" && !isConnected)}
          onClick={handleFaucet}
          className="h-7 shrink-0 text-[11px]"
        >
          <Droplets className="mr-1 size-3 text-sky-400" />
          Claim Faucet
        </Button>
      </div>

      {/* Proportional Deposit Box */}
      <div className="space-y-2 rounded-lg border border-border/70 bg-background/45 p-3">
        <div className="flex items-center justify-between text-xs">
          <span className="font-medium text-foreground">Proportional Vault Deposit</span>
          <span className="font-mono text-[10px] text-muted-foreground tabular-nums">
            Ratio matches pool skew
          </span>
        </div>

        <div className="flex items-center gap-2 rounded border border-border/60 bg-background/70 px-2.5 py-1.5">
          <input
            type="text"
            inputMode="decimal"
            aria-label="Deposit mWETH amount"
            value={wethInput}
            onChange={(e) => {
              setStatusMsg(null)
              setWethInput(e.target.value)
            }}
            className="w-full bg-transparent font-mono text-base font-semibold outline-none tabular-nums"
          />
          <span className="font-mono text-xs text-muted-foreground">mWETH</span>
          <span className="font-mono text-xs text-muted-foreground">+</span>
          <span className="shrink-0 font-mono text-xs font-semibold text-foreground tabular-nums">
            {desiredUsdcFloat.toFixed(0)} mUSDC
          </span>
        </div>

        <div className="flex flex-wrap items-center gap-1.5">
          {DEPOSIT_ETH_PRESETS.map((p) => (
            <button
              key={p}
              type="button"
              onClick={() => setWethInput(p)}
              className={cn(
                "rounded border px-2 py-0.5 font-mono text-[11px] tabular-nums",
                wethInput === p
                  ? "border-primary bg-primary/15 text-primary"
                  : "border-border/70 text-muted-foreground hover:text-foreground"
              )}
            >
              {p} ETH pair
            </button>
          ))}
        </div>

        {mode === "live" && !isConnected ? (
          <Button type="button" size="sm" className="w-full" onClick={connectPreferred}>
            <Wallet className="mr-1.5 size-3.5" />
            Connect Wallet to Deposit
          </Button>
        ) : paused ? (
          <div className="rounded border border-rose-500/35 bg-rose-500/10 px-2.5 py-1.5 font-mono text-[11px] text-rose-300">
            Paused(): new deposits halted while Guardian pause is active
          </div>
        ) : needsWethApprove ? (
          <Button
            type="button"
            size="sm"
            className="w-full"
            disabled={Boolean(txBusy)}
            onClick={() => handleApproveHookToken("weth")}
          >
            {txBusy ? <Loader2 className="mr-1.5 size-3.5 animate-spin" /> : null}
            1. Approve mWETH for Hook
          </Button>
        ) : needsUsdcApprove ? (
          <Button
            type="button"
            size="sm"
            className="w-full"
            disabled={Boolean(txBusy)}
            onClick={() => handleApproveHookToken("usdc")}
          >
            {txBusy ? <Loader2 className="mr-1.5 size-3.5 animate-spin" /> : null}
            2. Approve mUSDC for Hook
          </Button>
        ) : (
          <Button
            type="button"
            size="sm"
            className="w-full"
            disabled={Boolean(txBusy) || desiredWethFloat <= 0 || insufficientDeposit}
            onClick={handleDeposit}
          >
            {txBusy ? (
              <>
                <Loader2 className="mr-1.5 size-3.5 animate-spin" />
                {txBusy}
              </>
            ) : insufficientDeposit ? (
              "Insufficient Wallet Balance — Claim Faucet"
            ) : (
              `Deposit ${desiredWethFloat.toFixed(2)} mWETH + ${desiredUsdcFloat.toFixed(0)} mUSDC`
            )}
          </Button>
        )}
      </div>

      {/* Ungated Withdraw Box */}
      <div className="space-y-2 rounded-lg border border-border/70 bg-background/45 p-3">
        <div className="flex items-center justify-between text-xs">
          <span className="font-medium text-foreground">Withdraw Shares</span>
          <span className="font-mono text-[10px] text-emerald-400">Works while Paused</span>
        </div>

        <div className="grid grid-cols-3 gap-1.5">
          {WITHDRAW_PCT_PRESETS.map((pct) => (
            <button
              key={pct}
              type="button"
              onClick={() => setWithdrawPct(pct)}
              className={cn(
                "rounded border py-1 font-mono text-xs font-medium transition-colors tabular-nums",
                withdrawPct === pct
                  ? "border-primary bg-primary/15 text-primary"
                  : "border-border/70 text-muted-foreground hover:text-foreground"
              )}
            >
              {pct}%
            </button>
          ))}
        </div>

        <div className="flex items-center justify-between font-mono text-[11px] text-muted-foreground tabular-nums">
          <span>Unlock preview:</span>
          <span className="text-foreground">
            {wdWeth.toFixed(3)} mWETH + ${wdUsdc.toFixed(2)} mUSDC
          </span>
        </div>

        <Button
          type="button"
          size="sm"
          variant="secondary"
          className="w-full"
          disabled={Boolean(txBusy) || userShares <= 0n || (mode === "live" && !isConnected)}
          onClick={handleWithdraw}
        >
          {userShares <= 0n
            ? "No LP Shares Held in This Tier"
            : `Withdraw ${withdrawPct}% (Ungated)`}
        </Button>
      </div>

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
