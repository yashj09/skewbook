import { createConfig, http } from "wagmi"

import { browserWallet } from "@/lib/browser-wallet"
import { chain, RPC_URL } from "@/lib/chain"

/** Injected wallets are discovered through EIP-6963; no wallet-kit dependency. */
export const wagmiConfig = createConfig({
  chains: [chain],
  connectors: [browserWallet],
  ssr: true,
  transports: {
    [chain.id]: http(RPC_URL),
  },
})

declare module "wagmi" {
  interface Register {
    config: typeof wagmiConfig
  }
}
