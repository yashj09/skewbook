"use client"

import { useRef, useState, type FormEvent } from "react"
import {
  BaseError,
  ContractFunctionRevertedError,
  formatUnits,
  parseUnits,
  type Hash,
} from "viem"
import {
  useConnect,
  useConnection,
  useConnectors,
  useDisconnect,
  usePublicClient,
  useReadContracts,
  useSwitchChain,
  useWriteContract,
} from "wagmi"
import { getConnection } from "wagmi/actions"

import { TextLink } from "@/components/landing/primitives"
import { BrowserWalletFunding } from "@/components/vault/browser-wallet-funding"
import { Button } from "@/components/ui/button"
import { charterAbi, mockErc20Abi } from "@/generated/abis"
import { chain, txUrl } from "@/lib/chain"
import type { Vault } from "@/lib/vault"
import { wagmiConfig } from "@/lib/wagmi"

const zero = BigInt(0)
const shareId = zero
const unitDecimals = 18

function amount(input: string) {
  if (!/^\d+(\.\d{1,18})?$/.test(input.trim())) return zero
  return parseUnits(input.trim(), unitDecimals)
}

function minimum(quoted: bigint) {
  return (quoted * BigInt(995) + BigInt(999)) / BigInt(1000)
}

function message(error: unknown) {
  if (error instanceof BaseError) {
    const revert = error.walk(
      (cause) => cause instanceof ContractFunctionRevertedError
    )
    if (revert instanceof ContractFunctionRevertedError) {
      if (revert.data?.errorName === "StaleOracle")
        return "The demo price feed needs a fresh price before you can deposit."
      if (revert.data?.errorName === "Slippage")
        return "The quote changed before confirmation. Request a new transaction."
      if (revert.data?.errorName === "AumCapExceeded")
        return "The vault would exceed its deposit limit. Try smaller amounts."
      if (revert.data?.errorName)
        return `The contract rejected the transaction (${revert.data.errorName}).`
    }
    return error.shortMessage
  }
  return error instanceof Error
    ? error.message
    : "The transaction couldn’t be prepared."
}

