"use client"

import * as React from "react"
import { Compass, X } from "lucide-react"

const STORAGE_KEY = "skewbook.onboarding.dismissed"
const DISMISS_EVENT = "skewbook-onboarding-dismiss"

function subscribe(callback: () => void) {
  window.addEventListener("storage", callback)
  window.addEventListener(DISMISS_EVENT, callback)
  return () => {
    window.removeEventListener("storage", callback)
    window.removeEventListener(DISMISS_EVENT, callback)
  }
}

function getSnapshot(): boolean {
  try {
    return window.localStorage.getItem(STORAGE_KEY) === "1"
  } catch {
    return false
  }
}

function getServerSnapshot(): boolean {
  return false
}

export function OnboardingPill() {
  const dismissed = React.useSyncExternalStore(
    subscribe,
    getSnapshot,
    getServerSnapshot
  )

  if (dismissed) return null

  const handleDismiss = () => {
    try {
      window.localStorage.setItem(STORAGE_KEY, "1")
      window.dispatchEvent(new Event(DISMISS_EVENT))
    } catch {
      // ignore storage quota errors
    }
  }

  return (
    <div className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-primary/30 bg-primary/5 px-3.5 py-2 text-xs">
      <div className="flex flex-wrap items-center gap-x-4 gap-y-1.5">
        <span className="inline-flex items-center gap-1.5 font-semibold text-primary">
          <Compass className="size-3.5" />
          3-Step Desk Walkthrough:
        </span>
        <span className="text-muted-foreground">
          <strong className="font-mono text-foreground">1.</strong> Trigger{" "}
          <span className="font-medium text-foreground">Toxic Sell Wave</span> (or drag{" "}
          <span className="font-mono text-foreground">q</span>) to watch reservation{" "}
          <span className="font-mono text-foreground">r</span> pull away from{" "}
          <span className="font-mono text-foreground">s</span>.
        </span>
        <span className="text-muted-foreground">
          <strong className="font-mono text-foreground">2.</strong> Buy undervalued ETH on{" "}
          <span className="font-medium text-foreground">Swap</span> to earn negative-spread rebates.
        </span>
        <span className="text-muted-foreground">
          <strong className="font-mono text-foreground">3.</strong> Open{" "}
          <span className="font-medium text-foreground">Curator → Guardrail Proof Lab</span> or switch
          top-right to <span className="font-medium text-emerald-400">Live Sepolia</span>.
        </span>
      </div>

      <button
        type="button"
        onClick={handleDismiss}
        aria-label="Dismiss walkthrough banner"
        className="rounded p-1 text-muted-foreground hover:bg-muted hover:text-foreground"
      >
        <X className="size-3.5" />
      </button>
    </div>
  )
}
