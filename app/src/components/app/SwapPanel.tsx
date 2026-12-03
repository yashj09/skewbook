"use client"

import * as React from "react"
import { maxUint256 } from "viem"
import { ArrowDownIcon, ChevronDownIcon, InfoIcon } from "lucide-react"
import { toast } from "sonner"

import { AmountField, FaucetButton, VaultStrip, WalletGate, parseAmount } from "@/components/app/parts"
import { Advanced, DetailRow } from "@/components/product/Advanced"
import { Button } from "@/components/ui/button"
import { Collapsible, CollapsibleContent, CollapsibleTrigger } from "@/components/ui/collapsible"
import { Spinner } from "@/components/ui/spinner"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"
import { demoTokenAbi, pythAbi, skewBookRouterAbi } from "@/generated/abis"
import { unichainSepoliaDeployment, type TierKey } from "@/generated/deployments"
import { ACTION_TOAST_ID, useDesk, type PoolView } from "@/lib/desk-state"
import {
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
  sellEth: { pay: "ETH", receive: "USDC", start: "1", receiveDigits: 2, balanceDigits: 4 },
  buyEth: { pay: "USDC", receive: "ETH", start: "1000", receiveDigits: 4, balanceDigits: 2 },
} as const satisfies Record<SwapSide, unknown>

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

