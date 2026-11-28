"use client"

import type { ReactNode } from "react"
import { formatUnits } from "viem"

import { TrackRecord } from "@/components/vault/track-record"
import { useReadContracts } from "wagmi"

import { VaultActions } from "@/components/vault/vault-actions"
import { TextLink } from "@/components/landing/primitives"
import { Button } from "@/components/ui/button"
import { charterAbi } from "@/generated/abis"
import { addressUrl, chain } from "@/lib/chain"
import type { Vault } from "@/lib/vault"

const amounts = new Intl.NumberFormat("en", { maximumFractionDigits: 4 })

export function VaultDashboard({
  vault,
  actions = false,
  children,
}: {
  vault: Vault
  actions?: boolean
  children?: ReactNode
}) {
  const contract = {
    address: vault.address,
    abi: charterAbi,
    chainId: chain.id,
  } as const
  const { data, error, isPending, isFetching, refetch } = useReadContracts({
    contracts: [
      { ...contract, functionName: "nav" },
      { ...contract, functionName: "totalShares" },
      { ...contract, functionName: "curatorPaused" },
      { ...contract, functionName: "epoch" },
    ],
    query: { refetchInterval: 15_000 },
  })
  const nav = data?.[0].result
  const supply = data?.[1].result
  const paused = data?.[2].result
  const epoch = data?.[3].result

  const display = (value: bigint | undefined) =>
    value === undefined
      ? isPending
        ? "Loading…"
        : "Unavailable"
      : amounts.format(Number(formatUnits(value, 18)))

  return (
    <main className="mx-auto max-w-5xl space-y-8 px-4 py-12 sm:px-6 sm:py-16">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div className="space-y-3">
          <p className="text-sm font-medium text-primary">{chain.name}</p>
          <h1 className="text-4xl font-semibold tracking-tight sm:text-5xl">
            {vault.title}
          </h1>
          <p className="max-w-[56ch] text-muted-foreground">
            {vault.description}
          </p>
          <TextLink href={addressUrl(vault.address)} className="text-sm">
            View contract on Uniscan
          </TextLink>
        </div>
        <Button
          variant="outline"
          onClick={() => void refetch()}
          disabled={isFetching}
        >
          Refresh vault
        </Button>
      </div>
      {error && (
        <p role="alert" className="text-sm text-muted-foreground">
          The network couldn’t refresh vault data. Try again in a moment.
        </p>
      )}
      <dl className="grid gap-px overflow-hidden rounded-2xl border bg-border sm:grid-cols-2 lg:grid-cols-4">
        {[
          [
            "Vault value",
            nav === undefined
              ? display(nav)
              : `${display(nav)} ${vault.tokens[1].symbol}`,
          ],
          ["Total shares", display(supply)],
          [
            "Manager",
            paused === undefined
              ? display(undefined)
              : paused
                ? "Paused"
                : "Active",
          ],
          [
            "Review period ends",
            epoch?.endsAt
              ? new Date(epoch.endsAt * 1000)
                  .toISOString()
                  .slice(0, 16)
                  .replace("T", " ") + " UTC"
              : display(undefined),
          ],
        ].map(([label, value]) => (
          <div key={label} className="bg-card p-5">
            <dt className="text-sm text-muted-foreground">{label}</dt>
            <dd className="mt-2 text-lg font-semibold break-words tabular-nums">
              {value}
            </dd>
          </div>
        ))}
      </dl>
      {nav === undefined && data && (
        <p className="text-sm text-muted-foreground">
          A current oracle price is needed to show the vault value. Withdrawals
          do not use the oracle.
        </p>
      )}
      {actions && (
        <VaultActions vault={vault} onConfirmed={() => void refetch()} />
      )}
      <TrackRecord address={vault.address} />
      {children}
    </main>
  )
}
