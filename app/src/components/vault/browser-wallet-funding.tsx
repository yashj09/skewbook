"use client"

import { useConnection } from "wagmi"

import { browserWalletId } from "@/lib/browser-wallet"

export function BrowserWalletFunding() {
  const { address, connector } = useConnection()
  if (!address || connector?.id !== browserWalletId) return null

  return (
    <div className="space-y-2 rounded-xl border bg-muted p-3 text-sm">
      <p>
        This wallet lives in this tab. Send only Unichain Sepolia ETH to cover
        gas. Closing the tab can remove access.
      </p>
      <label className="block space-y-1">
        <span className="font-medium">Test wallet address</span>
        <input
          className="block w-full rounded-md border bg-background p-2 font-mono text-xs"
          readOnly
          value={address}
          onFocus={(event) => event.target.select()}
        />
      </label>
    </div>
  )
}
