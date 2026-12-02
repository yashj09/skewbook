"use client"

import * as React from "react"
import Link from "next/link"
import { maxUint256 } from "viem"
import { ChevronDownIcon } from "lucide-react"
import { toast } from "sonner"

import { Advanced, DetailRow } from "@/components/product/Advanced"
import { ConnectMenu } from "@/components/site/ConnectMenu"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import {
  Card,
  CardAction,
  CardContent,
  CardDescription,
  CardFooter,
  CardHeader,
  CardTitle,
} from "@/components/ui/card"
import { Collapsible, CollapsibleContent, CollapsibleTrigger } from "@/components/ui/collapsible"
import { Field, FieldDescription, FieldError, FieldGroup, FieldLabel } from "@/components/ui/field"
import {
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  InputGroupText,
} from "@/components/ui/input-group"
import { Separator } from "@/components/ui/separator"
import { Skeleton } from "@/components/ui/skeleton"
import { Spinner } from "@/components/ui/spinner"
import { ToggleGroup, ToggleGroupItem } from "@/components/ui/toggle-group"
import { demoTokenAbi, pythAbi, skewBookRouterAbi } from "@/generated/abis"
import { unichainSepoliaDeployment, type TierKey } from "@/generated/deployments"
import { ACTION_TOAST_ID, useDesk, type PoolView } from "@/lib/desk-state"
import {
  TIER_COPY,
  buildSwapQuote,
  explainSwapPrice,
  formatPct,
  formatSignedUsd,
  formatUsd,
  type SwapSide,
} from "@/lib/product-view"
import { fetchLatestPythEthUsd } from "@/lib/pyth"
import { getSimMetrics, previewSimSwap } from "@/lib/sim-engine"
import { getTierConfig, quoteLiveTierViaV4Quoter, sepoliaPublicClient } from "@/lib/skewbook-chain"
import { buildSwapPlan, deadlineFrom, minAmountOut, swapStep } from "@/lib/testnet"
import { useTestnetTx } from "@/lib/use-testnet-tx"
import { cn } from "@/lib/utils"

const SIDE = {
  sellEth: {
    label: "Sell ETH",
    pay: "ETH",
    receive: "USDC",
    presets: ["0.5", "1", "2.5"],
    start: "1",
    receiveDigits: 2,
  },
  buyEth: {
    label: "Buy ETH",
    pay: "USDC",
    receive: "ETH",
    presets: ["500", "1000", "2500"],
    start: "1000",
    receiveDigits: 4,
  },
} as const satisfies Record<SwapSide, unknown>

function parseAmount(input: string): number {
  return /^\d*\.?\d+$/.test(input.trim()) ? Number(input) : 0
}

type ChainQuote =
  | { status: "idle" }
  | { status: "checking"; key: string }
  | { status: "verified"; key: string; amountOut: bigint; gas: bigint }
  | { status: "failed"; key: string }

/** In Testnet, the same quote from Uniswap's V4Quoter on Unichain Sepolia, debounced as you type. */
function useChainQuote(enabled: boolean, tierKey: TierKey, zeroForOne: boolean, amountIn: bigint) {
  const key = `${tierKey}-${zeroForOne}-${amountIn}`
  const [result, setResult] = React.useState<ChainQuote>({ status: "idle" })

  React.useEffect(() => {
    if (!enabled || amountIn <= 0n) return
    let cancelled = false
    const timer = window.setTimeout(() => {
      setResult({ status: "checking", key })
      quoteLiveTierViaV4Quoter(tierKey, zeroForOne, amountIn)
        .then((res) => {
          if (!cancelled) {
            setResult({ status: "verified", key, amountOut: res.amountOut, gas: res.gasEstimate })
          }
        })
        .catch(() => {
          // The local quote runs the same pricing code, so it stays on screen.
          if (!cancelled) setResult({ status: "failed", key })
        })
    }, 260)
    return () => {
      cancelled = true
      window.clearTimeout(timer)
    }
  }, [enabled, key, tierKey, zeroForOne, amountIn])

  if (!enabled || amountIn <= 0n || ("key" in result && result.key !== key)) {
    return { status: enabled && amountIn > 0n ? "checking" : "idle" } as ChainQuote
  }
  return result
}

function SwapSkeleton({ className }: { className?: string }) {
  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>Swap</CardTitle>
        <CardDescription>Reading the pool on Unichain Sepolia</CardDescription>
      </CardHeader>
      <CardContent className="flex flex-col gap-4" aria-busy>
        <Skeleton className="h-8 w-full" />
        <Skeleton className="h-8 w-full" />
        <Skeleton className="h-12 w-2/3" />
      </CardContent>
    </Card>
  )
}

