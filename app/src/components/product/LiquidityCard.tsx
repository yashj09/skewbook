"use client"

import * as React from "react"
import { maxUint256 } from "viem"
import { toast } from "sonner"

import { ConnectMenu } from "@/components/site/ConnectMenu"
import { Button } from "@/components/ui/button"
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card"
import { Field, FieldDescription, FieldError, FieldGroup, FieldLabel } from "@/components/ui/field"
import {
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  InputGroupText,
} from "@/components/ui/input-group"
import { Skeleton } from "@/components/ui/skeleton"
import { Spinner } from "@/components/ui/spinner"
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs"
import { ToggleGroup, ToggleGroupItem } from "@/components/ui/toggle-group"
import { demoTokenAbi, skewBookAbi } from "@/generated/abis"
import { unichainSepoliaDeployment } from "@/generated/deployments"
import { ACTION_TOAST_ID, useDesk, type PoolView } from "@/lib/desk-state"
import { TIER_COPY, buildDepositQuote, buildWithdrawQuote, formatUsd } from "@/lib/product-view"
import { getTierConfig } from "@/lib/skewbook-chain"
import { buildDepositPlan, depositStep, withdrawShares } from "@/lib/testnet"
import { useTestnetTx } from "@/lib/use-testnet-tx"

const ETH_PRESETS = ["0.5", "1", "2"] as const
const WITHDRAW_PRESETS = ["25", "50", "75", "100"] as const

function parseAmount(input: string): number {
  return /^\d*\.?\d+$/.test(input.trim()) ? Number(input) : 0
}

