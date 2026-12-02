"use client"

import * as React from "react"

type RawPoint = [seconds: number, priceCents: number, signedUsd: number]

interface RawWeek {
  key: string
  rows: number
  firstTs: number
  lastTs: number
  points: RawPoint[]
}

interface RawData {
  stride: number
  weeks: RawWeek[]
}

interface Placed {
  /** 0..1 across the field. */
  x: number
  /** 0..1 up the field, by ETH price. */
  height: number
  size: number
  ts: number
  price: number
  usd: number
}

export interface FieldWeek {
  label: string
  /** A short measured note under the label, such as how far ETH moved. */
  detail: string
}

const BUCKETS = 16
const SWEEP_PERIOD_MS = 7500
const SWEEP_TRAVEL_MS = 5600
/** Where the sweep rests when motion is reduced: inside the rally week, on a real swap. */
const STILL_SWEEP = 0.78
/** The gap between the two replayed weeks, as a share of the field's width. */
const WEEK_GAP = 0.04
/** Room above the points for the readout, and below them for the week labels. */
const READOUT_H = 52
const AXIS_H = 8

function easeInOut(t: number): number {
  return t < 0.5 ? 2 * t * t : 1 - (-2 * t + 2) ** 2 / 2
}

function weekLeft(index: number, count: number): number {
  const weekWidth = (1 - WEEK_GAP * (count - 1)) / count
  return index * (weekWidth + WEEK_GAP)
}

function place(data: RawData): Placed[] {
  const all = data.weeks.flatMap((w) => w.points.map((p) => p[1] / 100))
  const minPrice = Math.min(...all)
  const maxPrice = Math.max(...all)
  const sizes = data.weeks
    .flatMap((w) => w.points.map((p) => Math.abs(p[2])))
    .sort((a, b) => a - b)
  const p95 = sizes[Math.floor(sizes.length * 0.95)] || 1
  const count = data.weeks.length
  const weekWidth = (1 - WEEK_GAP * (count - 1)) / count
  const points: Placed[] = []
  data.weeks.forEach((week, index) => {
    const span = Math.max(1, week.lastTs - week.firstTs)
    const left = weekLeft(index, count)
    for (const [seconds, cents, usd] of week.points) {
      const price = cents / 100
      points.push({
        x: left + (seconds / span) * weekWidth,
        height: (price - minPrice) / (maxPrice - minPrice || 1),
        size: 1.2 + 2 * Math.min(1, Math.log10(1 + Math.abs(usd)) / Math.log10(1 + p95)),
        ts: week.firstTs + seconds,
        price,
        usd,
      })
    }
  })
  return points.sort((a, b) => a.x - b.x)
}

const DATE_FORMAT = new Intl.DateTimeFormat("en-US", {
  month: "short",
  day: "numeric",
  hour: "2-digit",
  minute: "2-digit",
  hourCycle: "h23",
  timeZone: "UTC",
})

/**
 * The replayed swaps as measured points: one point per sampled swap, placed by when it
 * happened and the ETH price it left behind, on one price scale for both weeks. A sweep
 * passes through every few seconds and lifts the points it touches; the swap under it is
 * read out in lime. Its first pass reveals the field. Under reduced motion it is one still
 * frame with the sweep stopped on a swap.
 */
