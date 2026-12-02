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

const BUCKETS = 16
const SWEEP_PERIOD_MS = 7500
const SWEEP_TRAVEL_MS = 5200
const STILL_SWEEP = 0.62
/** The gap between the two replayed weeks, as a share of the field's width. */
const WEEK_GAP = 0.06

function easeInOut(t: number): number {
  return t < 0.5 ? 2 * t * t : 1 - (-2 * t + 2) ** 2 / 2
}

function place(data: RawData): { points: Placed[]; maxPrice: number; minPrice: number } {
  const all = data.weeks.flatMap((w) => w.points.map((p) => p[1] / 100))
  const minPrice = Math.min(...all)
  const maxPrice = Math.max(...all)
  const sizes = data.weeks
    .flatMap((w) => w.points.map((p) => Math.abs(p[2])))
    .sort((a, b) => a - b)
  const p95 = sizes[Math.floor(sizes.length * 0.95)] || 1
  const weekWidth = (1 - WEEK_GAP) / data.weeks.length
  const points: Placed[] = []
  data.weeks.forEach((week, index) => {
    const span = Math.max(1, week.lastTs - week.firstTs)
    const left = index * (weekWidth + WEEK_GAP)
    for (const [seconds, cents, usd] of week.points) {
      const price = cents / 100
      points.push({
        x: left + (seconds / span) * weekWidth,
        height: (price - minPrice) / (maxPrice - minPrice || 1),
        size: 1.1 + 2 * Math.min(1, Math.log10(1 + Math.abs(usd)) / Math.log10(1 + p95)),
        ts: week.firstTs + seconds,
        price,
        usd,
      })
    }
  })
  return { points, minPrice, maxPrice }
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
 * happened and the ETH price it left behind. A sweep passes through every few seconds and
 * lifts the points it touches; the swap nearest the sweep is read out in lime.
 */
export function PointField({
  labels,
  className,
}: {
  labels: readonly string[]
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

    const plotTop = () => height * 0.3
    const plotBottom = () => height - 28
    const yOf = (p: Placed) => plotBottom() - p.height * (plotBottom() - plotTop())

    const draw = (sweep: number) => {
      ctx.clearRect(0, 0, width, height)
      const sweepX = sweep * width
      const reach = width * 0.07
      let nearest = 0
      let nearestGap = Infinity
      for (let i = 0; i < placed.length; i++) {
        const p = placed[i]
        const x = p.x * width
        const gap = Math.abs(x - sweepX)
        if (gap < nearestGap) {
          nearestGap = gap
          nearest = i
        }
        const lift = Math.exp(-((gap / reach) ** 2))
        ctx.globalAlpha = 0.62 + 0.38 * p.height * 0.6 + 0.38 * lift
        ctx.fillStyle = lift > 0.35 ? hi : colors[Math.round(p.height * (BUCKETS - 1))]
        const s = p.size + lift * 0.9
        ctx.fillRect(x - s / 2, yOf(p) - s / 2, s, s)
      }
      ctx.globalAlpha = 1

      const found = placed[nearest]
      if (!found) return
      const fx = found.x * width
      const fy = yOf(found)
      const labelY = 6
      ctx.strokeStyle = rule
      ctx.lineWidth = 1
      ctx.beginPath()
      ctx.moveTo(Math.round(fx) + 0.5, labelY + 34)
      ctx.lineTo(Math.round(fx) + 0.5, fy)
      ctx.stroke()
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
      const calloutWidth = callout.offsetWidth
      const left = Math.min(Math.max(fx - 12, 0), Math.max(0, width - calloutWidth))
      callout.style.transform = `translate(${left}px, ${labelY}px)`
    }

    const resize = () => {
      const rect = wrap.getBoundingClientRect()
      width = Math.max(1, Math.round(rect.width))
      height = Math.max(1, Math.round(rect.height))
      const dpr = Math.min(window.devicePixelRatio || 1, 2)
      canvas.width = Math.round(width * dpr)
      canvas.height = Math.round(height * dpr)
      canvas.style.width = `${width}px`
      canvas.style.height = `${height}px`
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0)
      lastIndex = -1
      if (!frame) draw(reduced.matches ? STILL_SWEEP : sweepAt(performance.now()))
    }

    const sweepAt = (now: number) => {
      const phase = now % SWEEP_PERIOD_MS
      return phase < SWEEP_TRAVEL_MS ? easeInOut(phase / SWEEP_TRAVEL_MS) : 1.4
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
      const result = place(data)
      placed = result.points
      const sampled = placed.length
      const rows = data.weeks.reduce((sum, w) => sum + w.rows, 0)
      setSummary(
        `${sampled.toLocaleString("en-US")} of the ${rows.toLocaleString("en-US")} replayed swaps, every ${data.stride}th, each plotted by when it happened and the ETH price it left behind.`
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
    <div
      ref={wrapRef}
      className={className}
      role="img"
      aria-label={summary || "Replayed swaps drawn as points"}
    >
      <canvas ref={canvasRef} aria-hidden="true" />
      <div ref={calloutRef} aria-hidden="true" className="vl-callout">
        <span ref={priceRef} className="vl-callout__price" />
        <span ref={whenRef} className="vl-callout__when" />
      </div>
      <div aria-hidden="true" className="vl-axis">
        {labels.map((label) => (
          <span key={label}>{label}</span>
        ))}
      </div>
    </div>
  )
}
