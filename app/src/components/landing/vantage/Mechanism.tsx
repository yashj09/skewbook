"use client"

import * as React from "react"

import { HOW_LINES } from "@/components/landing/facts"
import { ToggleGroup, ToggleGroupItem } from "@/components/ui/toggle-group"
import { describeVsFair, formatPct, formatUsd, type LeanView } from "@/lib/product-view"
import { cn } from "@/lib/utils"

import { Tween, isBelowFold, useReducedMotion, useSeenOnce } from "./motion"
import type { MechanismStory } from "./story"

const STEP_LABELS = ["The vault is balanced", "A sell-off tilts it", "A trade brings it back"] as const

/** Pause on each state before the next, when the diagram plays itself once. */
const AUTOPLAY_MS = [900, 2600] as const

const pct1 = (n: number) => `${n.toFixed(1)}%`
const usd = (n: number) => formatUsd(n)
const usd0 = (n: number) => formatUsd(n, 0)
const eth2 = (n: number) => `${n.toFixed(2)} ETH`

function Marker({
  at,
  className,
  children,
}: {
  /** 0..100 across the track. */
  at: number
  className?: string
  children?: React.ReactNode
}) {
  return (
    <div className={cn("vl-mk", className)} style={{ "--x": at / 100 } as React.CSSProperties}>
      {children}
    </div>
  )
}

function VaultRow({ lean, ghost }: { lean: LeanView; ghost: LeanView | null }) {
  return (
    <div className="vl-row">
      <div className="vl-row__head">
        <span className="vl-row__label">The vault</span>
        <span className="vl-row__figs num">
          <span>
            ETH <Tween value={lean.ethSharePct} format={pct1} />
          </span>
          <span>
            <Tween value={lean.usdcSharePct} format={pct1} /> USDC
          </span>
        </span>
      </div>
      <div className="vl-vault" aria-hidden>
        <div className="vl-vault__fill" style={{ "--w": lean.ethSharePct / 100 } as React.CSSProperties} />
        <Marker at={50} className="vl-mk--even">
          <span className="vl-mk__tick" />
        </Marker>
        <Marker at={ghost?.ethSharePct ?? lean.ethSharePct} className={cn("vl-mk--ghost", !ghost && "is-off")}>
          <span className="vl-mk__tick" />
        </Marker>
      </div>
      <div className="vl-row__foot num" aria-hidden>
        <Tween value={lean.ethAmount} format={eth2} />
        <span className="vl-row__even">Even</span>
        <Tween value={lean.usdcAmount} format={usd0} />
      </div>
    </div>
  )
}

function QuoteRow({
  lean,
  ghost,
  halfRangeBps,
}: {
  lean: LeanView
  ghost: LeanView | null
  halfRangeBps: number
}) {
  const at = (bps: number) => 50 + (bps / halfRangeBps) * 50
  const sell = at(lean.sellOffsetBps)
  const buy = at(lean.buyOffsetBps)
  return (
    <div className="vl-row">
      <div className="vl-row__head">
        <span className="vl-row__label">Its prices</span>
      </div>
      <div className="vl-track" aria-hidden>
        <span className="vl-track__base" />
        <div
          className="vl-track__band"
          style={{ "--x": sell / 100, "--w": (buy - sell) / 100 } as React.CSSProperties}
        />
        <Marker at={50} className="vl-mk--fair">
          <span className="vl-mk__tick" />
          <span className="vl-mk__label vl-mk__label--below">Fair</span>
        </Marker>
        {ghost && (
          <>
            <Marker at={at(ghost.sellOffsetBps)} className="vl-mk--ghost">
              <span className="vl-mk__tick" />
            </Marker>
            <Marker at={at(ghost.buyOffsetBps)} className="vl-mk--ghost">
              <span className="vl-mk__tick" />
            </Marker>
          </>
        )}
        <Marker at={sell} className="vl-mk--quote">
          <span className="vl-mk__tick" />
          <span className="vl-mk__label vl-mk__label--below">Sell</span>
        </Marker>
        <Marker at={buy} className="vl-mk--quote">
          <span className="vl-mk__tick" />
          <span className="vl-mk__label vl-mk__label--above">Buy</span>
        </Marker>
      </div>
      <dl className="vl-quotes num">
        <div>
          <dt>Sell ETH</dt>
          <dd>
            <Tween value={lean.sellUsd} format={usd} />
          </dd>
          <dd className="vl-quotes__vs">{describeVsFair(lean.sellOffsetBps)}</dd>
        </div>
        <div>
          <dt>Fair price</dt>
          <dd>{usd(lean.fairUsd)}</dd>
        </div>
        <div>
          <dt>Buy ETH</dt>
          <dd>
            <Tween value={lean.buyUsd} format={usd} />
          </dd>
          <dd className="vl-quotes__vs">{describeVsFair(lean.buyOffsetBps)}</dd>
        </div>
      </dl>
    </div>
  )
}

