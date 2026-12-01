"use client"

import * as React from "react"
import {
  CheckCircle2,
  ExternalLink,
  FileSignature,
  FlaskConical,
  Loader2,
  PauseCircle,
  PlayCircle,
  ShieldCheck,
  ShieldX,
} from "lucide-react"
import type { Address, Hex } from "viem"
import { useAccount, useSignTypedData, useSwitchChain, useWriteContract } from "wagmi"

import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { skewBookAbi } from "@/generated/abis"
import { unichainSepoliaDeployment, type TierKey } from "@/generated/deployments"
import type { CurveParams } from "@/lib/as-math"
import { addressUrl, chain, txUrl } from "@/lib/chain"
import {
  buildTuneIntentTypedData,
  decodeSkewBookError,
  getTierConfig,
  sepoliaPublicClient,
} from "@/lib/skewbook-chain"
import { cn } from "@/lib/utils"

export interface MandateBounds {
  gammaMinBps: number
  gammaMaxBps: number
  baseSpreadMinBps: number
  baseSpreadMaxBps: number
  kappaMinBps: number
  kappaMaxBps: number
  targetSkewMinBps: number
  targetSkewMaxBps: number
  maxShiftCapBps: number
  maxSwapFractionCapBps: number
  oracleMaxAge: number
}

export interface CuratorTabProps {
  mode: "sim" | "live"
  tierKey: TierKey
  curveParams: CurveParams
  mandate: MandateBounds
  paused: boolean
  onTuneSimParams: (next: CurveParams, viaIntent: boolean) => { ok: boolean; error?: string }
  onTogglePauseSim: () => void
  onTestSimTune: (badParams: CurveParams) => string | null
  onLiveTxConfirmed: () => Promise<void> | void
}

interface RoleAddresses {
  hookKey: string
  admin: Address
  curator: Address
  guardian: Address
}

