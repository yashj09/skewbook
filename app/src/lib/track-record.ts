import { formatUnits, type Address } from "viem"

export type EpochRecordTuple = {
  readonly fees: bigint
  readonly navEnd: bigint
  readonly hodlEnd: bigint
  readonly alpha: bigint
  readonly ratioChange: bigint
  readonly drawdown: number
  readonly feePaid: bigint
}

export type EscrowTrancheTuple = {
  readonly curator: Address
  readonly epoch: number
  readonly vestsAt: number
  readonly shares: bigint
  readonly m0: bigint
  readonly m1: bigint
}

export type TenureTuple = {
  readonly basket: {
    readonly amount0: bigint
    readonly amount1: bigint
    readonly shares: bigint
  }
  readonly relativeHighWaterMark: bigint
  readonly ratioAtOpen: bigint
}

export type PayTermsTuple = {
  readonly perfFeeBps: number
  readonly aumCapBase: bigint
  readonly aumCapStep: bigint
  readonly vestEpochs: number
  readonly settlementGrace: number
}

export type EpochEscrowStatus =
  | { readonly kind: "none" }
  | { readonly kind: "escrowed"; readonly vestsAt: number; readonly shares: bigint }
  | { readonly kind: "cleared" }
  | { readonly kind: "unknown" }

export type TrackRecordRow = {
  readonly epochIndex: number
  readonly label: string
  readonly fees: bigint
  readonly navEnd: bigint
  readonly hodlEnd: bigint
  readonly alpha: bigint
  readonly alphaNumber: number
  readonly ratioChange: bigint
  readonly ratioDeltaBps: number
  readonly drawdownBps: number
  readonly feePaid: bigint
  readonly escrow: EpochEscrowStatus
}

export type TrackRecordSummary = {
  readonly curator: Address
  readonly currentEpochIndex: number
  readonly aumCap: bigint
  readonly positiveEpochs: number
  readonly settledCount: number
  readonly totalFees: bigint
  readonly cumulativeAlpha: bigint
  readonly relativeHighWaterMark: bigint
  readonly ratioAtOpen: bigint
  readonly escrowedShares: bigint
  readonly nextVestEpoch: number | null
  readonly activeEscrow: readonly EscrowTrancheTuple[]
  readonly rows: readonly TrackRecordRow[]
}

export const ZERO = BigInt(0)
export const WAD = BigInt("1000000000000000000")

const DEFAULT_DECIMALS = 18
const WAD_DECIMALS = 18
const BPS_WAD_DECIMALS = 14
const MINUS = "\u2212"

/** Convert a fixed-point bigint to a JavaScript number without overflowing Number cleanly. */
export function fixedToNumber(value: bigint, decimals = DEFAULT_DECIMALS): number {
  const num = Number(formatUnits(value, decimals))
  return Number.isFinite(num) ? num : 0
}

function formatMagnitude(abs: number, minDigits: number, maxDigits: number): string {
  return new Intl.NumberFormat("en-US", {
    minimumFractionDigits: minDigits,
    maximumFractionDigits: maxDigits,
  }).format(abs)
}

function fractionDigitsFor(abs: number, minDigits = 2, smallMaxDigits = 4): number {
  return abs > 0 && abs < 1 ? smallMaxDigits : minDigits
}

/** Format an unsigned token amount, switching to higher precision below 1 unit. */
export function formatTokenAmount(
  value: bigint,
  decimals = DEFAULT_DECIMALS,
  minDigits = 2,
  smallMaxDigits = 4
): string {
  const num = fixedToNumber(value, decimals)
  const abs = Math.abs(num)
  const digits = fractionDigitsFor(abs, minDigits, smallMaxDigits)
  return formatMagnitude(abs, minDigits, digits)
}

/** Format a signed token amount without a negative sign when rounding collapses to zero. */
export function formatSignedTokenAmount(
  value: bigint,
  decimals = DEFAULT_DECIMALS,
  minDigits = 2,
  smallMaxDigits = 4
): string {
  const num = fixedToNumber(value, decimals)
  const abs = Math.abs(num)
  const digits = fractionDigitsFor(abs, minDigits, smallMaxDigits)
  const text = formatMagnitude(abs, minDigits, digits)
  if (Number(text.replace(/,/g, "")) === 0) return text
  return num > 0 ? `+${text}` : `${MINUS}${text}`
}

/** Format a 1e18 WAD relative ratio (e.g. 1.000849e18 -> "1.0008×"). */
export function formatWadRatio(wad: bigint, fractionDigits = 4): string {
  const num = fixedToNumber(wad, WAD_DECIMALS)
  const safe = Math.abs(num) < 10 ** -(fractionDigits + 1) ? 0 : num
  return `${formatMagnitude(safe, fractionDigits, fractionDigits)}\u00d7`
}