/** Pay, receive, how that compares with a normal pool, and one button. Demo or Testnet. */
export function SwapPanel({ pool }: { pool: PoolView }) {
  const { mode, tierKey, walletEth, walletUsdc, demo, live, wallet } = useDesk()
  const tx = useTestnetTx()
  const [side, setSide] = React.useState<SwapSide>("sellEth")
  const [amountInput, setAmountInput] = React.useState<string>(SIDE.sellEth.start)
  const [detailsOpen, setDetailsOpen] = React.useState(false)
  const payId = React.useId()
  const receiveId = React.useId()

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
    ? quote.vsNormalPoolUsd + (receive - quote.receiveAmount) * (side === "sellEth" ? 1 : metrics.midUsd)
    : 0

  const walletBalance = side === "sellEth" ? walletEth : walletUsdc
  const showBalance = !testnet || wallet.connected
  const short = showBalance && amount > walletBalance
  const error =
    amountInput.trim() === ""
      ? null
      : !quote.ok
        ? quote.message
        : short
          ? `Not enough ${copy.pay} in ${testnet ? "this wallet" : "the demo wallet"}.`
          : null

  const balances = live.balances
  const step = swapStep(wallet, {
    amountIn: plan.amountIn,
    balance: (side === "sellEth" ? balances?.weth : balances?.usdc) ?? 0n,
    allowance: (side === "sellEth" ? balances?.wethAllowanceRouter : balances?.usdcAllowanceRouter) ?? 0n,
  })

  const receiveText = quote.ok
    ? receive.toLocaleString("en-US", {
        minimumFractionDigits: copy.receiveDigits,
        maximumFractionDigits: copy.receiveDigits,
      })
    : ""

  const flip = () => {
    const next: SwapSide = side === "sellEth" ? "buyEth" : "sellEth"
    setSide(next)
    setAmountInput(SIDE[next].start)
  }

  const swapDemo = () => {
    if (!quote.ok) return
    const outcome = demo.swap(side, amount)
    if (!outcome.ok) {
      toast.error(outcome.message, { id: ACTION_TOAST_ID })
      return
    }
    toast.success(`Paid ${amountInput} ${copy.pay}, received ${receiveText} ${copy.receive}.`, {
      id: ACTION_TOAST_ID,
    })
  }

  const approve = () =>
    tx.send({ pending: `Approve ${copy.pay} in your wallet`, done: `${copy.pay} approved for swaps` }, () =>
      tx.writeContract({
        address: plan.inToken,
        abi: demoTokenAbi,
        functionName: "approve",
        args: [unichainSepoliaDeployment.router, maxUint256],
      })
    )

  // Bundle a fresh Pyth price when Hermes answers, otherwise swap on the pool's own price
  // record. Either way, accept at most 1% less than quoted.
  const swapOnChain = () => {
    const localOut = previewSimSwap(pool.tier, side, amount)
    const quotedOut =
      chainQuote.status === "verified" ? chainQuote.amountOut : localOut.ok ? localOut.quote.amountOut : 0n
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

  const blocked = Boolean(error) || !quote.ok
  const busyIcon = tx.busy ? <Spinner data-icon="inline-start" /> : null
  let action: React.ReactNode
  if (!testnet) {
    action = (
      <Button size="xl" className="w-full" disabled={blocked} onClick={swapDemo}>
        Swap
      </Button>
    )
  } else if (step === "connect" || step === "switch-network") {
    action = <WalletGate connected={step === "switch-network"} onSwitch={() => void tx.ensureChain()} />
  } else if (step === "no-funds") {
    action = <FaucetButton size="xl" className="w-full" label={`Get test ${copy.pay} first`} />
  } else if (step === "approve") {
    action = (
      <Button size="xl" className="w-full" disabled={tx.busy || blocked} onClick={() => void approve()}>
        {busyIcon}
        Approve {copy.pay} (1 of 2)
      </Button>
    )
  } else {
    action = (
      <Button size="xl" className="w-full" disabled={tx.busy || blocked} onClick={() => void swapOnChain()}>
        {busyIcon}
        Swap
      </Button>
    )
  }

  const payHint = showBalance ? (
    <>
      <span className="tabular-nums">
        Balance{" "}
        {walletBalance.toLocaleString("en-US", {
          minimumFractionDigits: copy.balanceDigits,
          maximumFractionDigits: copy.balanceDigits,
        })}{" "}
        {copy.pay}
      </span>
      <Button
        type="button"
        variant="ghost"
        size="xs"
        onClick={() => setAmountInput(String(Math.floor(walletBalance * 10_000) / 10_000))}
      >
        Max
      </Button>
    </>
  ) : null

  const receiveHint = quote.ok ? (
    <>
      <span className="tabular-nums">1 ETH = {formatUsd(quote.pricePerEthUsd)}</span>
      {testnet && (
        <span className="flex items-center gap-1.5">
          {chainQuote.status === "verified" ? (
            <>
              <span aria-hidden className="size-1.5 rounded-full bg-positive" />
              Checked on chain
            </>
          ) : chainQuote.status === "failed" ? (
            "Local quote"
          ) : (
            <>
              <Spinner aria-hidden className="size-3" />
              Checking
            </>
          )}
        </span>
      )}
    </>
  ) : null

  return (
    <div className="flex flex-col gap-4">
      <div className="relative flex flex-col gap-1.5">
        <AmountField
          id={payId}
          label="You pay"
          token={copy.pay}
          value={amountInput}
          onChange={setAmountInput}
          hint={payHint}
          error={error}
        />
        <div className="relative z-10 -my-4 flex justify-center">
          <Button
            type="button"
            variant="outline"
            size="icon"
            className="rounded-lg bg-card"
            aria-label={`Switch to ${side === "sellEth" ? "buying" : "selling"} ETH`}
            onClick={flip}
          >
            <ArrowDownIcon />
          </Button>
        </div>
        <AmountField
          id={receiveId}
          label="You receive"
          token={copy.receive}
          value={receiveText}
          readOnly
          hint={receiveHint}
        />
      </div>

      {quote.ok && (
        <div className="flex items-center justify-between gap-3 px-1 text-sm" aria-live="polite">
          <span className="flex items-center gap-1.5 text-muted-foreground">
            vs a normal pool
            <Tooltip>
              <TooltipTrigger asChild>
                <Button variant="ghost" size="icon-xs" aria-label="What a normal pool means">
                  <InfoIcon />
                </Button>
              </TooltipTrigger>
              <TooltipContent className="max-w-64 text-pretty">
                A Uniswap pool with a 0.05% fee, trading at the oracle price. Trades that bring the
                vault back to balance beat it.
              </TooltipContent>
            </Tooltip>
          </span>
          <span className={cn("font-medium tabular-nums", vsNormalUsd >= 0 ? "text-positive" : "text-caution")}>
            {formatSignedUsd(vsNormalUsd)} {vsNormalUsd >= 0 ? "better" : "worse"}
          </span>
        </div>
      )}

      <VaultStrip lean={pool.lean} demoActions={!testnet} />

      {action}

      <Collapsible open={detailsOpen} onOpenChange={setDetailsOpen}>
        <CollapsibleTrigger asChild>
          <Button variant="ghost" size="sm" className="w-full text-muted-foreground">
            How this price is made
            <ChevronDownIcon
              data-icon="inline-end"
              className={cn("transition-transform", detailsOpen && "rotate-180")}
            />
          </Button>
        </CollapsibleTrigger>
        <CollapsibleContent>
          {quote.ok ? (
            <div className="flex flex-col gap-3 px-1 pt-3 text-sm">
              <p className="text-pretty text-muted-foreground">{explainSwapPrice(quote)}</p>
              <dl className="flex flex-col gap-2">
                <DetailRow label="Fair price">{formatUsd(metrics.midUsd)}</DetailRow>
                <DetailRow label="Your price vs fair">
                  {formatPct(quote.vsFairPct)} {quote.vsFairPct >= 0 ? "better" : "worse"}
                </DetailRow>
                <DetailRow label="Vault ETH share">
                  {quote.ethShareBeforePct.toFixed(1)}% → {quote.ethShareAfterPct.toFixed(1)}%
                </DetailRow>
                <DetailRow label="Spread when balanced">
                  {formatPct(pool.lean.restingSpreadBps / 100)} each side
                </DetailRow>
                <DetailRow label="Price source">{testnet ? "Pyth, or the hook\u2019s fallback when stale" : "Pyth (fixed in Demo)"}</DetailRow>
              </dl>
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
            <p className="px-1 pt-3 text-sm text-muted-foreground">Enter an amount to see how it is priced.</p>
          )}
        </CollapsibleContent>
      </Collapsible>
    </div>
  )
}
