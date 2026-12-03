"use client"

import * as React from "react"
import { maxUint256 } from "viem"
import { toast } from "sonner"

import { AmountField, FaucetButton, WalletGate, parseAmount } from "@/components/app/parts"
import { Button } from "@/components/ui/button"
import { Field, FieldDescription, FieldLabel } from "@/components/ui/field"
import { Spinner } from "@/components/ui/spinner"
import { ToggleGroup, ToggleGroupItem } from "@/components/ui/toggle-group"
import { demoTokenAbi, skewBookAbi } from "@/generated/abis"
import { unichainSepoliaDeployment } from "@/generated/deployments"
import { ACTION_TOAST_ID, useDesk, type PoolView } from "@/lib/desk-state"
import { TIER_COPY, buildDepositQuote, buildWithdrawQuote, formatPct, formatUsd } from "@/lib/product-view"
import { getTierConfig } from "@/lib/skewbook-chain"
import { buildDepositPlan, depositStep, withdrawShares } from "@/lib/testnet"
import { useTestnetTx } from "@/lib/use-testnet-tx"

const WITHDRAW_PRESETS = ["25", "50", "75", "100"] as const
type Action = "deposit" | "withdraw"

/** What the person holds in the selected pool, as one figure and one line. */
function Position({ pool }: { pool: PoolView }) {
  const { mode, wallet } = useDesk()
  const p = pool.position
  if (!p.hasPosition) {
    return (
      <div className="flex flex-col gap-1 rounded-xl bg-muted p-4">
        <span className="text-sm text-muted-foreground">Your position</span>
        <span className="text-sm text-pretty">
          {mode === "testnet" && !wallet.connected
            ? "Connect a wallet to see your position."
            : "Nothing here yet. Deposit to earn the pool's spread."}
        </span>
      </div>
    )
  }
  return (
    <div className="flex flex-col gap-1 rounded-xl bg-muted p-4" aria-live="polite">
      <span className="flex items-baseline justify-between gap-3 text-sm text-muted-foreground">
        Your position
        <span className="tabular-nums">{formatPct(p.sharePct, p.sharePct < 0.1 ? 4 : 1)} of pool</span>
      </span>
      <span className="text-3xl font-medium tracking-tight tabular-nums">{formatUsd(p.valueUsd)}</span>
      <span className="text-sm text-muted-foreground tabular-nums">
        {p.eth.toFixed(3)} ETH · {formatUsd(p.usdc)} USDC
      </span>
    </div>
  )
}

function DepositForm({ pool }: { pool: PoolView }) {
  const { mode, tierKey, walletEth, walletUsdc, demo, live, wallet } = useDesk()
  const tx = useTestnetTx()
  const [ethInput, setEthInput] = React.useState<string>("1")
  const id = React.useId()
  const amount = parseAmount(ethInput)
  const quote = React.useMemo(() => buildDepositQuote(pool.tier, amount), [pool.tier, amount])
  const plan = React.useMemo(() => buildDepositPlan(pool.tier, amount), [pool.tier, amount])
  const testnet = mode === "testnet"
  const poolName = TIER_COPY[tierKey].name
  const who = testnet ? "this wallet" : "the demo wallet"
  const showBalance = !testnet || wallet.connected

  const error =
    ethInput.trim() === ""
      ? null
      : !quote.ok
        ? quote.message
        : pool.tier.paused
          ? "This pool is paused. Deposits wait; withdrawals stay open."
          : showBalance && amount > walletEth
            ? `Not enough ETH in ${who}.`
            : showBalance && quote.usdcAmount > walletUsdc
              ? `Not enough USDC in ${who} to go with that ETH.`
              : null

  const { hook } = getTierConfig(tierKey)
  const b = live.balances
  const step = plan
    ? depositStep(wallet, {
        plan,
        paused: pool.tier.paused,
        wethBalance: b?.weth ?? 0n,
        usdcBalance: b?.usdc ?? 0n,
        wethAllowance: b?.wethAllowanceHook ?? 0n,
        usdcAllowance: b?.usdcAllowanceHook ?? 0n,
      })
    : null

  const approve = (token: "ETH" | "USDC") =>
    tx.send(
      { pending: `Approve ${token} in your wallet`, done: `${token} approved for the ${poolName} pool` },
      () =>
        tx.writeContract({
          address: token === "ETH" ? unichainSepoliaDeployment.demoWeth : unichainSepoliaDeployment.demoUsdc,
          abi: demoTokenAbi,
          functionName: "approve",
          args: [hook, maxUint256],
        })
    )

  const depositOnChain = () => {
    if (!plan || !wallet.address) return
    const receiver = wallet.address
    return tx.send({ pending: "Confirm the deposit in your wallet", done: `Deposited into the ${poolName} pool` }, () =>
      tx.writeContract({
        address: hook,
        abi: skewBookAbi,
        functionName: "deposit",
        args: [plan.amount0Desired, plan.amount1Desired, plan.minShares, receiver],
      })
    )
  }

  const submit = (event: React.FormEvent) => {
    event.preventDefault()
    if (error || !quote.ok) return
    if (testnet) {
      if (step === "deposit") void depositOnChain()
      return
    }
    const outcome = demo.deposit(amount)
    if (!outcome.ok) {
      toast.error(outcome.message, { id: ACTION_TOAST_ID })
      return
    }
    toast.success(`Deposited ${outcome.eth.toFixed(3)} ETH and ${formatUsd(outcome.usdc)} USDC.`, {
      id: ACTION_TOAST_ID,
    })
  }

  const blocked = Boolean(error) || !quote.ok
  const busyIcon = tx.busy ? <Spinner data-icon="inline-start" /> : null
  let action: React.ReactNode = (
    <Button type="submit" size="xl" className="w-full" disabled={blocked}>
      Deposit
    </Button>
  )
  if (testnet) {
    if (step === "connect" || step === "switch-network") {
      action = <WalletGate connected={step === "switch-network"} onSwitch={() => void tx.ensureChain()} />
    } else if (step === "approve-eth" || step === "approve-usdc") {
      const token = step === "approve-eth" ? "ETH" : "USDC"
      action = (
        <Button type="button" size="xl" className="w-full" disabled={tx.busy || blocked} onClick={() => void approve(token)}>
          {busyIcon}
          Approve {token} ({step === "approve-eth" ? "1" : "2"} of 3)
        </Button>
      )
    } else {
      action = (
        <Button type="submit" size="xl" className="w-full" disabled={tx.busy || blocked || step !== "deposit"}>
          {busyIcon}
          Deposit
        </Button>
      )
    }
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-4">
      <AmountField
        id={id}
        label="ETH to add"
        token="ETH"
        value={ethInput}
        onChange={setEthInput}
        error={error}
        hint={
          <>
            <span className="tabular-nums">
              + {quote.ok ? formatUsd(quote.usdcAmount) : "$0.00"} USDC
            </span>
            {showBalance && <span className="tabular-nums">Balance {walletEth.toFixed(4)} ETH</span>}
          </>
        }
      />
      {action}
      {testnet && wallet.connected && <FaucetButton className="self-center text-muted-foreground" />}
    </form>
  )
}

