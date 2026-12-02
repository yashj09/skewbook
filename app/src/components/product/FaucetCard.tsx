"use client"

import { DetailRow } from "@/components/product/Advanced"
import { ConnectMenu } from "@/components/site/ConnectMenu"
import { Button } from "@/components/ui/button"
import {
  Card,
  CardContent,
  CardDescription,
  CardFooter,
  CardHeader,
  CardTitle,
} from "@/components/ui/card"
import { Spinner } from "@/components/ui/spinner"
import { skewBookFaucetAbi } from "@/generated/abis"
import { unichainSepoliaDeployment } from "@/generated/deployments"
import { useDesk } from "@/lib/desk-state"
import { formatUsd } from "@/lib/product-view"
import { useTestnetTx } from "@/lib/use-testnet-tx"

/** Testnet only: the wallet's balances and the faucet that hands out test ETH and USDC. */
export function FaucetCard({ className }: { className?: string }) {
  const { mode, live, wallet, walletEth, walletUsdc } = useDesk()
  const tx = useTestnetTx()
  const gas = live.balances ? Number(live.balances.nativeEth) / 1e18 : null

  const claim = () =>
    tx.send({ pending: "Confirm the faucet claim in your wallet", done: "Test ETH and USDC claimed" }, () =>
      tx.writeContract({
        address: unichainSepoliaDeployment.faucet,
        abi: skewBookFaucetAbi,
        functionName: "claim",
      })
    )

  if (mode !== "testnet") return null

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>Test tokens</CardTitle>
        <CardDescription>
          The faucet sends test ETH and USDC for these pools. Gas is paid in Unichain Sepolia ETH,
          which it does not send.
        </CardDescription>
      </CardHeader>
      {wallet.connected && (
        <CardContent>
          <dl className="flex flex-col gap-2 text-sm">
            <DetailRow label="Test ETH">{walletEth.toFixed(4)}</DetailRow>
            <DetailRow label="Test USDC">{formatUsd(walletUsdc)}</DetailRow>
            <DetailRow label="ETH for gas">{gas === null ? "…" : gas.toFixed(4)}</DetailRow>
          </dl>
        </CardContent>
      )}
      <CardFooter>
        {wallet.connected ? (
          <Button
            variant="outline"
            className="w-full"
            disabled={tx.busy}
            onClick={() => void claim()}
          >
            {tx.busy && <Spinner data-icon="inline-start" />}
            Claim test tokens
          </Button>
        ) : (
          <ConnectMenu align="center">
            <Button variant="outline" className="w-full">
              Connect a wallet
            </Button>
          </ConnectMenu>
        )}
      </CardFooter>
    </Card>
  )
}
