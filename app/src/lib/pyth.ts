import type { Hex } from "viem"

export const ETH_USD_FEED_ID =
  "0xff61491a931112ddf1bd8147cd1b641375f79f5825126d665480874634fd0ace" as const

export interface PythHermesQuote {
  ok: boolean
  priceUsd: number
  confUsd: number
  publishTime: number
  vaaUpdateData: Hex[]
  error?: string
}

interface HermesResponse {
  binary?: { data?: string[] }
  parsed?: Array<{
    id: string
    price: {
      price: string
      conf: string
      expo: number
      publish_time: number
    }
  }>
}

/**
 * Fetch the latest ETH/USD price and binary VAA payload from Pyth Hermes v2.
 * Fails gracefully so Live Sepolia UI falls back to on-chain SkewOracle TWAP or Sim without throwing.
 */
export async function fetchLatestPythEthUsd(
  timeoutMs = 4000
): Promise<PythHermesQuote> {
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), timeoutMs)
  try {
    const url = `https://hermes.pyth.network/v2/updates/price/latest?ids%5B%5D=${ETH_USD_FEED_ID}&encoding=hex`
    const res = await fetch(url, {
      signal: controller.signal,
      cache: "no-store",
    })
    if (!res.ok) {
      return {
        ok: false,
        priceUsd: 0,
        confUsd: 0,
        publishTime: 0,
        vaaUpdateData: [],
        error: `Hermes HTTP ${res.status}`,
      }
    }
    const json = (await res.json()) as HermesResponse
    const parsed = json.parsed?.[0]?.price
    const rawHex = json.binary?.data?.[0]
    if (!parsed || !rawHex) {
      return {
        ok: false,
        priceUsd: 0,
        confUsd: 0,
        publishTime: 0,
        vaaUpdateData: [],
        error: "Malformed Hermes payload",
      }
    }
    const scale = 10 ** parsed.expo
    const priceUsd = Number(parsed.price) * scale
    const confUsd = Number(parsed.conf) * scale
    const vaaHex = (rawHex.startsWith("0x") ? rawHex : `0x${rawHex}`) as Hex
    return {
      ok: true,
      priceUsd,
      confUsd,
      publishTime: parsed.publish_time,
      vaaUpdateData: [vaaHex],
    }
  } catch (err) {
    return {
      ok: false,
      priceUsd: 0,
      confUsd: 0,
      publishTime: 0,
      vaaUpdateData: [],
      error: err instanceof Error ? err.message : "Hermes request failed",
    }
  } finally {
    clearTimeout(timer)
  }
}
