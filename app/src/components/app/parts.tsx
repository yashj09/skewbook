"use client"

import * as React from "react"
import { EllipsisIcon, InfoIcon } from "lucide-react"
import { toast } from "sonner"

import { ConnectMenu } from "@/components/site/ConnectMenu"
import { Badge } from "@/components/ui/badge"
import { Button } from "@/components/ui/button"
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuGroup,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu"
import { FieldError, FieldLabel } from "@/components/ui/field"
import { InputGroup, InputGroupAddon, InputGroupInput } from "@/components/ui/input-group"
import {
  Select,
  SelectContent,
  SelectGroup,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select"
import { Spinner } from "@/components/ui/spinner"
import { Tooltip, TooltipContent, TooltipTrigger } from "@/components/ui/tooltip"
import { skewBookFaucetAbi } from "@/generated/abis"
import { unichainSepoliaDeployment, type TierKey } from "@/generated/deployments"
import { ACTION_TOAST_ID, useDesk } from "@/lib/desk-state"
import { TIER_COPY, TIER_ORDER, type LeanView } from "@/lib/product-view"
import { useTestnetTx } from "@/lib/use-testnet-tx"
import { cn } from "@/lib/utils"

export function parseAmount(input: string): number {
  return /^\d*\.?\d+$/.test(input.trim()) ? Number(input) : 0
}

function isTierKey(value: string): value is TierKey {
  return (TIER_ORDER as readonly string[]).includes(value)
}

/** Which of the three pools the card acts on. */
export function PoolSelect() {
  const { tierKey, setTierKey } = useDesk()
  return (
    <Select value={tierKey} onValueChange={(next) => isTierKey(next) && setTierKey(next)}>
      <SelectTrigger size="sm" aria-label="Pool">
        <SelectValue />
      </SelectTrigger>
      <SelectContent align="end">
        <SelectGroup>
          {TIER_ORDER.map((key) => (
            <SelectItem key={key} value={key}>
              {TIER_COPY[key].name}
            </SelectItem>
          ))}
        </SelectGroup>
      </SelectContent>
    </Select>
  )
}

/**
 * One amount in a token, as a large field: label and token on top, the figure, then a hint.
 * Read-only for the side the pool computes.
 */
export function AmountField({
  id,
  label,
  token,
  value,
  onChange,
  hint,
  error,
  readOnly = false,
}: {
  id: string
  label: string
  token: string
  value: string
  onChange?: (next: string) => void
  hint?: React.ReactNode
  error?: string | null
  readOnly?: boolean
}) {
  return (
    <div className="flex flex-col gap-1.5">
      <InputGroup className="rounded-xl">
        <InputGroupAddon align="block-start" className="justify-between">
          <FieldLabel htmlFor={id} className="font-normal text-muted-foreground">
            {label}
          </FieldLabel>
          <Badge variant="secondary">{token}</Badge>
        </InputGroupAddon>
        <InputGroupInput
          id={id}
          inputMode="decimal"
          autoComplete="off"
          readOnly={readOnly}
          value={value}
          onChange={(e) => onChange?.(e.target.value)}
          aria-invalid={error ? true : undefined}
          className="h-11 text-3xl font-medium tracking-tight tabular-nums md:text-3xl"
        />
        {hint && (
          <InputGroupAddon align="block-end" className="justify-between font-normal">
            {hint}
          </InputGroupAddon>
        )}
      </InputGroup>
      {error && <FieldError>{error}</FieldError>}
    </div>
  )
}

/** The demo's two shortcuts: tilt the vault the way a sell-off would, or start again. */
function DemoMenu() {
  const { demo } = useDesk()
  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button variant="ghost" size="icon-sm" aria-label="Demo actions">
          <EllipsisIcon />
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end">
        <DropdownMenuGroup>
          <DropdownMenuItem
            onSelect={() => {
              if (!demo.stress("toxic-sell")) {
                toast.info("The demo wallet has no ETH left to sell. Reset to start again.", {
                  id: ACTION_TOAST_ID,
                })
                return
              }
              toast.success("Three traders sold 2 ETH each. The vault now holds too much ETH.", {
                id: ACTION_TOAST_ID,
              })
            }}
          >
            Simulate a sell-off
          </DropdownMenuItem>
          <DropdownMenuItem
            onSelect={() => {
              demo.stress("reset")
              toast.info("Demo reset to its starting balance.", { id: ACTION_TOAST_ID })
            }}
          >
            Reset the demo
          </DropdownMenuItem>
        </DropdownMenuGroup>
      </DropdownMenuContent>
    </DropdownMenu>
  )
}