/** Amount in, amount out, and how that compares with a normal pool. Demo or Testnet. */
export function SwapCard({ className }: { className?: string }) {
  const { pool } = useDesk()
  if (!pool) return <SwapSkeleton className={className} />
  return <SwapForm pool={pool} className={className} />
}

function SwapForm({ pool, className }: { pool: PoolView; className?: string }) {
  const { mode, tierKey, walletEth, walletUsdc, demo, live, wallet } = useDesk()
  const tx = useTestnetTx()
  const [side, setSide] = React.useState<SwapSide>("sellEth")
  const [amountInput, setAmountInput] = React.useState<string>(SIDE.sellEth.start)
  const [detailsOpen, setDetailsOpen] = React.useState(false)
  const amountId = React.useId()

  const testnet = mode === "testnet"
  const copy = SIDE[side]
  const amount = parseAmount(amountInput)
  const quote = React.useMemo(() => buildSwapQuote(pool.tier, side, amount), [pool.tier, side, amount])
  const plan = React.useMemo(() => buildSwapPlan(side, amountInput), [side, amountInput])
  const chainQuote = useChainQuote(testnet && quote.ok, tierKey, plan.zeroForOne, plan.amountIn)
  const metrics = getSimMetrics(pool.tier)

  const verifiedOut =
    chainQuote.status === "verified" ? Number(chainQuote.amountOut) / 10 ** plan.outDecimals : null
  const receive = quote.ok ? (verifiedOut ?? quote.receiveAmount) : 0
  const vsNormalUsd = quote.ok
    ? quote.vsNormalPoolUsd +
      (receive - quote.receiveAmount) * (side === "sellEth" ? 1 : metrics.midUsd)
    : 0

  const walletBalance = side === "sellEth" ? walletEth : walletUsdc
  const demoShort = !testnet && amount > walletBalance
  const error = !quote.ok
    ? quote.message
    : demoShort
      ? `The demo wallet does not hold that much ${copy.pay}.`
      : null

  const balances = live.balances
  const step = swapStep(wallet, {
    amountIn: plan.amountIn,
    balance: (side === "sellEth" ? balances?.weth : balances?.usdc) ?? 0n,
    allowance:
      (side === "sellEth" ? balances?.wethAllowanceRouter : balances?.usdcAllowanceRouter) ?? 0n,
  })
  const noGas = testnet && wallet.connected && balances !== null && balances.nativeEth === 0n

  const receiveText = receive.toLocaleString("en-US", {
    minimumFractionDigits: copy.receiveDigits,
    maximumFractionDigits: copy.receiveDigits,
  })

  const swapDemo = () => {
    if (!quote.ok) return
    const outcome = demo.swap(side, amount)
    if (!outcome.ok) {
      toast.error(outcome.message, { id: ACTION_TOAST_ID })
      return
    }
    toast.success(
      `${side === "sellEth" ? "Sold" : "Bought"} ETH: paid ${amountInput} ${copy.pay}, received ${receiveText} ${copy.receive}.`,
      { id: ACTION_TOAST_ID }
    )
  }

  const approve = () =>
    tx.send(
      { pending: `Approve ${copy.pay} in your wallet`, done: `${copy.pay} approved for swaps` },
      () =>
        tx.writeContract({
          address: plan.inToken,
          abi: demoTokenAbi,
          functionName: "approve",
          args: [unichainSepoliaDeployment.router, maxUint256],
        })
    )

  // Ported from the old desk: bundle a fresh Pyth price when Hermes answers, otherwise
  // swap on the pool's own price record. Either way, accept at most 1% less than quoted.
  const swapOnChain = () => {
    const localOut = previewSimSwap(pool.tier, side, amount)
    const quotedOut =
      chainQuote.status === "verified"
        ? chainQuote.amountOut
        : localOut.ok
          ? localOut.quote.amountOut
          : 0n
    return tx.send(
      {
        pending: "Confirm the swap in your wallet",
        done: `Swapped ${amountInput} ${copy.pay} for about ${receiveText} ${copy.receive}`,
      },
      async () => {
        const d = unichainSepoliaDeployment
        const { poolKey } = getTierConfig(tierKey)
        const minOut = minAmountOut(quotedOut)
        const deadline = deadlineFrom(Date.now())
        const pyth = await fetchLatestPythEthUsd(4000)
        if (pyth.ok && pyth.vaaUpdateData.length > 0) {
          const fee = await sepoliaPublicClient.readContract({
            address: d.pyth,
            abi: pythAbi,
            functionName: "getUpdateFee",
            args: [pyth.vaaUpdateData],
          })
          return tx.writeContract({
            address: d.router,
            abi: skewBookRouterAbi,
            functionName: "swapExactWithPyth",
            args: [poolKey, d.pyth, pyth.vaaUpdateData, plan.params, minOut, deadline],
            value: fee,
          })
        }
        return tx.writeContract({
          address: d.router,
          abi: skewBookRouterAbi,
          functionName: "swap",
          args: [poolKey, plan.params, minOut, deadline],
        })
      }
    )
  }

  const busyIcon = tx.busy ? <Spinner data-icon="inline-start" /> : null
  let action: React.ReactNode
  if (!testnet) {
    action = (
      <Button size="lg" className="w-full" disabled={Boolean(error)} onClick={swapDemo}>
        Swap in Demo
      </Button>
    )
  } else if (step === "connect") {
    action = (
      <ConnectMenu align="center">
        <Button size="lg" className="w-full">
          Connect a wallet
        </Button>
      </ConnectMenu>
    )
  } else if (step === "switch-network") {
    action = (
      <Button size="lg" className="w-full" onClick={() => void tx.ensureChain()}>
        Switch to Unichain Sepolia
      </Button>
    )
  } else if (step === "no-funds") {
    action = (
      <Button asChild size="lg" className="w-full">
        <Link href="/earn">Get test {copy.pay} on Earn</Link>
      </Button>
    )
  } else if (step === "approve") {
    action = (
      <Button
        size="lg"
        className="w-full"
        disabled={tx.busy || !quote.ok}
        onClick={() => void approve()}
      >
        {busyIcon}
        Approve {copy.pay}, then swap
      </Button>
    )
  } else {
    action = (
      <Button
        size="lg"
        className="w-full"
        disabled={tx.busy || !quote.ok}
        onClick={() => void swapOnChain()}
      >
        {busyIcon}
        Swap
      </Button>
    )
  }

  const walletLine = !testnet ? (
    <>
      Demo wallet: <span className="tabular-nums">{walletEth.toFixed(2)}</span> ETH,{" "}
      <span className="tabular-nums">{formatUsd(walletUsdc, 0)}</span> USDC
    </>
  ) : wallet.connected ? (
    <>
      Your wallet: <span className="tabular-nums">{walletEth.toFixed(4)}</span> ETH,{" "}
      <span className="tabular-nums">{formatUsd(walletUsdc, 2)}</span> USDC
    </>
  ) : (
    "Connect a wallet to trade on Unichain Sepolia."
  )

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>Swap</CardTitle>
        <CardDescription>{walletLine}</CardDescription>
        <CardAction>
          <Badge variant="secondary">{TIER_COPY[tierKey].name} pool</Badge>
        </CardAction>
      </CardHeader>

      <CardContent className="flex flex-col gap-5">
        <ToggleGroup
          type="single"
          variant="outline"
          spacing={0}
          value={side}
          onValueChange={(next) => {
            if (next !== "sellEth" && next !== "buyEth") return
            setSide(next)
            setAmountInput(SIDE[next].start)
          }}
          aria-label="Trade direction"
          className="w-full"
        >
          <ToggleGroupItem value="sellEth" className="flex-1">
            {SIDE.sellEth.label}
          </ToggleGroupItem>
          <ToggleGroupItem value="buyEth" className="flex-1">
            {SIDE.buyEth.label}
          </ToggleGroupItem>
        </ToggleGroup>

        <FieldGroup>
          <Field data-invalid={error ? true : undefined}>
            <FieldLabel htmlFor={amountId}>You pay</FieldLabel>
            <InputGroup>
              <InputGroupInput
                id={amountId}
                inputMode="decimal"
                autoComplete="off"
                value={amountInput}
                onChange={(e) => setAmountInput(e.target.value)}
                aria-invalid={error ? true : undefined}
                className="tabular-nums"
              />
              <InputGroupAddon align="inline-end">
                <InputGroupText>{copy.pay}</InputGroupText>
              </InputGroupAddon>
            </InputGroup>
            <ToggleGroup
              type="single"
              variant="outline"
              size="sm"
              value={amountInput}
              onValueChange={(next) => next && setAmountInput(next)}
              aria-label="Quick amounts"
            >
              {copy.presets.map((preset) => (
                <ToggleGroupItem key={preset} value={preset} className="tabular-nums">
                  {preset}
                </ToggleGroupItem>
              ))}
            </ToggleGroup>
            {error ? (
              <FieldError>{error}</FieldError>
            ) : noGas ? (
              <FieldDescription>
                This wallet has no Unichain Sepolia ETH to pay for gas.
              </FieldDescription>
            ) : (
              <FieldDescription className="sr-only">Amount of {copy.pay} to pay</FieldDescription>
            )}
          </Field>
        </FieldGroup>

        <Separator />

        <div className="flex flex-col gap-1" aria-live="polite">
          <span className="text-sm text-muted-foreground">You receive</span>
          <span className="flex flex-wrap items-baseline gap-x-2">
            <span className="text-2xl font-extralight tabular-nums">
              {quote.ok ? receiveText : "0"}
            </span>
            <span className="text-base text-muted-foreground">{copy.receive}</span>
          </span>
          {testnet && quote.ok && (
            <span className="flex items-center gap-2 text-xs text-muted-foreground">
              {chainQuote.status === "verified" ? (
                <>
                  <span aria-hidden className="size-1.5 rounded-full bg-primary" />
                  Checked against Uniswap&rsquo;s quoter on Unichain Sepolia
                </>
              ) : chainQuote.status === "failed" ? (
                "The on-chain quoter did not answer; this is the local quote."
              ) : (
                <>
                  <Spinner aria-hidden className="size-3" />
                  Checking on chain
                </>
              )}
            </span>
          )}
        </div>

        <div className="flex items-baseline justify-between gap-4 text-sm">
          <span className="text-muted-foreground">vs a normal pool</span>
          {quote.ok ? (
            <span className={cn(vsNormalUsd >= 0 ? "text-positive" : "text-caution")}>
              <span className="tabular-nums">{formatSignedUsd(vsNormalUsd)}</span>{" "}
              {vsNormalUsd >= 0 ? "better" : "worse"}
            </span>
          ) : (
            <span className="text-muted-foreground">No quote</span>
          )}
        </div>

        <Collapsible open={detailsOpen} onOpenChange={setDetailsOpen}>
          <CollapsibleTrigger asChild>
            <Button variant="ghost" size="sm" className="-ml-2.5">
              Details
              <ChevronDownIcon
                data-icon="inline-end"
                className={cn("transition-transform", detailsOpen && "rotate-180")}
              />
            </Button>
          </CollapsibleTrigger>
          <CollapsibleContent>
            {quote.ok ? (
              <div className="flex flex-col gap-3 pt-3 text-sm">
                <p className="text-pretty">Why this price</p>
                <p className="text-pretty text-muted-foreground">{explainSwapPrice(quote)}</p>
                <dl className="flex flex-col gap-2">
                  <DetailRow label="Price per ETH">{formatUsd(quote.pricePerEthUsd)}</DetailRow>
                  <DetailRow label="Compared with the fair price">
                    {formatPct(quote.vsFairPct)} {quote.vsFairPct >= 0 ? "better" : "worse"}
                  </DetailRow>
                  <DetailRow label="Vault ETH share after">
                    {quote.ethShareBeforePct.toFixed(1)}% to {quote.ethShareAfterPct.toFixed(1)}%
                  </DetailRow>
                  <DetailRow label="Spread when balanced">
                    {formatPct(pool.lean.restingSpreadBps / 100)} each side
                  </DetailRow>
                  <div className="flex items-baseline justify-between gap-4">
                    <dt className="text-muted-foreground">Fair price source</dt>
                    <dd className="text-right">
                      {testnet ? "Pyth, refreshed with each swap" : "Pyth (fixed in Demo)"}
                    </dd>
                  </div>
                </dl>
                <p className="text-xs text-muted-foreground">
                  A normal pool here means a 0.05% fee pool trading at the fair price.
                </p>
                <Advanced
                  rows={[
                    ["Mid price s", formatUsd(metrics.midUsd)],
                    ["Reservation price r", formatUsd(metrics.reservationUsd)],
                    ["Inventory skew q", `${(metrics.ethSkewBps / 100).toFixed(2)}%`],
                    ["Risk aversion γ", (pool.tier.curveParams.gammaBps / 10_000).toFixed(2)],
                    ["Volatility σ", `${pool.tier.sigmaBps} bps`],
                    ["Half spread", `${metrics.halfSpreadBps} bps`],
                    ...(chainQuote.status === "verified"
                      ? [["Quoter gas estimate", chainQuote.gas.toLocaleString("en-US")] as [string, string]]
                      : []),
                  ]}
                />
              </div>
            ) : (
              <p className="pt-3 text-sm text-muted-foreground">
                Enter a valid amount to see the details.
              </p>
            )}
          </CollapsibleContent>
        </Collapsible>
      </CardContent>

      <CardFooter>{action}</CardFooter>
    </Card>
  )
}
