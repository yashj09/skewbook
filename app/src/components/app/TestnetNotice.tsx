"use client"

import { RefreshCwIcon, TriangleAlertIcon } from "lucide-react"

import { Alert, AlertDescription, AlertTitle } from "@/components/ui/alert"
import { Button } from "@/components/ui/button"
import { useDesk } from "@/lib/desk-state"

/** Only when a Testnet read fails: what happened, with Retry and a way back to Demo. */
export function TestnetNotice({ className }: { className?: string }) {
  const { mode, setMode, live } = useDesk()
  if (mode !== "testnet" || !live.error) return null
  return (
    <Alert variant="destructive" role="alert" className={className}>
      <TriangleAlertIcon />
      <AlertTitle>Unichain Sepolia did not answer</AlertTitle>
      <AlertDescription className="flex flex-col gap-3">
        <span className="break-words">Showing the last read that worked. ({live.error})</span>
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
