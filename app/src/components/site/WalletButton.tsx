"use client"

import { CopyIcon, ExternalLinkIcon, LogOutIcon, WalletIcon } from "lucide-react"
import { toast } from "sonner"
import { useDisconnect, useSwitchChain } from "wagmi"

import { ConnectMenu } from "@/components/site/ConnectMenu"
import { Button } from "@/components/ui/button"
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuGroup,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu"
import { addressUrl, chain } from "@/lib/chain"
import { ACTION_TOAST_ID, useDesk } from "@/lib/desk-state"
import { plainChainError } from "@/lib/testnet"

export function shortAccount(address: string): string {
  return `${address.slice(0, 6)}…${address.slice(-4)}`
}

/** Connect, switch to Unichain Sepolia, or the connected account with its menu. */
export function WalletButton() {
  const { wallet, live } = useDesk()
  const { mutate: disconnect } = useDisconnect()
  const { mutate: switchChain, isPending: switching } = useSwitchChain()

  if (!wallet.connected || !wallet.address) {
    return (
      <ConnectMenu>
        <Button variant="outline" size="sm" aria-label="Connect a wallet">
          <WalletIcon data-icon="inline-start" />
          <span className="max-sm:sr-only">Connect</span>
        </Button>
      </ConnectMenu>
    )
  }

  if (!wallet.rightChain) {
    return (
      <Button
        variant="destructive"
        size="sm"
        disabled={switching}
        onClick={() =>
          switchChain(
            { chainId: chain.id },
            {
              onError: (err) => {
                const { message, detail } = plainChainError(err)
                toast.error(message, { id: ACTION_TOAST_ID, description: detail })
              },
            }
          )
        }
      >
        <span className="max-sm:hidden">Switch to Unichain Sepolia</span>
        <span className="sm:hidden">Switch network</span>
      </Button>
    )
  }

  const address = wallet.address
  const gasEth = live.balances ? Number(live.balances.nativeEth) / 1e18 : null

  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button variant="outline" size="sm" className="tabular-nums">
          <span aria-hidden className="size-1.5 rounded-full bg-primary" />
          <span className="max-sm:sr-only">{shortAccount(address)}</span>
          <span className="sr-only sm:hidden">Wallet menu</span>
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end" className="w-64">
        <DropdownMenuLabel className="flex flex-col gap-0.5">
          <span className="text-foreground tabular-nums">{shortAccount(address)}</span>
          <span className="font-normal text-muted-foreground">
            Unichain Sepolia
            {gasEth !== null && <span className="tabular-nums">, {gasEth.toFixed(4)} ETH for gas</span>}
          </span>
        </DropdownMenuLabel>
        <DropdownMenuSeparator />
        <DropdownMenuGroup>
          <DropdownMenuItem
            onSelect={() => {
              void navigator.clipboard.writeText(address)
              toast.success("Address copied", { id: ACTION_TOAST_ID })
            }}
          >
            <CopyIcon />
            Copy address
          </DropdownMenuItem>
          <DropdownMenuItem asChild>
            <a href={addressUrl(address)} target="_blank" rel="noreferrer">
              <ExternalLinkIcon />
              View on Uniscan
            </a>
          </DropdownMenuItem>
          <DropdownMenuItem onSelect={() => disconnect()}>
            <LogOutIcon />
            Disconnect
          </DropdownMenuItem>
        </DropdownMenuGroup>
      </DropdownMenuContent>
    </DropdownMenu>
  )
}
