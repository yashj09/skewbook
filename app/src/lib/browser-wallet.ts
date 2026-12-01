import { createWalletClient, http, type Address, type Hex } from "viem"
import { generatePrivateKey, privateKeyToAccount } from "viem/accounts"
import { createConnector } from "wagmi"

import { chain, RPC_URL } from "@/lib/chain"

export const browserWalletId = "skewbook-browser-wallet"
const keyName = "skewbook.testnet-wallet"
const connectionKey = "skewbook.testnet-wallet.connected"

export const browserWallet = createConnector((config) => {
  function getAccount(create = false) {
    if (typeof window === "undefined") return
    let key = sessionStorage.getItem(keyName) as Hex | null
    if (!key && create) {
      key = generatePrivateKey()
      sessionStorage.setItem(keyName, key)
    }
    return key ? privateKeyToAccount(key) : undefined
  }

  return {
    id: browserWalletId,
    name: "Browser test wallet",
    type: browserWalletId,
    async connect<WithCapabilities extends boolean = false>(parameters?: {
      withCapabilities?: WithCapabilities | boolean
    }) {
      const account = getAccount(true)
      if (!account)
        throw new Error("Open SkewBook in a browser to create a test wallet.")
      sessionStorage.setItem(connectionKey, "true")
      return {
        accounts: (parameters?.withCapabilities
          ? [{ address: account.address, capabilities: {} }]
          : [account.address]) as unknown as WithCapabilities extends true
          ? readonly {
              address: Address
              capabilities: Record<string, unknown>
            }[]
          : readonly Address[],
        chainId: chain.id,
      }
    },
    async disconnect() {
      sessionStorage.removeItem(connectionKey)
    },
    async getAccounts() {
      const account = getAccount()
      return account ? [account.address] : []
    },
    async getChainId() {
      return chain.id
    },
    async isAuthorized() {
      return Boolean(getAccount() && sessionStorage.getItem(connectionKey))
    },
    async getProvider() {
      return {
        async request({
          method,
          params,
        }: {
          method: string
          params?: [{ from?: Address; to?: Address; data?: Hex; value?: Hex }]
        }) {
          const account = getAccount()
          if (!account)
            throw new Error("Connect your browser test wallet first.")
          if (method === "eth_chainId") return `0x${chain.id.toString(16)}`
          if (method === "eth_accounts") return [account.address]
          if (method === "eth_signTypedData_v4") {
            const [, rawTypedData] = (params ?? []) as unknown as [
              Address,
              string | Record<string, unknown>,
            ]
            const parsed =
              typeof rawTypedData === "string"
                ? JSON.parse(rawTypedData)
                : rawTypedData
            return account.signTypedData(parsed)
          }
          if (method !== "eth_sendTransaction") {
            throw new Error(
              "This browser wallet only supports SkewBook test transactions and typed intents."
            )
          }
          const transaction = params?.[0]
          const valueWei = transaction?.value
            ? BigInt(transaction.value)
            : BigInt(0)
          if (
            transaction?.from?.toLowerCase() !==
              account.address.toLowerCase() ||
            !transaction?.to ||
            !transaction.data ||
            valueWei > BigInt("10000000000000000")
          ) {
            throw new Error(
              "This browser wallet can only submit SkewBook test contract calls."
            )
          }
          const wallet = createWalletClient({
            account,
            chain,
            transport: http(RPC_URL),
          })
          return wallet.sendTransaction({
            to: transaction.to,
            data: transaction.data,
            value: valueWei,
          })
        },
      }
    },
    onAccountsChanged(accounts) {
      if (!accounts.length) config.emitter.emit("disconnect")
    },
    onChainChanged() {
      // This connector always signs with the Unichain Sepolia chain ID.
    },
    onDisconnect() {
      config.emitter.emit("disconnect")
    },
  }
})