function WithdrawForm({ pool }: { pool: PoolView }) {
  const { mode, tierKey, demo, wallet } = useDesk()
  const tx = useTestnetTx()
  const [pct, setPct] = React.useState<string>("25")
  const quote = React.useMemo(() => buildWithdrawQuote(pool.tier, Number(pct)), [pool.tier, pct])
  const testnet = mode === "testnet"
  const poolName = TIER_COPY[tierKey].name
  const hasPosition = pool.position.hasPosition
  const labelId = React.useId()

  const withdrawOnChain = () => {
    if (!wallet.address) return
    const shares = withdrawShares(pool.tier.userShares, Number(pct))
    const receiver = wallet.address
    return tx.send(
      { pending: "Confirm the withdrawal in your wallet", done: `Withdrew ${pct}% from the ${poolName} pool` },
      () =>
        tx.writeContract({
          address: getTierConfig(tierKey).hook,
          abi: skewBookAbi,
          functionName: "withdraw",
          args: [shares, 0n, 0n, receiver],
        })
    )
  }

  const submit = (event: React.FormEvent) => {
    event.preventDefault()
    if (!hasPosition) return
    if (testnet) {
      void withdrawOnChain()
      return
    }
    const outcome = demo.withdraw(Number(pct))
    if (!outcome.ok) {
      toast.error(outcome.message, { id: ACTION_TOAST_ID })
      return
    }
    toast.success(`Withdrew ${outcome.eth.toFixed(3)} ETH and ${formatUsd(outcome.usdc)} USDC.`, {
      id: ACTION_TOAST_ID,
    })
  }

  const ready = !testnet || (wallet.connected && wallet.rightChain)

  return (
    <form onSubmit={submit} className="flex flex-col gap-4">
      <Field>
        <FieldLabel id={labelId} className="font-normal text-muted-foreground">
          Withdraw
        </FieldLabel>
        <ToggleGroup
          type="single"
          variant="outline"
          spacing={0}
          value={pct}
          onValueChange={(next) => next && setPct(next)}
          aria-labelledby={labelId}
          className="w-full"
        >
          {WITHDRAW_PRESETS.map((preset) => (
            <ToggleGroupItem key={preset} value={preset} className="h-10 flex-1 tabular-nums">
              {preset}%
            </ToggleGroupItem>
          ))}
        </ToggleGroup>
        <FieldDescription aria-live="polite" className="tabular-nums">
          {hasPosition
            ? `You get ${quote.eth.toFixed(3)} ETH + ${formatUsd(quote.usdc)} USDC. Never blocked, even when paused.`
            : "There is nothing to withdraw from this pool."}
        </FieldDescription>
      </Field>
      {ready ? (
        <Button type="submit" size="xl" className="w-full" disabled={!hasPosition || tx.busy}>
          {tx.busy && <Spinner data-icon="inline-start" />}
          Withdraw
        </Button>
      ) : (
        <WalletGate connected={wallet.connected} onSwitch={() => void tx.ensureChain()} />
      )}
    </form>
  )
}

/** Position on top, then deposit or withdraw for the selected pool. */
export function PoolPanel({ pool }: { pool: PoolView }) {
  const [action, setAction] = React.useState<Action>("deposit")
  return (
    <div className="flex flex-col gap-4">
      <Position pool={pool} />
      <ToggleGroup
        type="single"
        variant="outline"
        spacing={0}
        size="sm"
        value={action}
        onValueChange={(next) => (next === "deposit" || next === "withdraw") && setAction(next)}
        aria-label="Deposit or withdraw"
        className="w-full"
      >
        <ToggleGroupItem value="deposit" className="flex-1">
          Deposit
        </ToggleGroupItem>
        <ToggleGroupItem value="withdraw" className="flex-1">
          Withdraw
        </ToggleGroupItem>
      </ToggleGroup>
      {action === "deposit" ? <DepositForm pool={pool} /> : <WithdrawForm pool={pool} />}
    </div>
  )
}
