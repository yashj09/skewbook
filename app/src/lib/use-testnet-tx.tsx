"use client"

import * as React from "react"
import type { Hex } from "viem"
import { toast } from "sonner"
import { useSignTypedData, useSwitchChain, useWriteContract } from "wagmi"

import { chain, txUrl } from "@/lib/chain"
import { ACTION_TOAST_ID, useDesk } from "@/lib/desk-state"
import { sepoliaPublicClient } from "@/lib/skewbook-chain"
import { plainChainError } from "@/lib/testnet"

function UniscanLink({ hash }: { hash: Hex }) {
  return (
    <a
      href={txUrl(hash)}
      target="_blank"
      rel="noreferrer"
      className="underline underline-offset-4 hover:text-foreground"
    >
      View on Uniscan
    </a>
  )
}

export interface TxCopy {
  /** Shown while the wallet asks for confirmation, e.g. "Approve ETH in your wallet". */
  pending: string
  /** Shown once the transaction is in a block, e.g. "ETH approved for trading". */
  done: string
}

/**
 * Sends one Testnet transaction the way the old desk did: switch to Unichain Sepolia if needed,
 * ask the wallet, wait for the receipt, re-read the chain. One toast follows it from the wallet
 * prompt to the Uniscan link, or to a plain-language failure with the decoded error.
 */
export function useTestnetTx() {
  const { wallet, live } = useDesk()
  const { mutateAsync: switchChain } = useSwitchChain()
  const { mutateAsync: writeContract } = useWriteContract()
  const { mutateAsync: signTypedData } = useSignTypedData()
  const [busy, setBusy] = React.useState(false)

  const ensureChain = React.useCallback(async () => {
    if (!wallet.rightChain) await switchChain({ chainId: chain.id })
  }, [wallet.rightChain, switchChain])

  const send = React.useCallback(
    async (copy: TxCopy, submit: () => Promise<Hex>): Promise<boolean> => {
      setBusy(true)
      toast.loading(copy.pending, { id: ACTION_TOAST_ID, description: undefined })
      try {
        await ensureChain()
        const hash = await submit()
        toast.loading("Waiting for Unichain Sepolia to confirm", {
          id: ACTION_TOAST_ID,
          description: <UniscanLink hash={hash} />,
        })
        const receipt = await sepoliaPublicClient.waitForTransactionReceipt({ hash })
        if (receipt.status !== "success") {
          throw new Error(`Transaction ${hash} reverted on chain.`)
        }
        await live.refresh()
        toast.success(copy.done, { id: ACTION_TOAST_ID, description: <UniscanLink hash={hash} /> })
        return true
      } catch (err) {
        const { message, detail } = plainChainError(err)
        toast.error(message, { id: ACTION_TOAST_ID, description: detail })
        return false
      } finally {
        setBusy(false)
      }
    },
    [ensureChain, live]
  )

  return { busy, send, writeContract, signTypedData, ensureChain }
}