/** Convert an epoch's WAD ratio change into basis points. */
export function ratioChangeToBps(ratioChangeWad: bigint): number {
  return fixedToNumber(ratioChangeWad, BPS_WAD_DECIMALS)
}

/** Format basis points with optional sign, suppressing signed zeros after rounding. */
export function formatBps(bps: number, signed = true, fractionDigits = 1): string {
  const abs = Math.abs(bps)
  const text = formatMagnitude(abs, fractionDigits, fractionDigits)
  if (Number(text.replace(/,/g, "")) === 0) return `${text} bps`
  if (!signed) return `${text} bps`
  return bps > 0 ? `+${text} bps` : `${MINUS}${text} bps`
}

/** Shorten an EVM address for compact display while retaining checksummed ends. */
export function shortAddress(address: string): string {
  if (address.length <= 12) return address
  return `${address.slice(0, 6)}\u2026${address.slice(-4)}`
}

/**
 * Derive earned positive epochs from live AUM cap progression when step > 0, falling
 * back to counting positive ratioChange epochs when AUM cap progression is fixed (step == 0).
 */
export function computePositiveEpochs(
  aumCap: bigint,
  pay: PayTermsTuple | undefined,
  records: readonly EpochRecordTuple[]
): number {
  if (pay && pay.aumCapStep > ZERO && aumCap >= pay.aumCapBase) {
    return Number((aumCap - pay.aumCapBase) / pay.aumCapStep)
  }
  return records.filter((record) => record.ratioChange > ZERO).length
}

/** Build structured dashboard metrics and per-epoch rows from Charter view outputs. */
export function buildTrackRecordSummary(params: {
  curator: Address
  currentEpochIndex: number
  aumCap: bigint
  pay?: PayTermsTuple
  tenure?: TenureTuple
  escrow: readonly EscrowTrancheTuple[]
  records: readonly EpochRecordTuple[]
  decimals?: number
}): TrackRecordSummary {
  const {
    curator,
    currentEpochIndex,
    aumCap,
    pay,
    tenure,
    escrow,
    records,
    decimals = DEFAULT_DECIMALS,
  } = params

  const normalizedCurator = curator.toLowerCase()
  const curatorEscrow = [...escrow]
    .filter((tranche) => tranche.curator.toLowerCase() === normalizedCurator)
    .sort((a, b) => a.epoch - b.epoch)

  const escrowedShares = curatorEscrow.reduce(
    (sum, tranche) => sum + tranche.shares,
    ZERO
  )
  const nextVestEpoch =
    curatorEscrow.length > 0
      ? Math.min(...curatorEscrow.map((tranche) => tranche.vestsAt))
      : null

  // Single-curator vaults map TrackRecord index 1:1 to global Charter epoch index.
  const canMapEpochsDirectly = currentEpochIndex === records.length
  const escrowByEpoch = new Map<number, EscrowTrancheTuple>()
  if (canMapEpochsDirectly) {
    for (const tranche of curatorEscrow) {
      escrowByEpoch.set(tranche.epoch, tranche)
    }
  }

  let totalFees = ZERO
  const rows: TrackRecordRow[] = records.map((record, index) => {
    totalFees += record.fees
    let status: EpochEscrowStatus
    if (record.feePaid === ZERO) {
      status = { kind: "none" }
    } else if (canMapEpochsDirectly) {
      const live = escrowByEpoch.get(index)
      status = live
        ? { kind: "escrowed", vestsAt: live.vestsAt, shares: live.shares }
        : { kind: "cleared" }
    } else {
      status = { kind: "unknown" }
    }

    return {
      epochIndex: index,
      label: `Ep ${index}`,
      fees: record.fees,
      navEnd: record.navEnd,
      hodlEnd: record.hodlEnd,
      alpha: record.alpha,
      alphaNumber: fixedToNumber(record.alpha, decimals),
      ratioChange: record.ratioChange,
      ratioDeltaBps: ratioChangeToBps(record.ratioChange),
      drawdownBps: record.drawdown,
      feePaid: record.feePaid,
      escrow: status,
    }
  })

  const cumulativeAlpha =
    records.length > 0 ? records[records.length - 1]!.alpha : ZERO

  return {
    curator,
    currentEpochIndex,
    aumCap,
    positiveEpochs: computePositiveEpochs(aumCap, pay, records),
    settledCount: records.length,
    totalFees,
    cumulativeAlpha,
    relativeHighWaterMark: tenure?.relativeHighWaterMark ?? WAD,
    ratioAtOpen: tenure?.ratioAtOpen ?? WAD,
    escrowedShares,
    nextVestEpoch,
    activeEscrow: curatorEscrow,
    rows,
  }
}
