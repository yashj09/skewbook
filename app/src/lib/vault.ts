import type { Address } from "viem"

import { liveDeployment, sandboxDeployment } from "@/generated/deployments"

export type Vault = {
  title: string
  description: string
  address: Address
  tokens: readonly [
    { address: Address; symbol: string },
    { address: Address; symbol: string },
  ]
}

export const liveVault = {
  title: "Live demo vault",
  description:
    "Follow a real Charter vault on the test network. Connect a wallet to deposit or withdraw test tokens.",
  address: liveDeployment.charter,
  tokens: [
    { address: liveDeployment.token0, symbol: "cDEMO-A" },
    { address: liveDeployment.token1, symbol: "cDEMO-B" },
  ],
} satisfies Vault

export const exampleVault = {
  title: "Example sandbox",
  description:
    "See the sample vault deployed through Charter’s sandbox factory. It uses test tokens.",
  address: sandboxDeployment.exampleCharter,
  tokens: [
    { address: sandboxDeployment.exampleToken0, symbol: "cSBX-A" },
    { address: sandboxDeployment.exampleToken1, symbol: "cSBX-B" },
  ],
} satisfies Vault
