import { ArrowDownIcon } from "lucide-react"
import Link from "next/link"

import { Button } from "@/components/ui/button"
import { backtest } from "@/generated/backtest"
import { liveDeployment } from "@/generated/deployments"
import { formatUsdc, headline } from "@/lib/backtest"

const example = headline("narrow")
const capital = backtest.capitalUsdc.toLocaleString("en-US")

function Hero() {
  return (
    <section
      aria-labelledby="hero-title"
      className="grid items-center gap-9 py-12 sm:py-18 lg:grid-cols-[1.1fr_0.9fr] lg:gap-16 lg:py-24"
    >
      <div className="flex flex-col items-start gap-5">
        <p className="flex items-center gap-2 text-sm font-medium text-muted-foreground">
          <span className="size-2 rounded-full bg-primary" aria-hidden="true" />
          Uniswap v4 demo on {liveDeployment.network}
        </p>
        <h1
          id="hero-title"
          className="max-w-[14ch] text-[clamp(2.45rem,5.6vw,4.75rem)] leading-[1.02] font-semibold tracking-[-0.065em]"
        >
          Your manager earns a fee for outperforming.
        </h1>
        <p className="max-w-[43ch] text-base leading-relaxed text-muted-foreground sm:text-lg">
          Charter manages two tokens for you in a Uniswap vault. The manager can
          earn a fee only when the vault sets a new high against simply holding
          those tokens.
        </p>
        <div className="flex flex-wrap items-center gap-2 pt-1">
          <Button asChild size="lg" className="rounded-full px-5">
            <a href="#evidence">
              See the results <ArrowDownIcon aria-hidden="true" />
            </a>
          </Button>
          <Button
            asChild
            size="lg"
            variant="outline"
            className="rounded-full px-5"
          >
            <Link href="/vault">View live vault</Link>
          </Button>
        </div>
      </div>

      <figure className="relative overflow-hidden rounded-[1.75rem] bg-[#dce2ff] p-5 text-[#1d2750] sm:p-8 dark:bg-[#252e52] dark:text-[#eef1ff]">
        <figcaption className="mb-5">
          <p className="text-xl font-semibold tracking-tight">
            What would the manager earn?
          </p>
          <p className="mt-1 text-sm opacity-85">
            One strategy from a 7-day replay, per {capital} USDC deposited
          </p>
        </figcaption>
        <dl className="overflow-hidden rounded-2xl bg-[#f8f9ff] px-4 sm:px-5 dark:bg-[#161e39]">
          <div className="flex items-center justify-between gap-3 border-b border-current/15 py-4">
            <dt className="text-sm">Vault vs. holding</dt>
            <dd className="shrink-0 text-right font-semibold tabular-nums">
              {formatUsdc(Math.abs(example.lpMinusHodl))} USDC behind
            </dd>
          </div>
          <div className="flex items-center justify-between gap-3 border-b border-current/15 py-4">
            <dt className="text-sm">Fee at 5% of trading fees</dt>
            <dd className="shrink-0 text-right font-semibold tabular-nums">
              {formatUsdc(example.gross5pct)} USDC
            </dd>
          </div>
          <div className="flex items-center justify-between gap-3 py-4">
            <dt className="text-sm font-semibold">Charter fee kept</dt>
            <dd className="shrink-0 text-right text-xl font-semibold tracking-tight tabular-nums sm:text-2xl">
              {formatUsdc(example.charterNet)} USDC
            </dd>
          </div>
        </dl>
        <p className="mt-4 text-sm leading-relaxed">
          The vault still lost value relative to holding. Charter took back the
          manager&apos;s pending fee when the early gains faded.
        </p>
      </figure>
    </section>
  )
}

export { Hero }