export function PointField({
  weeks,
  total,
  className,
}: {
  weeks: readonly FieldWeek[]
  /** The caption under the field, naming how many swaps the points stand for. */
  total: string
  className?: string
}) {
  const wrapRef = React.useRef<HTMLDivElement>(null)
  const canvasRef = React.useRef<HTMLCanvasElement>(null)
  const calloutRef = React.useRef<HTMLDivElement>(null)
  const priceRef = React.useRef<HTMLSpanElement>(null)
  const whenRef = React.useRef<HTMLSpanElement>(null)
  const [summary, setSummary] = React.useState("")

  React.useEffect(() => {
    const wrap = wrapRef.current
    const canvas = canvasRef.current
    const callout = calloutRef.current
    if (!wrap || !canvas || !callout) return
    const ctx = canvas.getContext("2d")
    if (!ctx) return

    let cancelled = false
    let frame = 0
    let visible = true
    let width = 0
    let height = 0
    let placed: Placed[] = []
    let colors: string[] = []
    let hi = "white"
    let accent = "lime"
    let rule = "gray"
    let lastIndex = -1
    let flipped = false
    /** The first pass reveals the field; after it every point is lit at rest. */
    let firstPassStart = -1
    let revealed = false
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)")

    const readTokens = () => {
      const style = getComputedStyle(wrap)
      const lo = style.getPropertyValue("--point-lo").trim()
      const mid = style.getPropertyValue("--point-mid").trim()
      hi = style.getPropertyValue("--point-hi").trim() || hi
      accent = style.getPropertyValue("--vl-c-accent").trim() || accent
      rule = style.getPropertyValue("--vl-c-rule-2").trim() || rule
      colors = Array.from({ length: BUCKETS }, (_, i) => {
        const t = i / (BUCKETS - 1)
        return t < 0.5
          ? `color-mix(in oklab, ${lo} ${Math.round((1 - t * 2) * 100)}%, ${mid})`
          : `color-mix(in oklab, ${mid} ${Math.round((1 - (t - 0.5) * 2) * 100)}%, ${hi})`
      })
    }

    const plotTop = () => READOUT_H
    const plotBottom = () => height - AXIS_H
    const yOf = (p: Placed) => plotBottom() - p.height * (plotBottom() - plotTop())

    /** Index of the point nearest x (0..1), by binary search over the sorted points. */
    const nearestTo = (x: number) => {
      let lo = 0
      let hiIndex = placed.length - 1
      while (lo < hiIndex) {
        const mid = (lo + hiIndex) >> 1
        if (placed[mid].x < x) lo = mid + 1
        else hiIndex = mid
      }
      if (lo > 0 && Math.abs(placed[lo - 1].x - x) < Math.abs(placed[lo].x - x)) return lo - 1
      return lo
    }

    const draw = (sweep: number) => {
      ctx.clearRect(0, 0, width, height)
      const sweepX = sweep * width
      const reach = width * 0.05
      const onField = sweep >= 0 && sweep <= 1
      for (let i = 0; i < placed.length; i++) {
        const p = placed[i]
        const x = p.x * width
        const gap = Math.abs(x - sweepX)
        const lift = onField ? Math.exp(-((gap / reach) ** 2)) : 0
        const unseen = !revealed && x > sweepX
        ctx.globalAlpha = unseen ? 0.1 : 0.55 + 0.25 * p.height + 0.3 * lift
        ctx.fillStyle = lift > 0.4 ? hi : colors[Math.round(p.height * (BUCKETS - 1))]
        const s = p.size + lift * 0.8
        ctx.fillRect(x - s / 2, yOf(p) - s / 2, s, s)
      }
      ctx.globalAlpha = 1

      if (!onField) {
        callout.style.opacity = "0"
        return
      }

      // The sweep plane, as a hairline the height of the points.
      ctx.strokeStyle = rule
      ctx.lineWidth = 1
      ctx.beginPath()
      ctx.moveTo(Math.round(sweepX) + 0.5, plotTop() - 6)
      ctx.lineTo(Math.round(sweepX) + 0.5, plotBottom())
      ctx.stroke()

      const nearest = nearestTo(sweep)
      const found = placed[nearest]
      if (!found) return
      const fx = found.x * width
      const fy = yOf(found)
      ctx.fillStyle = accent
      ctx.beginPath()
      ctx.arc(fx, fy, 3, 0, Math.PI * 2)
      ctx.fill()

      if (nearest !== lastIndex) {
        lastIndex = nearest
        if (priceRef.current) {
          priceRef.current.textContent = found.price.toLocaleString("en-US", {
            style: "currency",
            currency: "USD",
          })
        }
        if (whenRef.current) {
          whenRef.current.textContent = `${DATE_FORMAT.format(found.ts * 1000)} UTC, a ${Math.abs(
            found.usd
          ).toLocaleString("en-US", { style: "currency", currency: "USD", maximumFractionDigits: 0 })} swap`
        }
      }
      // The readout hangs off the sweep and flips to its left side near the right edge.
      const calloutWidth = callout.offsetWidth
      const flip = fx + calloutWidth + 8 > width
      if (flip !== flipped) {
        flipped = flip
        callout.dataset.flip = String(flip)
      }
      const left = flip ? fx - calloutWidth : fx
      callout.style.opacity = "1"
      callout.style.transform = `translate(${Math.max(0, left)}px, 0)`
    }

    const sweepAt = (now: number) => {
      if (firstPassStart < 0) firstPassStart = now
      const elapsed = now - firstPassStart
      const phase = elapsed % SWEEP_PERIOD_MS
      if (!revealed && elapsed >= SWEEP_TRAVEL_MS) revealed = true
      return phase < SWEEP_TRAVEL_MS ? easeInOut(phase / SWEEP_TRAVEL_MS) : 1.5
    }

    const resize = () => {
      const rect = wrap.getBoundingClientRect()
      width = Math.max(1, Math.round(rect.width))
      height = Math.max(1, Math.round(rect.height))
      const dpr = Math.min(window.devicePixelRatio || 1, 2)
      canvas.width = Math.round(width * dpr)
      canvas.height = Math.round(height * dpr)
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0)
      lastIndex = -1
      if (!frame) draw(reduced.matches ? STILL_SWEEP : sweepAt(performance.now()))
    }

    const tick = (now: number) => {
      frame = 0
      if (cancelled) return
      draw(sweepAt(now))
      if (visible && !document.hidden && !reduced.matches) frame = requestAnimationFrame(tick)
    }

    const start = () => {
      if (frame || cancelled) return
      if (reduced.matches) {
        revealed = true
        draw(STILL_SWEEP)
        return
      }
      frame = requestAnimationFrame(tick)
    }

    const observer = new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting
      if (visible) start()
    })
    const resizer = new ResizeObserver(resize)
    const onVisibility = () => {
      if (!document.hidden) start()
    }
    const onMotion = () => {
      if (frame) cancelAnimationFrame(frame)
      frame = 0
      start()
    }

    import("./replay-points.json").then((module) => {
      if (cancelled) return
      const data = module.default as RawData
      placed = place(data)
      const rows = data.weeks.reduce((sum, w) => sum + w.rows, 0)
      setSummary(
        `${placed.length.toLocaleString("en-US")} of the ${rows.toLocaleString("en-US")} replayed swaps, every ${data.stride}th, each plotted by when it happened and the ETH price it left behind.`
      )
      readTokens()
      resize()
      resizer.observe(wrap)
      observer.observe(wrap)
      document.addEventListener("visibilitychange", onVisibility)
      reduced.addEventListener("change", onMotion)
      start()
    })

    return () => {
      cancelled = true
      if (frame) cancelAnimationFrame(frame)
      observer.disconnect()
      resizer.disconnect()
      document.removeEventListener("visibilitychange", onVisibility)
      reduced.removeEventListener("change", onMotion)
    }
  }, [])

  return (
    <figure className={className}>
      <div
        ref={wrapRef}
        className="vl-field__plot"
        role="img"
        aria-label={summary || "Replayed swaps drawn as points"}
      >
        <canvas ref={canvasRef} aria-hidden="true" />
        <div ref={calloutRef} aria-hidden="true" className="vl-callout">
          <span ref={priceRef} className="vl-callout__price num" />
          <span ref={whenRef} className="vl-callout__when num" />
        </div>
      </div>
      <div className="vl-field__axis" aria-hidden="true">
        {weeks.map((week, i) => (
          <span
            key={week.label}
            className="vl-field__week"
            style={{ "--left": weekLeft(i, weeks.length) } as React.CSSProperties}
          >
            {week.label} <span className="num">{week.detail}</span>
          </span>
        ))}
      </div>
      <figcaption className="vl-field__total">{total}</figcaption>
    </figure>
  )
}
