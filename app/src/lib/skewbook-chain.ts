import {
  BaseError,
  ContractFunctionRevertedError,
  createPublicClient,
  decodeErrorResult,
  http,
  parseAbiItem,
  type Address,
  type Hex,
} from "viem"

import {
  demoTokenAbi,
  flashblockAbi,
  pythAbi,
  skewBookAbi,
  skewBookErrors,
  v4QuoterAbi,
} from "@/generated/abis"
import {
  unichainSepoliaDeployment,
  type TierKey,
} from "@/generated/deployments"
import {
  inventorySkewBps,
  usdPerEthFromSqrtPrice,
  type CurveParams,
} from "@/lib/as-math"
import { chain, RPC_URL } from "@/lib/chain"

export const sepoliaPublicClient = createPublicClient({
  chain,
  transport: http(RPC_URL),
})

export interface LiveTierSnapshot {
  key: TierKey
  label: string
  hook: Address
  poolId: Hex
  poolKey: {
    currency0: Address
    currency1: Address
    fee: number
    tickSpacing: number
    hooks: Address
  }
  reserve0: bigint
  reserve1: bigint
  wethReserve: bigint
  usdcReserve: bigint
  totalSupply: bigint
  oracleSqrtPriceX96: bigint
  oracleUpdatedAt: number
  oracleLive: boolean
  truncatedTick: number
  midUsd: number
  ethSkewBps: number
  sigmaBps: number
  volClock: number
  paused: boolean
  curveParams: CurveParams
  mandate: {
    gammaMinBps: number
    gammaMaxBps: number
    baseSpreadMinBps: number
    baseSpreadMaxBps: number
    kappaMinBps: number
    kappaMaxBps: number
    targetSkewMinBps: number
    targetSkewMaxBps: number
    maxShiftCapBps: number
    maxSwapFractionCapBps: number
    oracleMaxAge: number
  }
}

export interface LiveChainTelemetry {
  flashblockNumber: bigint
  blockNumber: bigint
  pythCachedUsd: number
  pythUpdatedAt: number
  tiers: Record<TierKey, LiveTierSnapshot>
}

export interface LiveUserBalances {
  nativeEth: bigint
  weth: bigint
  usdc: bigint
  wethAllowanceRouter: bigint
  usdcAllowanceRouter: bigint
  wethAllowanceHook: bigint
  usdcAllowanceHook: bigint
  shares: bigint
}

export interface OnChainTapeItem {
  id: string
  kind: "Swap" | "Tune" | "Deposit" | "Withdraw"
  tierKey: TierKey
  blockNumber: bigint
  txHash: Hex
  summary: string
  spreadBps?: number
  sigmaBps?: number
  usedFallback?: boolean
}

export function getTierConfig(tierKey: TierKey) {
  const found = unichainSepoliaDeployment.tiers.find((t) => t.key === tierKey)
  if (!found) throw new Error(`Unknown tier: ${tierKey}`)
  return found
}

