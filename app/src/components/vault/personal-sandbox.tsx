"use client"

import { useRef, useState } from "react"
import { BaseError, zeroAddress, type Hash } from "viem"
import {
  useConnect,
  useConnection,
  useConnectors,
  usePublicClient,
  useReadContract,
  useSwitchChain,
  useWriteContract,
} from "wagmi"
import { getConnection } from "wagmi/actions"

import { BrowserWalletFunding } from "@/components/vault/browser-wallet-funding"
import { Button } from "@/components/ui/button"
import { TextLink } from "@/components/landing/primitives"
import { VaultActions } from "@/components/vault/vault-actions"
import { sandboxFactoryAbi } from "@/generated/abis"
import { sandboxDeployment } from "@/generated/deployments"
import { addressUrl, chain, txUrl } from "@/lib/chain"
import { wagmiConfig } from "@/lib/wagmi"

const factory = {
  address: sandboxDeployment.sandboxFactory,
  abi: sandboxFactoryAbi,
  chainId: chain.id,
} as const

export function PersonalSandbox() {
  const { address, chainId } = useConnection()
  const client = usePublicClient({ chainId: chain.id })
  const connectors = useConnectors()
  const connect = useConnect()
  const switchChain = useSwitchChain()
  const write = useWriteContract()
  const [selection, setSelection] = useState<{ owner: string; id: bigint }>()
  const [pending, setPending] = useState("")
  const [error, setError] = useState("")
  const [hash, setHash] = useState<Hash>()
  const inFlight = useRef(false)

  const ids = useReadContract({
    ...factory,
    functionName: "sandboxesOf",
    args: [address ?? zeroAddress],
    query: { enabled: Boolean(address), refetchInterval: 15_000 },
  })
  const selected =
    selection?.owner === address && selection ? selection.id : ids.data?.at(-1)
  const sandbox = useReadContract({
    ...factory,
    functionName: "get",
    args: [selected ?? BigInt(0)],
    query: { enabled: selected !== undefined, refetchInterval: 15_000 },
  })
  const vault = sandbox.data
  const launched = vault && vault.charter !== zeroAddress

  async function transact(action: "create" | "launch") {
    if (!address || !client || inFlight.current || chainId !== chain.id) return
    inFlight.current = true
    setError("")
    setHash(undefined)
    setPending(
      action === "create"
        ? "Confirm setup in your wallet…"
        : "Preparing your vault address…"
    )

    function ensureWallet() {
      const current = getConnection(wagmiConfig)
      if (current.address !== address || current.chainId !== chain.id) {
        throw new Error(
          "Your connected wallet or network changed. Check it and try again."
        )
      }
    }

    try {
      ensureWallet()
      let transaction: Hash
      if (action === "create") {
        const call = {
          ...factory,
          account: address,
          functionName: "create",
        } as const
        await client.simulateContract(call)
        ensureWallet()
        transaction = await write.mutateAsync(call)
      } else {
        if (selected === undefined) return
        const args = await client.readContract({
          ...factory,
          functionName: "constructorArgs",
          args: [selected],
        })
        const { prepareSandboxLaunch } = await import("@/lib/sandbox-launch")
        const { salt, initCode } = await prepareSandboxLaunch(
          args,
          async (candidate) =>
            Boolean(await client.getCode({ address: candidate }))
        )
        const call = {
          ...factory,
          account: address,
          functionName: "launch",
          args: [selected, salt, initCode],
        } as const
        await client.simulateContract(call)
        ensureWallet()
        setPending("Confirm launch in your wallet…")
        transaction = await write.mutateAsync(call)
      }
      setHash(transaction)
      setPending("Waiting for confirmation…")
      const receipt = await client.waitForTransactionReceipt({
        hash: transaction,
      })
      setHash(receipt.transactionHash)
      if (receipt.status !== "success")
        throw new Error(
          "The transaction reverted. Refresh the sandbox and try again."
        )
      if (action === "create") setSelection(undefined)
      await Promise.all([
        ids.refetch(),
        selected === undefined ? undefined : sandbox.refetch(),
      ])
    } catch (cause) {
      setError(
        cause instanceof BaseError
          ? cause.shortMessage
          : cause instanceof Error
            ? cause.message
            : "The sandbox transaction could not be completed."
      )
    } finally {
      inFlight.current = false
      setPending("")
    }
  }

  const walletError = connect.error ?? switchChain.error

  return (
    <section className="space-y-5" aria-labelledby="personal-sandbox">
      <div className="space-y-4 rounded-2xl border bg-card p-5 sm:p-7">
        <h2
          id="personal-sandbox"
          className="text-2xl font-semibold tracking-tight"
        >
          Create your own sandbox
        </h2>
        <p className="max-w-[60ch] text-sm text-muted-foreground">
          Set up test tokens, then launch a vault you own. Each step sends a
          separate wallet confirmation and needs Unichain Sepolia ETH for gas.
        </p>
        {!address ? (
          <div className="flex flex-wrap gap-2">
            {connectors.map((connector) => (
              <Button
                key={connector.uid}
                disabled={connect.isPending}
                onClick={() => connect.mutate({ connector })}
              >
                Connect {connector.name}
              </Button>
            ))}
            {!connectors.length && (
              <p className="text-sm text-muted-foreground">
                Open this page in a browser with an Ethereum wallet extension to
                connect.
              </p>
            )}
          </div>
        ) : chainId !== chain.id ? (
          <Button
            disabled={switchChain.isPending}
            onClick={() => switchChain.mutate({ chainId: chain.id })}
          >
            Switch to {chain.name}
          </Button>
        ) : (
          <div className="flex flex-wrap items-end gap-3">
            {Boolean(ids.data?.length) && (
              <label className="grid gap-1.5 text-sm font-medium">
                Your sandbox
                <select
                  className="h-8 rounded-md border bg-background px-2"
                  value={selected?.toString() ?? ""}
                  disabled={Boolean(pending)}
                  onChange={(event) =>
                    setSelection({
                      owner: address,
                      id: BigInt(event.target.value),
                    })
                  }
                >
                  {ids.data?.map((id) => (
                    <option key={id.toString()} value={id.toString()}>
                      Sandbox {id.toString()}
                    </option>
                  ))}
                </select>
              </label>
            )}
            <Button
              variant={vault && !launched ? "outline" : "default"}
              disabled={Boolean(pending) || !ids.data}
              onClick={() => void transact("create")}
            >
              Set up sandbox
            </Button>
            {vault && !launched && (
              <Button
                disabled={Boolean(pending)}
                onClick={() => void transact("launch")}
              >
                Launch vault
              </Button>
            )}
          </div>
        )}
        <BrowserWalletFunding />
        {pending && (
          <p role="status" className="text-sm">
            {pending}
          </p>
        )}
        {hash && (
          <TextLink href={txUrl(hash)} className="text-sm">
            View sandbox transaction on Uniscan
          </TextLink>
        )}
        {launched && (
          <p className="text-sm">
            Your vault is live.{" "}
            <TextLink href={addressUrl(vault.charter)}>
              View it on Uniscan
            </TextLink>
            .
          </p>
        )}
        {(error || walletError || ids.isError || sandbox.isError) && (
          <p role="alert" className="text-sm text-destructive">
            {error ||
              walletError?.message ||
              "Sandbox data is temporarily unavailable. Try again in a moment."}
          </p>
        )}
      </div>
      {launched && vault.owner === address && (
        <VaultActions
          key={vault.charter}
          vault={{
            title: "Your sandbox vault",
            description: "",
            address: vault.charter,
            tokens: [
              { address: vault.token0, symbol: "Sandbox token 0" },
              { address: vault.token1, symbol: "Sandbox token 1" },
            ],
          }}
          onConfirmed={() => void sandbox.refetch()}
        />
      )}
    </section>
  )
}
