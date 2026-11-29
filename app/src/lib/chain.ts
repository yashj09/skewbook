import { unichainSepolia } from "viem/chains"

/** Unichain Sepolia (1301). viem's definition already carries the public RPC and Uniscan. */
export const chain = unichainSepolia

export const RPC_URL = "https://sepolia.unichain.org"
export const EXPLORER_URL = "https://sepolia.uniscan.xyz"

export function addressUrl(address: string): string {
  return `${EXPLORER_URL}/address/${address}`
}

export function txUrl(hash: string): string {
  return `${EXPLORER_URL}/tx/${hash}`
}