/** The one button under a Testnet form while no wallet is ready. */
function WalletGate({ connected, onSwitch }: { connected: boolean; onSwitch: () => void }) {
  return connected ? (
    <Button type="button" size="lg" className="w-full" onClick={onSwitch}>
      Switch to Unichain Sepolia
    </Button>
  ) : (
    <ConnectMenu align="center">
      <Button type="button" size="lg" className="w-full">
        Connect a wallet
      </Button>
    </ConnectMenu>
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
  const who = testnet ? "This wallet" : "The demo wallet"

  const error = !quote.ok
    ? quote.message
    : pool.tier.paused
      ? "This pool is paused. New deposits wait; withdrawals stay open."
      : (!testnet || wallet.connected) && amount > walletEth
        ? `${who} does not hold that much ETH.`
        : (!testnet || wallet.connected) && quote.usdcAmount > walletUsdc
          ? `${who} does not hold enough USDC to go with that ETH.`
          : null

  const submitDemo = () => {
    const outcome = demo.deposit(amount)
    if (!outcome.ok) {
      toast.error(outcome.message, { id: ACTION_TOAST_ID })
      return
    }
    toast.success(
      `Deposited ${outcome.eth.toFixed(3)} ETH and ${formatUsd(outcome.usdc)} USDC into the ${poolName} pool.`,
      { id: ACTION_TOAST_ID }
    )
  }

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
      { pending: `Approve ${token} for the ${poolName} pool in your wallet`, done: `${token} approved for the ${poolName} pool` },
      () =>
        tx.writeContract({
          address:
            token === "ETH" ? unichainSepoliaDeployment.demoWeth : unichainSepoliaDeployment.demoUsdc,
          abi: demoTokenAbi,
          functionName: "approve",
          args: [hook, maxUint256],
        })
    )

  const depositOnChain = () => {
    if (!plan || !wallet.address) return
    const receiver = wallet.address
    return tx.send(
      { pending: "Confirm the deposit in your wallet", done: `Deposited into the ${poolName} pool` },
      () =>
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
    if (!testnet) submitDemo()
    else if (step === "deposit") void depositOnChain()
  }

  const busyIcon = tx.busy ? <Spinner data-icon="inline-start" /> : null
  let action: React.ReactNode = (
    <Button type="submit" size="lg" className="w-full" disabled={Boolean(error)}>
      Deposit in Demo
    </Button>
  )
  if (testnet) {
    if (step === "connect" || step === "switch-network") {
      action = <WalletGate connected={step === "switch-network"} onSwitch={() => void tx.ensureChain()} />
    } else if (step === "approve-eth" || step === "approve-usdc") {
      const token = step === "approve-eth" ? "ETH" : "USDC"
      action = (
        <Button
          type="button"
          size="lg"
          className="w-full"
          disabled={tx.busy || Boolean(error)}
          onClick={() => void approve(token)}
        >
          {busyIcon}
          Approve {token} ({step === "approve-eth" ? "1" : "2"} of 3)
        </Button>
      )
    } else {
      action = (
        <Button
          type="submit"
          size="lg"
          className="w-full"
          disabled={tx.busy || Boolean(error) || step !== "deposit"}
        >
          {busyIcon}
          Deposit
        </Button>
      )
    }
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-5">
      <FieldGroup>
        <Field data-invalid={error ? true : undefined}>
          <FieldLabel htmlFor={id}>ETH to deposit</FieldLabel>
          <InputGroup>
            <InputGroupInput
              id={id}
              inputMode="decimal"
              autoComplete="off"
              value={ethInput}
              onChange={(e) => setEthInput(e.target.value)}
              aria-invalid={error ? true : undefined}
              className="tabular-nums"
            />
            <InputGroupAddon align="inline-end">
              <InputGroupText>ETH</InputGroupText>
            </InputGroupAddon>
          </InputGroup>
          <ToggleGroup
            type="single"
            variant="outline"
            size="sm"
            value={ethInput}
            onValueChange={(next) => next && setEthInput(next)}
            aria-label="Quick amounts"
          >
            {ETH_PRESETS.map((preset) => (
              <ToggleGroupItem key={preset} value={preset} className="tabular-nums">
                {preset}
              </ToggleGroupItem>
            ))}
          </ToggleGroup>
          {error ? (
            <FieldError>{error}</FieldError>
          ) : (
            <FieldDescription aria-live="polite">
              You also add{" "}
              <span className="text-foreground tabular-nums">
                {quote.ok ? formatUsd(quote.usdcAmount) : "$0.00"}
              </span>{" "}
              USDC, in the pool&rsquo;s current ratio.
            </FieldDescription>
          )}
        </Field>
      </FieldGroup>
      {action}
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
    toast.success(
      `Withdrew ${pct}% from the ${poolName} pool: ${outcome.eth.toFixed(3)} ETH and ${formatUsd(outcome.usdc)} USDC.`,
      { id: ACTION_TOAST_ID }
    )
  }

  const ready = !testnet || (wallet.connected && wallet.rightChain)

  return (
    <form onSubmit={submit} className="flex flex-col gap-5">
      <FieldGroup>
        <Field>
          <FieldLabel id={labelId}>Share of your position</FieldLabel>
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
              <ToggleGroupItem key={preset} value={preset} className="flex-1 tabular-nums">
                {preset}%
              </ToggleGroupItem>
            ))}
          </ToggleGroup>
          <FieldDescription aria-live="polite">
            {hasPosition ? (
              <>
                You get back about{" "}
                <span className="text-foreground tabular-nums">{quote.eth.toFixed(3)}</span> ETH
                and <span className="text-foreground tabular-nums">{formatUsd(quote.usdc)}</span>{" "}
                USDC. Withdrawing is never blocked, even while the pool is paused.
              </>
            ) : testnet && !wallet.connected ? (
              "Connect a wallet to see your position in this pool."
            ) : (
              "There is nothing to withdraw from this pool."
            )}
          </FieldDescription>
        </Field>
      </FieldGroup>
      {ready ? (
        <Button type="submit" size="lg" variant="outline" className="w-full" disabled={!hasPosition || tx.busy}>
          {tx.busy && <Spinner data-icon="inline-start" />}
          {testnet ? "Withdraw" : "Withdraw in Demo"}
        </Button>
      ) : (
        <WalletGate connected={wallet.connected} onSwitch={() => void tx.ensureChain()} />
      )}
    </form>
  )
}

/** Deposit and withdraw for the selected pool, in Demo or on Unichain Sepolia. */
export function LiquidityCard({ className }: { className?: string }) {
  const { tierKey, pool } = useDesk()

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>{TIER_COPY[tierKey].name} pool</CardTitle>
        <CardDescription>
          You add both tokens in the pool&rsquo;s current ratio and can take them back at any
          time.
        </CardDescription>
      </CardHeader>
      <CardContent>
        {pool ? (
          <Tabs defaultValue="deposit">
            <TabsList variant="line">
              <TabsTrigger value="deposit">Deposit</TabsTrigger>
              <TabsTrigger value="withdraw">Withdraw</TabsTrigger>
            </TabsList>
            <TabsContent value="deposit" className="pt-3">
              <DepositForm pool={pool} />
            </TabsContent>
            <TabsContent value="withdraw" className="pt-3">
              <WithdrawForm pool={pool} />
            </TabsContent>
          </Tabs>
        ) : (
          <div className="flex flex-col gap-4" aria-busy>
            <Skeleton className="h-8 w-40" />
            <Skeleton className="h-8 w-full" />
            <Skeleton className="h-12 w-full" />
          </div>
        )}
      </CardContent>
    </Card>
  )
}