/**
 * One demo pool, stepped through three states the engine computed: balanced, tilted by a
 * sell-off, and after one trade at the leaning price. Plays itself once when it scrolls into
 * view; the steps stay clickable. The server, reduced motion and no-script all show the last
 * state with the tilted one ghosted behind it, so the whole story reads without motion.
 */
export function Mechanism({ story, titleId }: { story: MechanismStory; titleId: string }) {
  const rootRef = React.useRef<HTMLDivElement>(null)
  const [step, setStep] = React.useState(2)
  const [autoplay, setAutoplay] = React.useState(false)
  const reduced = useReducedMotion()
  const seen = useSeenOnce(rootRef, 0.45)

  // Rewind to the start before anyone sees it, so the visit plays the story in order.
  React.useLayoutEffect(() => {
    const node = rootRef.current
    if (reduced || !node || !isBelowFold(node)) return
    setStep(0)
    setAutoplay(true)
  }, [reduced])

  React.useEffect(() => {
    if (!autoplay || !seen) return
    const first = window.setTimeout(() => setStep(1), AUTOPLAY_MS[0])
    const second = window.setTimeout(() => {
      setStep(2)
      setAutoplay(false)
    }, AUTOPLAY_MS[0] + AUTOPLAY_MS[1])
    return () => {
      window.clearTimeout(first)
      window.clearTimeout(second)
    }
  }, [autoplay, seen])

  const [balanced, tilted, traded] = story.steps.map((s) => s.lean)
  const lean = story.steps[step].lean
  const ghost = step === 0 ? null : story.steps[step - 1].lean
  const { trade } = story

  const captions = [
    `Both sides pay the same ${formatPct(balanced.restingSpreadBps / 100)} spread, so nobody needs to trade.`,
    `${HOW_LINES.tilts} ${HOW_LINES.leans}`,
    `${usd0(trade.payUsd)} buys ${trade.receiveEth.toFixed(4)} ETH and takes the vault from ${pct1(tilted.ethSharePct)} back to ${pct1(traded.ethSharePct)} ETH.`,
  ]

  return (
    <div ref={rootRef} className="vl-mech" data-step={step} data-live={seen || !autoplay}>
      <div className="vl-mech__story">
        <h2 id={titleId}>One vault, one trade</h2>
        <ToggleGroup
          type="single"
          variant="outline"
          size="lg"
          orientation="vertical"
          spacing={0}
          value={String(step)}
          onValueChange={(next) => {
            if (!next) return
            setAutoplay(false)
            setStep(Number(next))
          }}
          aria-label="Step through the pool"
          className="w-full"
        >
          {STEP_LABELS.map((label, i) => (
            <ToggleGroupItem key={label} value={String(i)} className="justify-start gap-3">
              <span className="vl-mech__n num">{i + 1}</span>
              {label}
            </ToggleGroupItem>
          ))}
        </ToggleGroup>
        <p className="sr-only" aria-live="polite">
          {captions[step]}
        </p>
        <div className="vl-mech__captions" aria-hidden>
          {captions.map((caption, i) => (
            <div key={i} className="vl-mech__caption" data-on={i === step}>
              {i === 2 && (
                <p className="vl-mech__win num">
                  +{usd(trade.beatsNormalPoolUsd)}
                  <span className="u">more than a normal pool pays</span>
                </p>
              )}
              <p>{caption}</p>
            </div>
          ))}
        </div>
      </div>
      <div className="vl-mech__instrument vl-ticks">
        <VaultRow lean={lean} ghost={ghost} />
        <QuoteRow lean={lean} ghost={ghost} halfRangeBps={story.trackHalfRangeBps} />
      </div>
    </div>
  )
}