export async function readAllLiveTelemetry(): Promise<LiveChainTelemetry> {
  const [blockNumber, flashblockNumber, pythRaw, ...snapshots] =
    await Promise.all([
      sepoliaPublicClient.getBlockNumber(),
      sepoliaPublicClient
        .readContract({
          address: unichainSepoliaDeployment.flashblockNumber,
          abi: flashblockAbi,
          functionName: "getFlashblockNumber",
        })
        .catch(() => 0n),
      sepoliaPublicClient
        .readContract({
          address: unichainSepoliaDeployment.pyth,
          abi: pythAbi,
          functionName: "getPriceUnsafe",
          args: [unichainSepoliaDeployment.pythFeedId],
        })
        .catch(() => ({ price: 0n, conf: 0n, expo: -8, publishTime: 0n })),
      ...unichainSepoliaDeployment.tiers.map((t) =>
        sepoliaPublicClient.readContract({
          address: t.hook,
          abi: skewBookAbi,
          functionName: "getSnapshot",
        })
      ),
    ])

  const tiers = {} as Record<TierKey, LiveTierSnapshot>
  const weth0 = unichainSepoliaDeployment.wethIsCurrency0

  unichainSepoliaDeployment.tiers.forEach((tier, idx) => {
    const s = snapshots[idx]
    const midUsd = usdPerEthFromSqrtPrice(s.oracleSqrtPriceX96, weth0)
    const rawSkew = inventorySkewBps(
      s.reserve0,
      s.reserve1,
      s.oracleSqrtPriceX96,
      s.curveParams.targetSkewBps
    )
    tiers[tier.key] = {
      key: tier.key,
      label: tier.label,
      hook: tier.hook,
      poolId: tier.poolId,
      poolKey: tier.poolKey,
      reserve0: s.reserve0,
      reserve1: s.reserve1,
      wethReserve: weth0 ? s.reserve0 : s.reserve1,
      usdcReserve: weth0 ? s.reserve1 : s.reserve0,
      totalSupply: s.totalSupply,
      oracleSqrtPriceX96: s.oracleSqrtPriceX96,
      oracleUpdatedAt: Number(s.oracleUpdatedAt),
      oracleLive: s.oracleLive,
      truncatedTick: Number(s.truncatedTick),
      midUsd,
      ethSkewBps: weth0 ? rawSkew : -rawSkew,
      sigmaBps: Number(s.sigmaBps),
      volClock: Number(s.volClock),
      paused: s.paused,
      curveParams: {
        gammaBps: Number(s.curveParams.gammaBps),
        baseSpreadBps: Number(s.curveParams.baseSpreadBps),
        kappaBps: Number(s.curveParams.kappaBps),
        targetSkewBps: Number(s.curveParams.targetSkewBps),
        maxShiftBps: Number(s.curveParams.maxShiftBps),
        maxSwapFractionBps: Number(s.curveParams.maxSwapFractionBps),
      },
      mandate: {
        gammaMinBps: Number(s.mandate.gammaMinBps),
        gammaMaxBps: Number(s.mandate.gammaMaxBps),
        baseSpreadMinBps: Number(s.mandate.baseSpreadMinBps),
        baseSpreadMaxBps: Number(s.mandate.baseSpreadMaxBps),
        kappaMinBps: Number(s.mandate.kappaMinBps),
        kappaMaxBps: Number(s.mandate.kappaMaxBps),
        targetSkewMinBps: Number(s.mandate.targetSkewMinBps),
        targetSkewMaxBps: Number(s.mandate.targetSkewMaxBps),
        maxShiftCapBps: Number(s.mandate.maxShiftCapBps),
        maxSwapFractionCapBps: Number(s.mandate.maxSwapFractionCapBps),
        oracleMaxAge: Number(s.mandate.oracleMaxAge),
      },
    }
  })

  return {
    flashblockNumber,
    blockNumber,
    pythCachedUsd: Number(pythRaw.price) * 10 ** pythRaw.expo,
    pythUpdatedAt: Number(pythRaw.publishTime),
    tiers,
  }
}

export async function readUserBalances(
  user: Address,
  tierKey: TierKey
): Promise<LiveUserBalances> {
  const tier = getTierConfig(tierKey)
  const [nativeEth, weth, usdc, wAllowR, uAllowR, wAllowH, uAllowH, shares] =
    await Promise.all([
      sepoliaPublicClient.getBalance({ address: user }),
      sepoliaPublicClient.readContract({
        address: unichainSepoliaDeployment.demoWeth,
        abi: demoTokenAbi,
        functionName: "balanceOf",
        args: [user],
      }),
      sepoliaPublicClient.readContract({
        address: unichainSepoliaDeployment.demoUsdc,
        abi: demoTokenAbi,
        functionName: "balanceOf",
        args: [user],
      }),
      sepoliaPublicClient.readContract({
        address: unichainSepoliaDeployment.demoWeth,
        abi: demoTokenAbi,
        functionName: "allowance",
        args: [user, unichainSepoliaDeployment.router],
      }),
      sepoliaPublicClient.readContract({
        address: unichainSepoliaDeployment.demoUsdc,
        abi: demoTokenAbi,
        functionName: "allowance",
        args: [user, unichainSepoliaDeployment.router],
      }),
      sepoliaPublicClient.readContract({
        address: unichainSepoliaDeployment.demoWeth,
        abi: demoTokenAbi,
        functionName: "allowance",
        args: [user, tier.hook],
      }),
      sepoliaPublicClient.readContract({
        address: unichainSepoliaDeployment.demoUsdc,
        abi: demoTokenAbi,
        functionName: "allowance",
        args: [user, tier.hook],
      }),
      sepoliaPublicClient.readContract({
        address: tier.hook,
        abi: skewBookAbi,
        functionName: "balanceOf",
        args: [user],
      }),
    ])

  return {
    nativeEth,
    weth,
    usdc,
    wethAllowanceRouter: wAllowR,
    usdcAllowanceRouter: uAllowR,
    wethAllowanceHook: wAllowH,
    usdcAllowanceHook: uAllowH,
    shares,
  }
}

