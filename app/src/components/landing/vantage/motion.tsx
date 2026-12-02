"use client"

import * as React from "react"

import { formatUsd } from "@/lib/product-view"

/** The one easing curve the page moves on, as a function of 0..1 (matches --vl-ease). */
export function easeOut(t: number): number {
  return 1 - (1 - t) ** 4
}

const REDUCED_QUERY = "(prefers-reduced-motion: reduce)"

function subscribeReduced(onChange: () => void) {
  const query = window.matchMedia(REDUCED_QUERY)
  query.addEventListener("change", onChange)
  return () => query.removeEventListener("change", onChange)
}

/** True when the visitor asked for reduced motion. The server and first paint assume yes, so nothing starts hidden. */
export function useReducedMotion(): boolean {
  return React.useSyncExternalStore(
    subscribeReduced,
    () => window.matchMedia(REDUCED_QUERY).matches,
    () => true
  )
}

/** Becomes true the first time the element is at least `threshold` in view, then stays true. */
export function useSeenOnce<T extends Element>(
  ref: React.RefObject<T | null>,
  threshold = 0.35
): boolean {
  const [seen, setSeen] = React.useState(false)
  React.useEffect(() => {
    const node = ref.current
    if (!node || seen) return
    const observer = new IntersectionObserver(
      ([entry]) => {
        if (entry.isIntersecting) {
          setSeen(true)
          observer.disconnect()
        }
      },
      { threshold }
    )
    observer.observe(node)
    return () => observer.disconnect()
  }, [ref, seen, threshold])
  return seen
}

/** True when the element sits below the current viewport, so it can be armed before anyone sees it. */
export function isBelowFold(node: Element): boolean {
  return node.getBoundingClientRect().top > window.innerHeight
}

/**
 * A figure that eases to its new value whenever `value` changes, writing text straight into
 * the span so React does not re-render per frame. The server renders the final value.
 * With `from`, it counts up once from that value the first time it scrolls into view.
 */
export function Tween({
  value,
  format,
  from,
  durationMs = 700,
  className,
}: {
  value: number
  format: (n: number) => string
  from?: number
  durationMs?: number
  className?: string
}) {
  const ref = React.useRef<HTMLSpanElement>(null)
  const shown = React.useRef(value)
  const formatRef = React.useRef(format)
  const reduced = useReducedMotion()
  const [armed, setArmed] = React.useState(false)
  const seen = useSeenOnce(ref, 0.6)

  React.useLayoutEffect(() => {
    formatRef.current = format
  })

  // Arm the count-up only when the figure starts out of sight.
  React.useLayoutEffect(() => {
    const node = ref.current
    if (from === undefined || reduced || !node || !isBelowFold(node)) return
    shown.current = from
    node.textContent = format(from)
    setArmed(true)
    // Runs once per mount; later value changes are handled by the tween below.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [reduced])

  React.useEffect(() => {
    const node = ref.current
    if (!node) return
    if (armed && !seen) return
    const start = shown.current
    if (reduced || start === value) {
      shown.current = value
      node.textContent = formatRef.current(value)
      return
    }
    let frame = 0
    const began = performance.now()
    const step = (now: number) => {
      const t = Math.min(1, (now - began) / durationMs)
      const current = start + (value - start) * easeOut(t)
      shown.current = current
      node.textContent = formatRef.current(t === 1 ? value : current)
      if (t < 1) frame = requestAnimationFrame(step)
    }
    frame = requestAnimationFrame(step)
    return () => cancelAnimationFrame(frame)
  }, [value, reduced, armed, seen, durationMs])

  return (
    <span ref={ref} className={className}>
      {format(value)}
    </span>
  )
}

const usd = (n: number) => formatUsd(n)

/** A dollar figure that counts up once from zero when it first scrolls into view. */
export function UsdCount({ value, durationMs = 1100 }: { value: number; durationMs?: number }) {
  return <Tween value={value} from={0} durationMs={durationMs} format={usd} />
}

/**
 * Fades each `[data-rise]` block up once as it enters the viewport. Blocks already on screen
 * at load, and every block under reduced motion or without scripts, are never hidden: the
 * hidden state only applies under the `js` class this adds to <html>.
 */
export function RiseOnView() {
  React.useEffect(() => {
    if (window.matchMedia(REDUCED_QUERY).matches) return
    const blocks = Array.from(document.querySelectorAll<HTMLElement>("[data-rise]")).filter(
      isBelowFold
    )
    if (blocks.length === 0) return
    const root = document.documentElement
    const addedJs = !root.classList.contains("js")
    if (addedJs) root.classList.add("js")
    for (const block of blocks) block.dataset.rise = "wait"
    const observer = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (!entry.isIntersecting) continue
          ;(entry.target as HTMLElement).dataset.rise = "in"
          observer.unobserve(entry.target)
        }
      },
      { rootMargin: "0px 0px -12% 0px" }
    )
    for (const block of blocks) observer.observe(block)
    return () => {
      observer.disconnect()
      for (const block of blocks) block.dataset.rise = "in"
      if (addedJs) root.classList.remove("js")
    }
  }, [])
  return null
}
