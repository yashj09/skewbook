"use client"

import * as React from "react"
import { WalletIcon } from "lucide-react"
import { toast } from "sonner"
import { useConnect, useConnectors, type Connector } from "wagmi"

import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuGroup,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu"
import { browserWalletId } from "@/lib/browser-wallet"
import { ACTION_TOAST_ID, useDesk } from "@/lib/desk-state"
import { plainChainError } from "@/lib/testnet"

/** Injected wallets first (found through EIP-6963), the built-in browser wallet last. */
function sortConnectors(connectors: readonly Connector[]): Connector[] {
  return [...connectors].sort(
    (a, b) => Number(a.id === browserWalletId) - Number(b.id === browserWalletId)
  )
}

/** Lists every wallet the page can use. Connecting switches the app to Testnet. */
export function ConnectMenu({
  children,
  align = "end",
}: {
  children: React.ReactNode
  align?: "start" | "center" | "end"
}) {
  const connectors = useConnectors()
  const { mutate: connect } = useConnect()
  const { setMode } = useDesk()
  const sorted = sortConnectors(connectors)
  const hasInjected = sorted.some((c) => c.id !== browserWalletId)

  const choose = (connector: Connector) => {
    setMode("testnet")
    connect(
      { connector },
      {
        onError: (err) => {
          const { message, detail } = plainChainError(err)
          toast.error(message, { id: ACTION_TOAST_ID, description: detail })
        },
      }
    )
  }

  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>{children}</DropdownMenuTrigger>
      <DropdownMenuContent align={align} className="w-72">
        <DropdownMenuLabel>Connect a wallet for Testnet</DropdownMenuLabel>
        <DropdownMenuGroup>
          {sorted.map((connector) => {
            const builtIn = connector.id === browserWalletId
            return (
              <DropdownMenuItem
                key={connector.uid}
                onSelect={() => choose(connector)}
                className="items-start py-2"
              >
                {connector.icon ? (
                  // eslint-disable-next-line @next/next/no-img-element -- wallets announce their icon as a data URI
                  <img src={connector.icon} alt="" className="mt-0.5 size-4 rounded-sm" />
                ) : (
                  <WalletIcon className="mt-0.5" />
                )}
                <span className="flex flex-col">
                  <span>{connector.name}</span>
                  {builtIn && (
                    <span className="text-xs text-muted-foreground">
                      A fresh key kept in this tab. It needs Unichain Sepolia ETH for gas.
                    </span>
                  )}
                </span>
              </DropdownMenuItem>
            )
          })}
        </DropdownMenuGroup>
        {!hasInjected && (
          <>
            <DropdownMenuSeparator />
            <p className="px-2 py-1.5 text-xs text-muted-foreground">
              No browser extension wallet was found on this page.
            </p>
          </>
        )}
      </DropdownMenuContent>
    </DropdownMenu>
  )
}