/** What the vault holds, as one thin bar, with the reason prices lean in a tooltip. */
export function VaultStrip({ lean, demoActions }: { lean: LeanView; demoActions: boolean }) {
  const { easing } = useDesk()
  const ethShare = Math.round(lean.ethSharePct)
  const status =
    lean.state === "balanced"
      ? "Balanced"
      : lean.state === "tooMuchEth"
        ? "Too much ETH"
        : "Too much USDC"

  return (
    <div className="flex flex-col gap-2 px-1">
      <div className="flex items-center justify-between gap-3 text-sm">
        <span className="flex items-center gap-1.5 text-muted-foreground">
          Vault
          <Tooltip>
            <TooltipTrigger asChild>
              <Button variant="ghost" size="icon-xs" aria-label="Why the vault matters">
                <InfoIcon />
              </Button>
            </TooltipTrigger>
            <TooltipContent className="max-w-64 text-pretty">{lean.sentence}</TooltipContent>
          </Tooltip>
        </span>
        <span className="flex items-center gap-1">
          <span className={cn(lean.state !== "balanced" && "text-caution")}>{status}</span>
          {demoActions && <DemoMenu />}
        </span>
      </div>
      <div
        role="meter"
        aria-label="Share of the vault held in ETH"
        aria-valuemin={0}
        aria-valuemax={100}
        aria-valuenow={ethShare}
        aria-valuetext={`${ethShare}% ETH, ${100 - ethShare}% USDC`}
        className="relative h-1.5 overflow-hidden rounded-full bg-muted"
      >
        <div
          className={cn(
            "absolute inset-0 origin-left rounded-full bg-foreground/70",
            easing && "transition-transform duration-700 ease-out motion-reduce:transition-none"
          )}
          style={{ transform: `scaleX(${lean.ethSharePct / 100})` }}
        />
        <div aria-hidden className="absolute inset-y-0 left-1/2 w-px bg-background" />
      </div>
      <div className="flex justify-between text-xs text-muted-foreground tabular-nums">
        <span>{ethShare}% ETH</span>
        <span>{100 - ethShare}% USDC</span>
      </div>
    </div>
  )
}

/** The one button under a Testnet form while no wallet is ready. */
export function WalletGate({ connected, onSwitch }: { connected: boolean; onSwitch: () => void }) {
  return connected ? (
    <Button type="button" size="xl" className="w-full" onClick={onSwitch}>
      Switch to Unichain Sepolia
    </Button>
  ) : (
    <ConnectMenu align="center">
      <Button type="button" size="xl" className="w-full">
        Connect a wallet
      </Button>
    </ConnectMenu>
  )
}

/** Testnet only: the faucet that sends test ETH and USDC for these pools (not gas). */
export function FaucetButton({
  size = "sm",
  label = "Get test tokens",
  className,
}: {
  size?: "sm" | "xl"
  label?: string
  className?: string
}) {
  const tx = useTestnetTx()
  const claim = () =>
    tx.send({ pending: "Confirm the faucet claim in your wallet", done: "Test ETH and USDC claimed" }, () =>
      tx.writeContract({
        address: unichainSepoliaDeployment.faucet,
        abi: skewBookFaucetAbi,
        functionName: "claim",
      })
    )
  return (
    <Button
      type="button"
      variant={size === "xl" ? "default" : "ghost"}
      size={size}
      className={className}
      disabled={tx.busy}
      onClick={() => void claim()}
    >
      {tx.busy && <Spinner data-icon="inline-start" />}
      {label}
    </Button>
  )
}