export async function quoteLiveTierViaV4Quoter(
  tierKey: TierKey,
  zeroForOne: boolean,
  exactAmountIn: bigint
): Promise<{ amountOut: bigint; gasEstimate: bigint }> {
  const tier = getTierConfig(tierKey)
  const { result } = await sepoliaPublicClient.simulateContract({
    address: unichainSepoliaDeployment.v4Quoter,
    abi: v4QuoterAbi,
    functionName: "quoteExactInputSingle",
    args: [
      {
        poolKey: tier.poolKey,
        zeroForOne,
        exactAmount: exactAmountIn,
        hookData: "0x",
      },
    ],
  })
  return { amountOut: result[0], gasEstimate: result[1] }
}

const SWAP_SKEWED_EVENT = parseAbiItem(
  "event SwapSkewed(address indexed sender, bool indexed zeroForOne, uint256 amountIn, uint256 amountOut, int24 reservationShiftBps, uint16 halfSpreadBps, int24 effectiveSpreadBps, int24 preSkewBps, int24 postSkewBps, uint64 sigmaBps, bool usedFallbackOracle)"
)
const PARAMS_TUNED_EVENT = parseAbiItem(
  "event ParamsTuned(address indexed actor, uint32 gammaBps, uint16 baseSpreadBps, uint16 kappaBps, int16 targetSkewBps, uint16 maxShiftBps, uint16 maxSwapFractionBps, bool viaSignedIntent)"
)
const DEPOSITED_EVENT = parseAbiItem(
  "event Deposited(address indexed caller, address indexed receiver, uint256 amount0, uint256 amount1, uint256 shares)"
)
const WITHDRAWN_EVENT = parseAbiItem(
  "event Withdrawn(address indexed caller, address indexed receiver, uint256 shares, uint256 amount0, uint256 amount1)"
)

export async function readRecentSkewBookEvents(
  lookbackBlocks = 8_000n
): Promise<OnChainTapeItem[]> {
  try {
    const latest = await sepoliaPublicClient.getBlockNumber()
    const fromBlock = latest > lookbackBlocks ? latest - lookbackBlocks : 0n
    const addresses = unichainSepoliaDeployment.tiers.map((t) => t.hook)
    const tierByHook = new Map(
      unichainSepoliaDeployment.tiers.map((t) => [t.hook.toLowerCase(), t.key])
    )
    const weth0 = unichainSepoliaDeployment.wethIsCurrency0

    const [swaps, tunes, deposits, withdraws] = await Promise.all([
      sepoliaPublicClient.getLogs({
        address: addresses,
        event: SWAP_SKEWED_EVENT,
        fromBlock,
        toBlock: latest,
      }),
      sepoliaPublicClient.getLogs({
        address: addresses,
        event: PARAMS_TUNED_EVENT,
        fromBlock,
        toBlock: latest,
      }),
      sepoliaPublicClient.getLogs({
        address: addresses,
        event: DEPOSITED_EVENT,
        fromBlock,
        toBlock: latest,
      }),
      sepoliaPublicClient.getLogs({
        address: addresses,
        event: WITHDRAWN_EVENT,
        fromBlock,
        toBlock: latest,
      }),
    ])

    const items: OnChainTapeItem[] = []
    for (const ev of swaps) {
      const tierKey = tierByHook.get(ev.address.toLowerCase()) ?? "balanced"
      const soldWeth = ev.args.zeroForOne === weth0
      const ethAmt = Number(soldWeth ? ev.args.amountIn : ev.args.amountOut) / 1e18
      const usdcAmt = Number(soldWeth ? ev.args.amountOut : ev.args.amountIn) / 1e6
      items.push({
        id: `${ev.transactionHash}-${ev.logIndex}`,
        kind: "Swap",
        tierKey,
        blockNumber: ev.blockNumber,
        txHash: ev.transactionHash,
        spreadBps: Number(ev.args.effectiveSpreadBps),
        sigmaBps: Number(ev.args.sigmaBps),
        usedFallback: Boolean(ev.args.usedFallbackOracle),
        summary: `${soldWeth ? "Sell" : "Buy"} ${ethAmt.toFixed(3)} mWETH <-> ${usdcAmt.toFixed(2)} mUSDC (${Number(ev.args.effectiveSpreadBps) >= 0 ? "+" : ""}${ev.args.effectiveSpreadBps} bps)`,
      })
    }
    for (const ev of tunes) {
      const tierKey = tierByHook.get(ev.address.toLowerCase()) ?? "balanced"
      items.push({
        id: `${ev.transactionHash}-${ev.logIndex}`,
        kind: "Tune",
        tierKey,
        blockNumber: ev.blockNumber,
        txHash: ev.transactionHash,
        summary: `${ev.args.viaSignedIntent ? "Signed Intent" : "Curator"} tuned gamma=${(Number(ev.args.gammaBps) / 10000).toFixed(2)}, base=${ev.args.baseSpreadBps} bps`,
      })
    }
    for (const ev of deposits) {
      const tierKey = tierByHook.get(ev.address.toLowerCase()) ?? "balanced"
      const wethAmt = Number(weth0 ? ev.args.amount0 : ev.args.amount1) / 1e18
      const usdcAmt = Number(weth0 ? ev.args.amount1 : ev.args.amount0) / 1e6
      items.push({
        id: `${ev.transactionHash}-${ev.logIndex}`,
        kind: "Deposit",
        tierKey,
        blockNumber: ev.blockNumber,
        txHash: ev.transactionHash,
        summary: `LP Deposit ${wethAmt.toFixed(2)} mWETH + ${usdcAmt.toFixed(0)} mUSDC`,
      })
    }
    for (const ev of withdraws) {
      const tierKey = tierByHook.get(ev.address.toLowerCase()) ?? "balanced"
      const wethAmt = Number(weth0 ? ev.args.amount0 : ev.args.amount1) / 1e18
      const usdcAmt = Number(weth0 ? ev.args.amount1 : ev.args.amount0) / 1e6
      items.push({
        id: `${ev.transactionHash}-${ev.logIndex}`,
        kind: "Withdraw",
        tierKey,
        blockNumber: ev.blockNumber,
        txHash: ev.transactionHash,
        summary: `LP Exit ${wethAmt.toFixed(2)} mWETH + ${usdcAmt.toFixed(0)} mUSDC`,
      })
    }

    return items
      .sort((a, b) => Number(b.blockNumber - a.blockNumber))
      .slice(0, 25)
  } catch {
    return []
  }
}

