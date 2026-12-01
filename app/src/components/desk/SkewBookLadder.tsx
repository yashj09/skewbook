"use client"

import * as React from "react"
import { ArrowRightIcon } from "lucide-react"

import type { LadderLevel } from "@/lib/as-math"
import { cn } from "@/lib/utils"

export interface LadderDraftOverlay {
  side: "sellEth" | "buyEth"
  execPriceUsd: number
  effectiveSpreadBps: number
  postReservationUsd: number
  ethSkewAfter: number
}

interface SkewBookLadderProps {
  midUsd: number
  reservationUsd: number
  reservationShiftBps: number
  halfSpreadBps: number
  ethSkewBps: number
  wethReserveEth: number
  usdcReserveUsd: number
  levels: LadderLevel[]
  oracleLive: boolean
  draftOverlay?: LadderDraftOverlay | null
}

const SIZES = [0.5, 1, 2, 5, 10] as const

export function SkewBookLadder({
  midUsd,
  reservationUsd,
  reservationShiftBps,
  halfSpreadBps,
  ethSkewBps,
  wethReserveEth,
  usdcReserveUsd,
  levels,
  oracleLive,
  draftOverlay,
}: SkewBookLadderProps) {
  const [hoveredKey, setHoveredKey] = React.useState<string | null>(null)

  const width = 760
  const height = 296
  const padL = 74
  const padR = 24
  const padT = 40
  const padB = 34
  const plotW = width - padL - padR
  const rowH = (height - padT - padB) / SIZES.length

  const maxDispBps = Math.max(
    45,
    halfSpreadBps + Math.abs(reservationShiftBps) + 35,
    draftOverlay ? Math.abs(draftOverlay.effectiveSpreadBps) + 25 : 0
  )
  const minUsd = midUsd * (1 - maxDispBps / 10_000)
  const maxUsd = midUsd * (1 + maxDispBps / 10_000)
  const span = Math.max(0.01, maxUsd - minUsd)

  const xOf = (usd: number) => {
    const pct = Math.max(0, Math.min(1, (usd - minUsd) / span))
    return padL + pct * plotW
  }

  const xMid = xOf(midUsd)
  const xRes = xOf(reservationUsd)
  const xPassiveBid = xOf(midUsd * (1 - 5 / 10_000))
  const xPassiveAsk = xOf(midUsd * (1 + 5 / 10_000))

  const bid0 = levels.find((l) => l.side === "bid" && l.sizeEth === 0.5)
  const ask0 = levels.find((l) => l.side === "ask" && l.sizeEth === 0.5)
  const hovered = hoveredKey
    ? levels.find((l) => `${l.side}-${l.sizeEth}` === hoveredKey)
    : undefined

  return (
    <section className="rounded-xl border border-border bg-card p-4 shadow-xs">
      {/* Header & Legend */}
      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <div>
          <div className="flex items-center gap-2">
            <h2 className="text-sm font-semibold tracking-tight">
              Asymmetric Bid/Ask Liquidity Ladder
            </h2>
            <span
              className={cn(
                "rounded px-1.5 py-0.5 font-mono text-[10px] font-medium",
                oracleLive
                  ? "bg-emerald-500/10 text-emerald-500"
                  : "bg-amber-500/15 text-amber-400"
              )}
            >
              {oracleLive ? "Pyth Oracle Live" : "SkewOracle TWAP Fallback"}
            </span>
          </div>
          <p className="text-xs text-muted-foreground">
            Quotes shift from Pyth Mid <span className="font-mono">s</span> to reservation{" "}
            <span className="font-mono">r</span>, charging toxic direction and discounting rebalancing fills.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-3 font-mono text-[11px] text-muted-foreground">
          <span className="inline-flex items-center gap-1.5">
            <span className="h-2.5 w-0.5 border-l border-dashed border-foreground/70" />
            Mid s
          </span>
          <span className="inline-flex items-center gap-1.5">
            <span className="h-2.5 w-0.5 bg-primary" />
            Reservation r
          </span>
          <span className="inline-flex items-center gap-1.5">
            <span className="h-2.5 w-3 rounded-xs bg-muted-foreground/20" />
            Passive v3 (±5 bps)
          </span>
          <span className="inline-flex items-center gap-1.5 text-emerald-500">
            <span className="size-2 rounded-xs bg-emerald-500" />
            Taker Discount (&lt; s)
          </span>
        </div>
      </div>

      {/* Custom Responsive SVG Quote Ladder */}
      <div className="relative overflow-hidden rounded-lg border border-border/70 bg-background/60">
        <svg
          viewBox={`0 0 ${width} ${height}`}
          className="h-auto w-full select-none"
          role="img"
          aria-label="Asymmetric Bid/Ask Liquidity Ladder comparing SkewBook against passive Uniswap v3"
        >
          {/* Passive v3 ±5 bps Ghost Band */}
          <rect
            x={xPassiveBid}
            y={padT - 8}
            width={Math.max(2, xPassiveAsk - xPassiveBid)}
            height={height - padT - padB + 8}
            fill="currentColor"
            className="text-muted-foreground/10"
          />
          <line
            x1={xPassiveBid}
            y1={padT - 8}
            x2={xPassiveBid}
            y2={height - padB}
            stroke="currentColor"
            strokeDasharray="2 3"
            className="text-muted-foreground/35"
          />
          <line
            x1={xPassiveAsk}
            y1={padT - 8}
            x2={xPassiveAsk}
            y2={height - padB}
            stroke="currentColor"
            strokeDasharray="2 3"
            className="text-muted-foreground/35"
          />

          {/* Pyth Fair Mid Vertical Baseline */}
          <line
            x1={xMid}
            y1={padT - 12}
            x2={xMid}
            y2={height - padB}
            stroke="currentColor"
            strokeWidth={1.5}
            strokeDasharray="4 4"
            className="text-foreground/75"
          />
          <text
            x={xMid}
            y={18}
            textAnchor="middle"
            className="fill-foreground font-mono text-[11px] font-semibold"
          >
            s ${midUsd.toFixed(2)}
          </text>

          {/* Reservation Price r Line & Shift Vector */}
          <line
            x1={xRes}
            y1={padT - 12}
            x2={xRes}
            y2={height - padB}
            stroke="currentColor"
            strokeWidth={2}
            className="text-primary"
          />
          {Math.abs(xRes - xMid) > 6 && (
            <line
              x1={xMid}
              y1={27}
              x2={xRes}
              y2={27}
              stroke="currentColor"
              strokeWidth={1.5}
              className="text-primary"
            />
          )}
          <text
            x={Math.abs(xRes - xMid) < 75 ? (xRes < xMid ? xRes - 8 : xRes + 8) : xRes}
            y={Math.abs(xRes - xMid) < 75 ? 18 : 18}
            textAnchor={
              Math.abs(xRes - xMid) < 75
                ? xRes < xMid
                  ? "end"
                  : "start"
                : "middle"
            }
            className="fill-primary font-mono text-[11px] font-semibold"
          >
            r ${reservationUsd.toFixed(2)} (
            {reservationShiftBps >= 0
              ? `-${reservationShiftBps}`
              : `+${-reservationShiftBps}`}{" "}
            bps)
          </text>

          {/* Draft Post-Trade Reservation Preview Marker */}
          {draftOverlay && (
            <line
              x1={xOf(draftOverlay.postReservationUsd)}
              y1={padT}
              x2={xOf(draftOverlay.postReservationUsd)}
              y2={height - padB}
              stroke="#a855f7"
              strokeWidth={1.5}
              strokeDasharray="3 3"
            />
          )}

          {/* Horizontal Liquidity & Quote Rows by Trade Size */}
          {SIZES.map((sz, idx) => {
            const bid = levels.find((l) => l.side === "bid" && l.sizeEth === sz)
            const ask = levels.find((l) => l.side === "ask" && l.sizeEth === sz)
            const yTop = padT + idx * rowH
            const yBar = yTop + rowH * 0.24
            const barH = rowH * 0.52
            const yCenter = yTop + rowH * 0.56

            const bidX = bid ? xOf(bid.priceUsd) : xRes
            const askX = ask ? xOf(ask.priceUsd) : xRes

            const bidStart = Math.min(bidX, xMid)
            const bidW = Math.max(4, Math.abs(xMid - bidX))
            const askStart = Math.min(askX, xMid)
            const askW = Math.max(4, Math.abs(askX - xMid))

            return (
              <g key={sz}>
                <line
                  x1={padL}
                  y1={yTop}
                  x2={width - padR}
                  y2={yTop}
                  stroke="currentColor"
                  className="text-border/45"
                />
                <text
                  x={10}
                  y={yCenter}
                  className="fill-muted-foreground font-mono text-[11px] font-medium"
                >
                  {sz.toFixed(1)} ETH
                </text>

                {bid && (
                  <g
                    className="cursor-pointer"
                    onMouseEnter={() => setHoveredKey(`bid-${sz}`)}
                    onMouseLeave={() => setHoveredKey(null)}
                  >
                    <rect
                      x={bidStart}
                      y={yBar}
                      width={bidW}
                      height={barH}
                      rx={4}
                      className={cn(
                        "transition-all",
                        !bid.available
                          ? "fill-muted-foreground/20"
                          : bid.isDiscount
                            ? "fill-emerald-500/75 hover:fill-emerald-400"
                            : "fill-rose-500/70 hover:fill-rose-400"
                      )}
                    />
                    <text
                      x={Math.max(padL + 4, bidStart - 6)}
                      y={yCenter}
                      textAnchor="end"
                      className={cn(
                        "font-mono text-[10px] font-medium",
                        bid.isDiscount ? "fill-emerald-400" : "fill-rose-400"
                      )}
                    >
                      ${bid.priceUsd.toFixed(1)} ({bid.effectiveSpreadBps >= 0 ? "+" : ""}
                      {bid.effectiveSpreadBps}b)
                    </text>
                  </g>
                )}

                {ask && (
                  <g
                    className="cursor-pointer"
                    onMouseEnter={() => setHoveredKey(`ask-${sz}`)}
                    onMouseLeave={() => setHoveredKey(null)}
                  >
                    <rect
                      x={askStart}
                      y={yBar}
                      width={askW}
                      height={barH}
                      rx={4}
                      className={cn(
                        "transition-all",
                        !ask.available
                          ? "fill-muted-foreground/20"
                          : ask.isDiscount
                            ? "fill-emerald-500/80 hover:fill-emerald-400"
                            : "fill-sky-500/70 hover:fill-sky-400"
                      )}
                    />
                    <text
                      x={Math.min(width - padR - 4, Math.max(askX, xMid) + 6)}
                      y={yCenter}
                      textAnchor="start"
                      className={cn(
                        "font-mono text-[10px] font-medium",
                        ask.isDiscount ? "fill-emerald-400" : "fill-sky-400"
                      )}
                    >
                      ${ask.priceUsd.toFixed(1)} ({ask.effectiveSpreadBps >= 0 ? "+" : ""}
                      {ask.effectiveSpreadBps}b)
                    </text>
                  </g>
                )}
              </g>
            )
          })}

          {/* Bottom Axis Scale */}
          {[0, 0.25, 0.5, 0.75, 1].map((t) => {
            const p = minUsd + t * span
            const xp = xOf(p)
            return (
              <text
                key={t}
                x={xp}
                y={height - 10}
                textAnchor={t === 0 ? "start" : t === 1 ? "end" : "middle"}
                className="fill-muted-foreground font-mono text-[10px]"
              >
                ${p.toFixed(0)}
              </text>
            )
          })}
        </svg>

        {/* Hover or Draft Quote Callout */}
        {(hovered || draftOverlay) && (
          <div className="flex flex-wrap items-center justify-between gap-2 border-t border-border/70 bg-muted/40 px-3 py-1.5 font-mono text-[11px]">
            {hovered ? (
              <>
                <span>
                  {hovered.side === "bid" ? "Pool Bid (You Sell ETH)" : "Pool Ask (You Buy ETH)"} ·{" "}
                  <strong>{hovered.sizeEth} ETH</strong> @ ${hovered.priceUsd.toFixed(2)}
                </span>
                <span className={hovered.isDiscount ? "font-semibold text-emerald-400" : ""}>
                  Effective spread: {hovered.effectiveSpreadBps >= 0 ? "+" : ""}
                  {hovered.effectiveSpreadBps} bps{" "}
                  {hovered.isDiscount ? "(Rebalance Taker Discount)" : "(Defense vs Toxic Flow)"}
                </span>
              </>
            ) : (
              draftOverlay && (
                <>
                  <span className="inline-flex items-center gap-1.5">
                    Draft Fill ({draftOverlay.side === "sellEth" ? "Sell ETH" : "Buy ETH"}) @ $
                    {draftOverlay.execPriceUsd.toFixed(2)}
                    <ArrowRightIcon className="size-3 text-primary" />
                    Post-trade r&apos; ${draftOverlay.postReservationUsd.toFixed(2)}
                  </span>
                  <span
                    className={
                      draftOverlay.effectiveSpreadBps < 0
                        ? "font-semibold text-emerald-400"
                        : "text-amber-400"
                    }
                  >
                    {draftOverlay.effectiveSpreadBps >= 0 ? "+" : ""}
                    {draftOverlay.effectiveSpreadBps} bps spread (
                    {draftOverlay.effectiveSpreadBps < 5
                      ? `${5 - draftOverlay.effectiveSpreadBps} bps better than 5 bps v3`
                      : `${draftOverlay.effectiveSpreadBps - 5} bps surcharge vs 5 bps v3`}
                    )
                  </span>
                </>
              )
            )}
          </div>
        )}
      </div>

      {/* Bottom Tabular Microstructure Pulse Bar */}
      <div className="mt-3 grid grid-cols-2 gap-2 font-mono text-xs tabular-nums sm:grid-cols-4">
        <div className="rounded-lg border border-border/70 bg-muted/30 px-3 py-2">
          <div className="text-[10px] uppercase text-muted-foreground">0.5 ETH Bid</div>
          <div className="mt-0.5 font-semibold">
            {bid0 ? `$${bid0.priceUsd.toFixed(2)}` : "—"}
          </div>
          <div className="text-[10px] text-muted-foreground">
            {bid0 ? `${bid0.effectiveSpreadBps >= 0 ? "+" : ""}${bid0.effectiveSpreadBps} bps` : ""}
          </div>
        </div>

        <div className="rounded-lg border border-border/70 bg-muted/30 px-3 py-2">
          <div className="text-[10px] uppercase text-muted-foreground">0.5 ETH Ask</div>
          <div
            className={cn(
              "mt-0.5 font-semibold",
              ask0?.isDiscount ? "text-emerald-400" : ""
            )}
          >
            {ask0 ? `$${ask0.priceUsd.toFixed(2)}` : "—"}
          </div>
          <div className="text-[10px] text-muted-foreground">
            {ask0 ? `${ask0.effectiveSpreadBps >= 0 ? "+" : ""}${ask0.effectiveSpreadBps} bps` : ""}
          </div>
        </div>

        <div className="rounded-lg border border-border/70 bg-muted/30 px-3 py-2">
          <div className="text-[10px] uppercase text-muted-foreground">Half-Spread (σ)</div>
          <div className="mt-0.5 font-semibold">{halfSpreadBps} bps</div>
          <div className="text-[10px] text-muted-foreground">Skew q = {ethSkewBps} bps</div>
        </div>

        <div className="rounded-lg border border-border/70 bg-muted/30 px-3 py-2">
          <div className="text-[10px] uppercase text-muted-foreground">Hook Reserves</div>
          <div className="mt-0.5 font-semibold">{wethReserveEth.toFixed(2)} mWETH</div>
          <div className="text-[10px] text-muted-foreground">
            ${usdcReserveUsd.toLocaleString(undefined, { maximumFractionDigits: 0 })} mUSDC
          </div>
        </div>
      </div>
    </section>
  )
}