export function VaultActions({
  vault,
  onConfirmed,
}: {
  vault: Vault
  onConfirmed: () => void
}) {
  const { address, chainId } = useConnection()
  const connectors = useConnectors()
  const connect = useConnect()
  const disconnect = useDisconnect()
  const switchChain = useSwitchChain()
  const write = useWriteContract()
  const client = usePublicClient({ chainId: chain.id })
  const [mode, setMode] = useState<"deposit" | "withdraw">("deposit")
  const [tokenA, setTokenA] = useState("")
  const [tokenB, setTokenB] = useState("")
  const [shares, setShares] = useState("")
  const [pending, setPending] = useState("")
  const [status, setStatus] = useState("")
  const [error, setError] = useState("")
  const [hash, setHash] = useState<Hash>()
  const locked = useRef(false)
  const submission = address ?? "0x0000000000000000000000000000000000000000"
  const [a, b] = vault.tokens
  const token0 = {
    address: a.address,
    abi: mockErc20Abi,
    chainId: chain.id,
  } as const
  const token1 = {
    address: b.address,
    abi: mockErc20Abi,
    chainId: chain.id,
  } as const
  const charter = {
    address: vault.address,
    abi: charterAbi,
    chainId: chain.id,
  } as const
  const balances = useReadContracts({
    contracts: [
      { ...token0, functionName: "balanceOf", args: [submission] },
      { ...token1, functionName: "balanceOf", args: [submission] },
      {
        ...token0,
        functionName: "allowance",
        args: [submission, vault.address],
      },
      {
        ...token1,
        functionName: "allowance",
        args: [submission, vault.address],
      },
      { ...charter, functionName: "balanceOf", args: [submission, shareId] },
    ],
    query: { enabled: Boolean(address), refetchInterval: 15_000 },
  })
  const [balance0, balance1, allowance0, allowance1, shareBalance] =
    balances.data ?? []
  const max0 = amount(tokenA)
  const max1 = amount(tokenB)
  const sharesIn = amount(shares)
  const needsA = max0 > (allowance0?.result ?? zero)
  const needsB = max1 > (allowance1?.result ?? zero)
  const balancesReady =
    balance0?.result !== undefined &&
    balance1?.result !== undefined &&
    allowance0?.result !== undefined &&
    allowance1?.result !== undefined
  const validToken = (input: string) => /^\d+(\.\d{1,18})?$/.test(input.trim())
  const canDeposit =
    balancesReady &&
    max0 + max1 > zero &&
    (!tokenA || validToken(tokenA)) &&
    (!tokenB || validToken(tokenB)) &&
    max0 <= balance0.result &&
    max1 <= balance1.result
  const canWithdraw =
    shareBalance?.result !== undefined &&
    sharesIn > zero &&
    sharesIn <= shareBalance.result

  function ensureWallet() {
    const current = getConnection(wagmiConfig)
    if (current.address !== address || current.chainId !== chain.id) {
      throw new Error(
        "The connected wallet or network changed. Check it and try again."
      )
    }
  }

  async function run(label: string, send: () => Promise<Hash>) {
    if (!client || !address || locked.current) return
    locked.current = true
    setError("")
    setStatus("")
    setHash(undefined)
    setPending(label)
    try {
      ensureWallet()
      const transaction = await send()
      setHash(transaction)
      setPending("Waiting for confirmation…")
      const receipt = await client.waitForTransactionReceipt({
        hash: transaction,
      })
      setHash(receipt.transactionHash)
      if (receipt.status !== "success")
        throw new Error("The transaction reverted on-chain.")
      setStatus("Transaction confirmed.")
      onConfirmed()
      await balances.refetch()
    } catch (cause) {
      setError(message(cause))
    } finally {
      setPending("")
      locked.current = false
    }
  }

  function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!address || !client || chainId !== chain.id) return
    if (mode === "deposit" && canDeposit) {
      if (needsA || needsB) {
        const token = needsA ? token0 : token1
        void run("Confirm token approval in your wallet…", () =>
          write.mutateAsync({
            ...token,
            account: address,
            functionName: "approve",
            args: [vault.address, needsA ? max0 : max1],
          })
        )
        return
      }
      void run("Preparing deposit…", async () => {
        const call = {
          ...charter,
          account: address,
          functionName: "deposit",
        } as const
        const { result } = await client.simulateContract({
          ...call,
          args: [max0, max1, zero, address],
        })
        ensureWallet()
        return write.mutateAsync({
          ...call,
          args: [max0, max1, minimum(result[0]), address],
        })
      })
    }
    if (mode === "withdraw" && canWithdraw) {
      void run("Preparing withdrawal…", async () => {
        const call = {
          ...charter,
          account: address,
          functionName: "withdraw",
        } as const
        const { result } = await client.simulateContract({
          ...call,
          args: [sharesIn, zero, zero, address],
        })
        ensureWallet()
        return write.mutateAsync({
          ...call,
          args: [sharesIn, minimum(result[0]), minimum(result[1]), address],
        })
      })
    }
  }

  return (
    <section
      className="max-w-xl space-y-5 rounded-2xl border bg-card p-5 sm:p-7"
      aria-labelledby="vault-actions"
    >
      <h2 id="vault-actions" className="text-2xl font-semibold tracking-tight">
        Use the demo vault
      </h2>
      <p className="text-sm text-muted-foreground">
        You’ll need Unichain Sepolia ETH for gas. The vault uses test tokens.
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
      ) : (
        <>
          <div className="flex flex-wrap items-center justify-between gap-3 border-b pb-4">
            <span className="font-mono text-sm">
              {address.slice(0, 6)}…{address.slice(-4)}
            </span>
            <Button
              variant="outline"
              disabled={Boolean(pending)}
              onClick={() => disconnect.mutate()}
            >
              Disconnect
            </Button>
          </div>
          <BrowserWalletFunding />
          {chainId !== chain.id ? (
            <Button
              disabled={switchChain.isPending}
              onClick={() => switchChain.mutate({ chainId: chain.id })}
            >
              Switch to {chain.name}
            </Button>
          ) : (
            <>
              <div className="flex flex-wrap gap-2">
                <Button
                  disabled={Boolean(pending)}
                  onClick={() =>
                    void run("Confirm test token request…", () =>
                      write.mutateAsync({
                        ...token0,
                        account: address,
                        functionName: "mint",
                        args: [address, parseUnits("10", 18)],
                      })
                    )
                  }
                  variant="outline"
                >
                  Get 10 {a.symbol}
                </Button>
                <Button
                  disabled={Boolean(pending)}
                  onClick={() =>
                    void run("Confirm test token request…", () =>
                      write.mutateAsync({
                        ...token1,
                        account: address,
                        functionName: "mint",
                        args: [address, parseUnits("10", 18)],
                      })
                    )
                  }
                  variant="outline"
                >
                  Get 10 {b.symbol}
                </Button>
              </div>
              <div
                className="flex gap-2"
                role="group"
                aria-label="Vault action"
              >
                <Button
                  variant={mode === "deposit" ? "default" : "outline"}
                  aria-pressed={mode === "deposit"}
                  disabled={Boolean(pending)}
                  onClick={() => setMode("deposit")}
                >
                  Deposit
                </Button>
                <Button
                  variant={mode === "withdraw" ? "default" : "outline"}
                  aria-pressed={mode === "withdraw"}
                  disabled={Boolean(pending)}
                  onClick={() => setMode("withdraw")}
                >
                  Withdraw
                </Button>
              </div>
              <form onSubmit={handleSubmit} className="space-y-4">
                {mode === "deposit" ? (
                  <>
                    <AmountField
                      label={`Maximum ${a.symbol} to deposit`}
                      balance={balance0?.result}
                      value={tokenA}
                      setValue={setTokenA}
                      disabled={Boolean(pending)}
                    />
                    <AmountField
                      label={`Maximum ${b.symbol} to deposit`}
                      balance={balance1?.result}
                      value={tokenB}
                      setValue={setTokenB}
                      disabled={Boolean(pending)}
                    />
                    <p className="text-sm text-muted-foreground">
                      Approve each token you’ll use, then confirm the deposit.
                      Charter uses only the amounts needed for your share.
                    </p>
                  </>
                ) : (
                  <AmountField
                    label="Shares to withdraw"
                    balance={shareBalance?.result}
                    value={shares}
                    setValue={setShares}
                    disabled={Boolean(pending)}
                  />
                )}
                <p className="text-sm text-muted-foreground">
                  Deposits and withdrawals use a fresh quote with a 0.5%
                  tolerance.
                </p>
                <Button
                  type="submit"
                  disabled={
                    Boolean(pending) ||
                    !(mode === "deposit" ? canDeposit : canWithdraw)
                  }
                >
                  {mode === "withdraw"
                    ? "Withdraw tokens"
                    : needsA
                      ? `Approve ${a.symbol}`
                      : needsB
                        ? `Approve ${b.symbol}`
                        : "Deposit tokens"}
                </Button>
              </form>
            </>
          )}
        </>
      )}
      {(pending || status) && (
        <p role="status" className="text-sm">
          {pending || status}
        </p>
      )}
      {hash && (
        <TextLink href={txUrl(hash)} className="text-sm">
          View transaction on Uniscan
        </TextLink>
      )}
      {(error || connect.error || switchChain.error) && (
        <p role="alert" className="text-sm text-destructive">
          {error || message(connect.error || switchChain.error)}
        </p>
      )}
    </section>
  )
}

function AmountField({
  label,
  balance,
  value,
  setValue,
  disabled,
}: {
  label: string
  balance?: bigint
  value: string
  setValue: (value: string) => void
  disabled: boolean
}) {
  return (
    <div className="space-y-1.5">
      <label className="block space-y-1.5 text-sm font-medium">
        <span>{label}</span>
        <input
          className="block h-10 w-full rounded-lg border bg-background px-3 focus-visible:outline-2 focus-visible:outline-ring"
          inputMode="decimal"
          pattern="[0-9]+([.][0-9]{1,18})?"
          placeholder="0"
          value={value}
          onChange={(event) => setValue(event.target.value)}
          disabled={disabled}
        />
      </label>
      <div className="flex flex-wrap items-center gap-2 text-xs text-muted-foreground">
        <span>
          Available{" "}
          {balance === undefined ? "—" : formatUnits(balance, unitDecimals)}
        </span>
        {balance !== undefined && balance > zero && (
          <Button
            type="button"
            variant="outline"
            size="xs"
            disabled={disabled}
            onClick={() => setValue(formatUnits(balance, unitDecimals))}
          >
            Use max
          </Button>
        )}
      </div>
    </div>
  )
}