export function buildTuneIntentTypedData(
  hookAddress: Address,
  params: CurveParams,
  nonce: bigint,
  deadline: bigint
) {
  return {
    domain: {
      name: "SkewBook",
      version: "1",
      chainId: unichainSepoliaDeployment.chainId,
      verifyingContract: hookAddress,
    },
    types: {
      TuneIntent: [
        { name: "params", type: "CurveParams" },
        { name: "nonce", type: "uint256" },
        { name: "deadline", type: "uint256" },
      ],
      CurveParams: [
        { name: "gammaBps", type: "uint32" },
        { name: "baseSpreadBps", type: "uint16" },
        { name: "kappaBps", type: "uint16" },
        { name: "targetSkewBps", type: "int16" },
        { name: "maxShiftBps", type: "uint16" },
        { name: "maxSwapFractionBps", type: "uint16" },
      ],
    },
    primaryType: "TuneIntent" as const,
    message: {
      params: {
        gammaBps: params.gammaBps,
        baseSpreadBps: params.baseSpreadBps,
        kappaBps: params.kappaBps,
        targetSkewBps: params.targetSkewBps,
        maxShiftBps: params.maxShiftBps,
        maxSwapFractionBps: params.maxSwapFractionBps,
      },
      nonce,
      deadline,
    },
  }
}

export function decodeSkewBookError(err: unknown): {
  errorName: string
  detail: string
} {
  if (err instanceof BaseError) {
    const revertErr = err.walk(
      (e) => e instanceof ContractFunctionRevertedError
    )
    if (revertErr instanceof ContractFunctionRevertedError) {
      if (revertErr.data?.errorName) {
        const argsStr = revertErr.data.args?.length
          ? `(${revertErr.data.args.map(String).join(", ")})`
          : "()"
        return {
          errorName: revertErr.data.errorName,
          detail: `${revertErr.data.errorName}${argsStr}`,
        }
      }
      const raw = revertErr.raw
      if (raw && raw.startsWith("0x") && raw.length >= 10) {
        try {
          const decoded = decodeErrorResult({ abi: skewBookErrors, data: raw })
          const argsStr = decoded.args?.length
            ? `(${decoded.args.map(String).join(", ")})`
            : "()"
          return {
            errorName: decoded.errorName,
            detail: `${decoded.errorName}${argsStr}`,
          }
        } catch {
          return { errorName: "Reverted", detail: raw }
        }
      }
    }
    return { errorName: err.name, detail: err.shortMessage || err.message }
  }
  if (err instanceof Error) {
    return { errorName: err.name, detail: err.message }
  }
  return { errorName: "UnknownError", detail: String(err) }
}
