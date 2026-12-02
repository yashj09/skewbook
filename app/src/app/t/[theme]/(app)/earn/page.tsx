import type { Metadata } from "next"
import { FlaskConicalIcon } from "lucide-react"

import { LiquidityCard } from "@/components/product/LiquidityCard"
import { PositionCard } from "@/components/product/PositionCard"
import { TierPicker } from "@/components/product/TierPicker"
import { Alert, AlertAction, AlertDescription, AlertTitle } from "@/components/ui/alert"
import { Button } from "@/components/ui/button"
import { buildReplayNote, formatSignedUsd, formatUsd } from "@/lib/product-view"

export const metadata: Metadata = { title: "Earn" }

function Money({ value, signed = false }: { value: number; signed?: boolean }) {
  return (
    <span className="font-mono text-foreground tabular-nums">
      {signed ? formatSignedUsd(value) : formatUsd(value)}
    </span>
  )
}

/** One sentence of context for the figures above it, built from the same replay data. */
function ReplayNote() {
  const note = buildReplayNote()
  return (
    <p className="max-w-3xl text-sm text-pretty text-muted-foreground">
      Figures are dollars against simply holding both tokens, per $1,000 over one replayed week
      of real Unichain trades.{" "}
      {note.holdingBeatEveryPool
        ? note.largestShortfallUsd < 5
          ? `Holding did slightly better than every pool in both weeks, by at most `
          : `Holding did better than every pool in both weeks, by at most `
        : `Holding did not beat every pool in both weeks. The widest gap against holding was `}
      <Money value={note.largestShortfallUsd} />. For comparison, a wide passive Uniswap
      position ended <Money value={note.widePassiveSelloffVsHoldUsd} signed /> against holding
      in the sell-off week and <Money value={note.widePassiveRallyVsHoldUsd} signed /> in the
      rally week
      {note.widePassiveBeatEveryPoolInRally ? ", where it beat all three pools." : "."}
    </p>
  )
}

export default function EarnPage() {
  return (
    <div className="flex flex-col gap-8">
      <div className="flex max-w-2xl flex-col gap-2">
        <h1 className="text-3xl font-semibold tracking-tight text-balance">
          Earn on ETH and USDC without re-centring
        </h1>
        <p className="text-base text-pretty text-muted-foreground">
          Each pool leans its price away from whichever token it holds too much of, so traders
          rebalance it for you. Pick how hard it leans, then deposit.
        </p>
      </div>

      <div className="flex flex-col gap-4">
        <TierPicker
          replay
          legend="Choose a pool"
          description="The pool you pick here is the one the forms below act on."
        />
        <ReplayNote />
      </div>

      <div className="grid items-start gap-6 lg:grid-cols-[minmax(0,26rem)_minmax(0,22rem)] lg:gap-10">
        <LiquidityCard />
        <div className="flex min-w-0 flex-col gap-6">
          <PositionCard />
          <Alert role="note">
            <FlaskConicalIcon />
            <AlertTitle>Test tokens for Testnet</AlertTitle>
            <AlertDescription>
              Testnet mode comes with a faucet for test ETH and USDC. It switches on with
              Testnet. Demo already holds a funded wallet.
            </AlertDescription>
            <AlertAction>
              <Button variant="outline" size="sm" disabled>
                Claim
              </Button>
            </AlertAction>
          </Alert>
        </div>
      </div>
    </div>
  )
}
