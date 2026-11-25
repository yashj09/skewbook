import Link from "next/link"
import { ArrowRightIcon } from "lucide-react"

import { TextLink } from "@/components/landing/primitives"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import { backtest } from "@/generated/backtest"
import { liveDeployment } from "@/generated/deployments"
import { galleryRows } from "@/generated/gallery"
import { formatUsdc, headlines } from "@/lib/backtest"
import { FORGE_SUITES, FORGE_TESTS, GITHUB_URL } from "@/lib/site"

const reverted = galleryRows.filter((row) => row.status === "reverted").length
const succeeded = galleryRows.length - reverted
const grossCuts = headlines.map((row) => formatUsdc(row.gross5pct))
const charterNet = formatUsdc(
  Math.max(...headlines.map((row) => row.charterNet))
)

function Stat({
  value,
  label,
  children,
}: {
  value: string
  label: string
  children: React.ReactNode
}) {
  return (
    <div className="flex flex-col gap-2 border-t pt-5">
      <dt className="text-sm font-medium">{label}</dt>
      <dd className="flex flex-col gap-2">
        <span className="text-4xl font-semibold tracking-tight tabular-nums">
          {value}
        </span>
        <span className="text-sm leading-relaxed text-pretty text-muted-foreground">
          {children}
        </span>
      </dd>
    </div>
  )
}

function Hero() {
  return (
    <section
      aria-labelledby="hero-title"
      className="flex flex-col gap-12 pt-14 pb-10 md:pt-24 md:pb-16"
    >
      <div className="flex max-w-4xl flex-col items-start gap-6">
        <Badge variant="outline">
          Uniswap v4 hook, live on {liveDeployment.network}
        </Badge>
        <h1
          id="hero-title"
          className="text-4xl leading-[1.08] font-semibold tracking-tight text-balance sm:text-5xl md:text-6xl"
        >
          Curated liquidity that pays the curator only for beating HODL.
        </h1>
        <p className="max-w-2xl text-lg leading-relaxed text-pretty text-muted-foreground">
          Charter is a Uniswap v4 hook where every move the curator makes must
          pass an on-chain mandate the LPs agreed to, the performance fee is
          earned only on new highs over holding the two tokens, and LPs can
          withdraw at any time, with no fee, and no role can stop them.
        </p>
        <div className="flex flex-wrap items-center gap-3">
          <Button asChild size="lg">
            <Link href="/vault">
              Open the live vault
              <ArrowRightIcon data-icon="inline-end" />
            </Link>
          </Button>
          <Button asChild size="lg" variant="outline">
            <Link href="/sandbox">Try your own sandbox</Link>
          </Button>
          <Button asChild size="lg" variant="ghost">
            <a href={GITHUB_URL} target="_blank" rel="noreferrer">
              View the source
            </a>
          </Button>
        </div>
      </div>

      <dl className="grid gap-8 sm:grid-cols-3">
        <Stat
          value={charterNet}
          label={`Charter fee, net of clawback, per ${backtest.capitalUsdc.toLocaleString("en-US")} USDC`}
        >
          For all three model strategies on a replayed week of real Unichain
          ETH/USDC swaps. A 5% cut of gross fees paid {grossCuts[0]},{" "}
          {grossCuts[1]} and {grossCuts[2]}. That was a falling week; see{" "}
          <TextLink href="#caveats">the caveats</TextLink>.
        </Stat>
        <Stat
          value={String(galleryRows.length)}
          label={`Real transactions on ${liveDeployment.network}`}
        >
          The attack gallery: {reverted} attacks were mined and failed with the
          expected error, and {succeeded} legitimate steps succeeded, including
          LP withdrawals while the curator was paused.
        </Stat>
        <Stat value={String(FORGE_TESTS)} label="Foundry tests, all passing">
          In {FORGE_SUITES} suites, including a 4-invariant suite that withdraws
          every holder&apos;s whole balance after every random call.
        </Stat>
      </dl>
    </section>
  )
}

export { Hero }
