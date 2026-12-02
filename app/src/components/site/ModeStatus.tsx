"use client"

import { RefreshCwIcon, TriangleAlertIcon } from "lucide-react"

import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert"
import { Button } from "@/components/ui/button"
import { Spinner } from "@/components/ui/spinner"
import { useDesk } from "@/lib/desk-state"

/**
 * One quiet line under the nav saying where the numbers come from. In Testnet, a failed read
 * becomes an alert with Retry and Use Demo, ported from the old desk.
 */
export function ModeStatus() {
  const { mode, setMode, live } = useDesk()

  if (mode === "demo") {
    return (
      <p className="flex items-center gap-2 text-sm text-muted-foreground">
        <span aria-hidden className="size-1.5 rounded-full bg-muted-foreground" />
        <span>Demo: simulated funds on the real pricing code. No wallet needed.</span>
      </p>
    )
  }

  if (live.error) {
    return (
      <Alert variant="destructive" role="alert">
        <TriangleAlertIcon />
        <AlertTitle>Unichain Sepolia did not answer</AlertTitle>
        <AlertDescription className="flex flex-col gap-3">
          <span className="break-words">
            The numbers below are from the last read that worked, if any. ({live.error})
          </span>
          <span className="flex flex-wrap gap-2">
            <Button size="sm" variant="outline" onClick={() => void live.refresh()} disabled={live.loading}>
              <RefreshCwIcon data-icon="inline-start" />
              Retry
            </Button>
            <Button size="sm" variant="secondary" onClick={() => setMode("demo")}>
              Use Demo
            </Button>
          </span>
        </AlertDescription>
      </Alert>
    )
  }

  const block = live.telemetry?.blockNumber
  return (
    <p className="flex flex-wrap items-center gap-x-2 gap-y-1 text-sm text-muted-foreground" aria-live="polite">
      {block === undefined ? (
        <>
          <Spinner aria-hidden className="size-3.5" />
          <span>Reading the three pools on Unichain Sepolia</span>
        </>
      ) : (
        <>
          <span aria-hidden className="size-1.5 rounded-full bg-primary" />
          <span>
            Testnet: live on Unichain Sepolia at block{" "}
            <span className="text-foreground tabular-nums">{block.toLocaleString("en-US")}</span>,
            read every 8 seconds.
          </span>
        </>
      )}
    </p>
  )
}