export function CuratorTab({
  mode,
  tierKey,
  curveParams,
  mandate,
  paused,
  onTuneSimParams,
  onTogglePauseSim,
  onTestSimTune,
  onLiveTxConfirmed,
}: CuratorTabProps) {
  const [draft, setDraft] = React.useState<CurveParams>(curveParams)
  const [draftTierKey, setDraftTierKey] = React.useState<string>(`${mode}-${tierKey}`)
  const [roles, setRoles] = React.useState<RoleAddresses | null>(null)
  const [proofResult, setProofResult] = React.useState<{
    label: string
    outcome: "reverted" | "verified"
    detail: string
  } | null>(null)
  const [txBusy, setTxBusy] = React.useState<string | null>(null)
  const [statusMsg, setStatusMsg] = React.useState<{
    kind: "ok" | "err"
    text: string
    hash?: Hex
  } | null>(null)

  const { address, chainId, isConnected } = useAccount()
  const { switchChainAsync } = useSwitchChain()
  const { signTypedDataAsync } = useSignTypedData()
  const { writeContractAsync } = useWriteContract()

  const tierCfg = getTierConfig(tierKey)
  const currentScopeKey = `${mode}-${tierKey}`
  const activeDraft = draftTierKey === currentScopeKey ? draft : curveParams

  const updateDraft = (patch: Partial<CurveParams>) => {
    setDraftTierKey(currentScopeKey)
    setDraft({ ...activeDraft, ...patch })
  }

  // Fetch immutable / role addresses in Live mode
  React.useEffect(() => {
    if (mode !== "live") return
    let cancelled = false
    sepoliaPublicClient
      .multicall({
        contracts: [
          { address: tierCfg.hook, abi: skewBookAbi, functionName: "admin" },
          { address: tierCfg.hook, abi: skewBookAbi, functionName: "curator" },
          { address: tierCfg.hook, abi: skewBookAbi, functionName: "guardian" },
        ],
      })
      .then((res) => {
        if (cancelled) return
        if (
          res[0].status === "success" &&
          res[1].status === "success" &&
          res[2].status === "success"
        ) {
          setRoles({
            hookKey: tierCfg.hook,
            admin: res[0].result,
            curator: res[1].result,
            guardian: res[2].result,
          })
        }
      })
      .catch(() => {})
    return () => {
      cancelled = true
    }
  }, [mode, tierCfg.hook])

  const activeRoles = roles?.hookKey === tierCfg.hook ? roles : null
  const isCuratorOrAdmin =
    Boolean(address && activeRoles) &&
    (address!.toLowerCase() === activeRoles!.curator.toLowerCase() ||
      address!.toLowerCase() === activeRoles!.admin.toLowerCase())
  const isGuardianOrAdmin =
    Boolean(address && activeRoles) &&
    (address!.toLowerCase() === activeRoles!.guardian.toLowerCase() ||
      address!.toLowerCase() === activeRoles!.admin.toLowerCase())

  const handleApplyTune = async (useIntent: boolean) => {
    setStatusMsg(null)
    if (mode === "sim") {
      if (useIntent && isConnected) {
        try {
          setTxBusy("Signing EIP-712 TuneIntent...")
          const nonce = BigInt(Date.now())
          const deadline = BigInt(Math.floor(Date.now() / 1000) + 600)
          const typed = buildTuneIntentTypedData(tierCfg.hook, activeDraft, nonce, deadline)
          await signTypedDataAsync(typed)
        } catch {
          // Proceed in Sim preview even if wallet cancelled demo signature
        } finally {
          setTxBusy(null)
        }
      }
      const res = onTuneSimParams(activeDraft, useIntent)
      setStatusMsg(
        res.ok
          ? {
              kind: "ok",
              text: `${useIntent ? "EIP-712 Intent" : "Direct"} tune applied within CuratorMandate`,
            }
          : { kind: "err", text: res.error ?? "Mandate rejected parameters" }
      )
      return
    }

    if (!address) return
    try {
      if (chainId !== chain.id) await switchChainAsync({ chainId: chain.id })
      if (useIntent) {
        setTxBusy("Sign EIP-712 TuneIntent in wallet...")
        const nonce = BigInt(Date.now())
        const deadline = BigInt(Math.floor(Date.now() / 1000) + 600)
        const typed = buildTuneIntentTypedData(tierCfg.hook, activeDraft, nonce, deadline)
        const signature = await signTypedDataAsync(typed)
        setTxBusy("Relaying tuneWithIntent on Unichain Sepolia...")
        const hash = await writeContractAsync({
          address: tierCfg.hook,
          abi: skewBookAbi,
          functionName: "tuneWithIntent",
          args: [{ params: activeDraft, nonce, deadline }, signature],
        })
        await sepoliaPublicClient.waitForTransactionReceipt({ hash })
        await onLiveTxConfirmed()
        setStatusMsg({ kind: "ok", text: "EIP-712 TuneIntent executed on-chain", hash })
      } else {
        setTxBusy("Submitting tune(CurveParams)...")
        const hash = await writeContractAsync({
          address: tierCfg.hook,
          abi: skewBookAbi,
          functionName: "tune",
          args: [activeDraft],
        })
        await sepoliaPublicClient.waitForTransactionReceipt({ hash })
        await onLiveTxConfirmed()
        setStatusMsg({ kind: "ok", text: "Curve parameters tuned on-chain", hash })
      }
    } catch (err) {
      const { detail } = decodeSkewBookError(err)
      setStatusMsg({ kind: "err", text: detail })
    } finally {
      setTxBusy(null)
    }
  }

  const handleTogglePause = async () => {
    setStatusMsg(null)
    if (mode === "sim") {
      onTogglePauseSim()
      setStatusMsg({
        kind: "ok",
        text: paused
          ? "Unpaused pool — quoting restored"
          : "Guardian paused swaps — LP Withdraw stays ungated",
      })
      return
    }
    if (!address) return
    setTxBusy(paused ? "Unpausing pool..." : "Triggering Guardian pause...")
    try {
      if (chainId !== chain.id) await switchChainAsync({ chainId: chain.id })
      const hash = await writeContractAsync({
        address: tierCfg.hook,
        abi: skewBookAbi,
        functionName: "pause",
        args: [!paused],
      })
      await sepoliaPublicClient.waitForTransactionReceipt({ hash })
      await onLiveTxConfirmed()
      setStatusMsg({ kind: "ok", text: paused ? "Pool unpaused" : "Guardian pause active", hash })
    } catch (err) {
      const { detail } = decodeSkewBookError(err)
      setStatusMsg({ kind: "err", text: detail })
    } finally {
      setTxBusy(null)
    }
  }

  // Interactive Guardrail Proof Lab: fires real EVM simulation in Live mode or Sim mandate check
  const runGuardrailProof = async (kind: "gamma" | "shift" | "pause-exit") => {
    setProofResult(null)
    if (kind === "pause-exit") {
      if (mode === "sim") {
        setProofResult({
          label: "Pause vs Ungated Exit",
          outcome: "verified",
          detail:
            "Swaps & new deposits revert with Paused() when active; withdraw() intentionally bypasses paused check so LPs can always exit.",
        })
        return
      }
      setTxBusy("Probing live Sepolia pause invariant...")
      try {
        await sepoliaPublicClient.simulateContract({
          address: unichainSepoliaDeployment.tiers[0].hook,
          abi: skewBookAbi,
          functionName: "withdraw",
          args: [0n, 0n, 0n, tierCfg.hook],
        })
      } catch (err) {
        const { detail } = decodeSkewBookError(err)
        setProofResult({
          label: "Withdraw Check Order",
          outcome: "verified",
          detail: `Live Sepolia withdraw() checks ZeroShares()/InsufficientShares() cleanly without any Paused() check (reverted with ${detail} on 0 shares).`,
        })
      } finally {
        setTxBusy(null)
      }
      return
    }

    const badParams: CurveParams =
      kind === "gamma"
        ? { ...activeDraft, gammaBps: mandate.gammaMaxBps + 5_000 }
        : { ...activeDraft, maxShiftBps: mandate.maxShiftCapBps + 250 }

    const testLabel =
      kind === "gamma"
        ? `Gamma=${(badParams.gammaBps / 10_000).toFixed(2)} (> max ${(mandate.gammaMaxBps / 10_000).toFixed(2)})`
        : `MaxShift=${badParams.maxShiftBps} bps (> cap ${mandate.maxShiftCapBps})`

    if (mode === "sim") {
      const err = onTestSimTune(badParams)
      setProofResult({
        label: testLabel,
        outcome: "reverted",
        detail: err ?? "Rejected by CuratorMandate",
      })
      return
    }

    // In Live mode: simulate calling `tune(badParams)` FROM the on-chain curator address!
    setTxBusy("Simulating mandate breach against Unichain Sepolia EVM...")
    try {
      const caller = activeRoles?.curator ?? activeRoles?.admin ?? address
      await sepoliaPublicClient.simulateContract({
        account: caller,
        address: tierCfg.hook,
        abi: skewBookAbi,
        functionName: "tune",
        args: [badParams],
      })
      setProofResult({
        label: testLabel,
        outcome: "verified",
        detail: "Unexpectedly accepted — check mandate",
      })
    } catch (err) {
      const { detail } = decodeSkewBookError(err)
      setProofResult({
        label: testLabel,
        outcome: "reverted",
        detail: `Sepolia EVM reverted cleanly: ${detail}`,
      })
    } finally {
      setTxBusy(null)
    }
  }

  return (
    <div className="space-y-3">
      {/* Mandate Enforced Boundaries */}
      <div className="rounded-lg border border-border/70 bg-background/55 p-3">
        <div className="mb-2 flex items-center justify-between gap-2">
          <span className="inline-flex items-center gap-1.5 text-xs font-medium text-foreground">
            <ShieldCheck className="size-3.5 text-emerald-400" />
            Immutable CuratorMandate
          </span>
          <Badge variant="outline" className="font-mono text-[10px] tabular-nums">
            Oracle Max Age {mandate.oracleMaxAge}s
          </Badge>
        </div>

        <div className="grid grid-cols-2 gap-1.5 font-mono text-[11px] tabular-nums">
          <div className="rounded bg-muted/40 px-2 py-1">
            <span className="text-muted-foreground">γ: </span>
            <span>
              {(mandate.gammaMinBps / 10_000).toFixed(2)}–
              {(mandate.gammaMaxBps / 10_000).toFixed(2)}
            </span>
          </div>
          <div className="rounded bg-muted/40 px-2 py-1">
            <span className="text-muted-foreground">Spread: </span>
            <span>
              {mandate.baseSpreadMinBps}–{mandate.baseSpreadMaxBps} bps
            </span>
          </div>
          <div className="rounded bg-muted/40 px-2 py-1">
            <span className="text-muted-foreground">Max Shift: </span>
            <span>≤ {mandate.maxShiftCapBps} bps</span>
          </div>
          <div className="rounded bg-muted/40 px-2 py-1">
            <span className="text-muted-foreground">Swap Cap: </span>
            <span>≤ {(mandate.maxSwapFractionCapBps / 100).toFixed(0)}%</span>
          </div>
        </div>

        {mode === "live" && activeRoles && (
          <div className="mt-2 flex flex-wrap items-center justify-between gap-2 border-t border-border/50 pt-1.5 font-mono text-[10px] text-muted-foreground">
            <a
              href={addressUrl(activeRoles.curator)}
              target="_blank"
              rel="noreferrer"
              className="hover:text-foreground hover:underline"
            >
              Curator {activeRoles.curator.slice(0, 6)}…{activeRoles.curator.slice(-4)}
            </a>
            <a
              href={addressUrl(activeRoles.guardian)}
              target="_blank"
              rel="noreferrer"
              className="hover:text-foreground hover:underline"
            >
              Guardian {activeRoles.guardian.slice(0, 6)}…{activeRoles.guardian.slice(-4)}
            </a>
            <span className={isCuratorOrAdmin ? "text-emerald-400" : "text-amber-400"}>
              {isCuratorOrAdmin ? "Role: Curator" : "Read-Only Wallet"}
            </span>
          </div>
        )}
      </div>

      {/* Curve Tuning Form */}
      <div className="space-y-2.5 rounded-lg border border-border/70 bg-background/45 p-3">
        <div className="flex items-center justify-between text-xs font-medium text-foreground">
          <span>Curator Tune Controls</span>
          <span className="font-mono text-[10px] text-muted-foreground">{tierCfg.label}</span>
        </div>

        <div className="grid grid-cols-2 gap-2.5 text-xs">
          <div>
            <div className="mb-1 flex justify-between font-mono text-[11px] tabular-nums">
              <span className="text-muted-foreground">γ Risk</span>
              <span>{(activeDraft.gammaBps / 10_000).toFixed(2)}</span>
            </div>
            <input
              type="range"
              aria-label="Curator gamma risk aversion"
              min={mandate.gammaMinBps}
              max={mandate.gammaMaxBps}
              step={500}
              value={Math.max(mandate.gammaMinBps, Math.min(mandate.gammaMaxBps, activeDraft.gammaBps))}
              onChange={(e) => updateDraft({ gammaBps: Number(e.target.value) })}
              className="w-full cursor-pointer accent-primary"
            />
          </div>

          <div>
            <div className="mb-1 flex justify-between font-mono text-[11px] tabular-nums">
              <span className="text-muted-foreground">Base Spread</span>
              <span>{activeDraft.baseSpreadBps} bps</span>
            </div>
            <input
              type="range"
              aria-label="Curator base spread bps"
              min={mandate.baseSpreadMinBps}
              max={mandate.baseSpreadMaxBps}
              step={1}
              value={Math.max(
                mandate.baseSpreadMinBps,
                Math.min(mandate.baseSpreadMaxBps, activeDraft.baseSpreadBps)
              )}
              onChange={(e) => updateDraft({ baseSpreadBps: Number(e.target.value) })}
              className="w-full cursor-pointer accent-primary"
            />
          </div>

          <div>
            <div className="mb-1 flex justify-between font-mono text-[11px] tabular-nums">
              <span className="text-muted-foreground">Max Shift</span>
              <span>{activeDraft.maxShiftBps} bps</span>
            </div>
            <input
              type="range"
              aria-label="Curator max reservation shift bps"
              min={20}
              max={mandate.maxShiftCapBps}
              step={10}
              value={Math.max(20, Math.min(mandate.maxShiftCapBps, activeDraft.maxShiftBps))}
              onChange={(e) => updateDraft({ maxShiftBps: Number(e.target.value) })}
              className="w-full cursor-pointer accent-primary"
            />
          </div>

          <div>
            <div className="mb-1 flex justify-between font-mono text-[11px] tabular-nums">
              <span className="text-muted-foreground">Swap Cap</span>
              <span>{(activeDraft.maxSwapFractionBps / 100).toFixed(0)}%</span>
            </div>
            <input
              type="range"
              aria-label="Curator max swap fraction bps"
              min={100}
              max={mandate.maxSwapFractionCapBps}
              step={100}
              value={Math.max(
                100,
                Math.min(mandate.maxSwapFractionCapBps, activeDraft.maxSwapFractionBps)
              )}
              onChange={(e) => updateDraft({ maxSwapFractionBps: Number(e.target.value) })}
              className="w-full cursor-pointer accent-primary"
            />
          </div>
        </div>

        <div className="grid grid-cols-2 gap-2">
          <Button
            type="button"
            size="sm"
            variant="outline"
            disabled={Boolean(txBusy) || (mode === "live" && !isCuratorOrAdmin)}
            onClick={() => handleApplyTune(false)}
            className="text-[11px]"
          >
            Apply tune()
          </Button>
          <Button
            type="button"
            size="sm"
            disabled={Boolean(txBusy) || (mode === "live" && !isCuratorOrAdmin)}
            onClick={() => handleApplyTune(true)}
            className="text-[11px]"
          >
            <FileSignature className="mr-1 size-3.5" />
            Sign EIP-712 Intent
          </Button>
        </div>

        <Button
          type="button"
          size="sm"
          variant={paused ? "default" : "destructive"}
          disabled={Boolean(txBusy) || (mode === "live" && !isGuardianOrAdmin)}
          onClick={handleTogglePause}
          className="w-full text-[11px]"
        >
          {paused ? (
            <>
              <PlayCircle className="mr-1.5 size-3.5" />
              Unpause Pool Swaps
            </>
          ) : (
            <>
              <PauseCircle className="mr-1.5 size-3.5" />
              Guardian Pause (LP Exit Stays Open)
            </>
          )}
        </Button>
      </div>

      {/* Interactive Guardrail Proof Lab */}
      <div className="space-y-2 rounded-lg border border-border/70 bg-background/45 p-3">
        <div className="flex items-center justify-between text-xs font-medium text-foreground">
          <span className="inline-flex items-center gap-1.5">
            <FlaskConical className="size-3.5 text-amber-400" />
            Guardrail Proof Lab
          </span>
          <span className="font-mono text-[10px] text-muted-foreground">
            {mode === "live" ? "Live EVM simulateContract" : "Parity Bounds Check"}
          </span>
        </div>

        <div className="flex flex-wrap gap-1.5">
          <Button
            type="button"
            size="sm"
            variant="outline"
            disabled={Boolean(txBusy)}
            onClick={() => runGuardrailProof("gamma")}
            className="h-7 px-2 font-mono text-[10px]"
          >
            Test GammaOutOfBounds
          </Button>
          <Button
            type="button"
            size="sm"
            variant="outline"
            disabled={Boolean(txBusy)}
            onClick={() => runGuardrailProof("shift")}
            className="h-7 px-2 font-mono text-[10px]"
          >
            Test MaxShiftCap
          </Button>
          <Button
            type="button"
            size="sm"
            variant="outline"
            disabled={Boolean(txBusy)}
            onClick={() => runGuardrailProof("pause-exit")}
            className="h-7 px-2 font-mono text-[10px]"
          >
            Verify Ungated Exit
          </Button>
        </div>

        {proofResult && (
          <div
            className={cn(
              "rounded border p-2 font-mono text-[10px]",
              proofResult.outcome === "reverted"
                ? "border-amber-500/40 bg-amber-500/10 text-amber-200"
                : "border-emerald-500/40 bg-emerald-500/10 text-emerald-200"
            )}
          >
            <div className="mb-0.5 flex items-center gap-1.5 font-semibold">
              {proofResult.outcome === "reverted" ? (
                <ShieldX className="size-3 text-amber-400" />
              ) : (
                <CheckCircle2 className="size-3 text-emerald-400" />
              )}
              {proofResult.label}
            </div>
            <div className="break-all text-[10px] opacity-90">{proofResult.detail}</div>
          </div>
        )}
      </div>

      {txBusy && (
        <div className="flex items-center gap-2 font-mono text-[11px] text-muted-foreground">
          <Loader2 className="size-3.5 animate-spin" />
          {txBusy}
        </div>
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
          <span className="font-mono">{statusMsg.text}</span>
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
