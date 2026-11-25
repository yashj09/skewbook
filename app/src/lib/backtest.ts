import { backtest, type StrategyKey } from "@/generated/backtest"

const MICRO_USDC = 1_000_000

export const strategyKeys: readonly StrategyKey[] = backtest.order

/** Short names and parameters as the README's headline table gives them. */
export const strategyMeta: Record<
  StrategyKey,
  { name: string; detail: string }
> = {
  wide: { name: "Wide passive", detail: "−33%/+49%, never rebalanced" },
  narrow: { name: "Narrow churn", detail: "±1%, 105 re-centres" },
  moderate: { name: "Moderate curator", detail: "±5%, 5 re-centres" },
}

function usdc(micro: number): number {
  return micro / MICRO_USDC
}

function last(values: readonly number[]): number {
  return values[values.length - 1]
}

/** Two decimals with a true minus sign; a value that rounds to zero prints as 0.00. */
export function formatUsdc(value: number): string {
  const magnitude = Math.abs(value).toFixed(2)
  return value < 0 && magnitude !== "0.00" ? `−${magnitude}` : magnitude
}

export type EpochPoint = {
  day: string
  /** NAV minus the opening 50/50 basket at the epoch's close, before any curator fee. */
  lpMinusHodl: number
  /** Cumulative curator pay under each scheme, each fee valued at the close that paid it. */
  gross5pct: number
  shareHwm: number
  charter: number
}

/** One point per 24-hour epoch, in USDC per 1,000 USDC deposited. */
export function epochSeries(key: StrategyKey): EpochPoint[] {
  const strategy = backtest[key]
  return strategy.lpMinusHodl.map((lpMinusHodl, epoch) => ({
    day: `Day ${epoch + 1}`,
    lpMinusHodl: usdc(lpMinusHodl),
    gross5pct: usdc(strategy.gross5pct.cumulative[epoch]),
    shareHwm: usdc(strategy.shareHwm.cumulative[epoch]),
    charter: usdc(strategy.charter.cumulative[epoch]),
  }))
}

export type Headline = {
  key: StrategyKey
  grossFeeIncome: number
  lpMinusHodl: number
  gross5pct: number
  shareHwm: number
  charterNet: number
  charterBeforeClawback: number
  epochsRatioFell: number
  epochs: number
}

/** The week's totals for one strategy, in USDC per 1,000 USDC deposited. */
export function headline(key: StrategyKey): Headline {
  const strategy = backtest[key]
  const grossFeeIncome: readonly number[] = strategy.grossFeeIncome
  return {
    key,
    grossFeeIncome: usdc(grossFeeIncome.reduce((sum, fee) => sum + fee, 0)),
    lpMinusHodl: usdc(last(strategy.lpMinusHodl)),
    gross5pct: usdc(last(strategy.gross5pct.cumulative)),
    shareHwm: usdc(last(strategy.shareHwm.cumulative)),
    charterNet: usdc(last(strategy.charter.cumulative)),
    charterBeforeClawback: usdc(last(strategy.charterGross.cumulative)),
    epochsRatioFell: strategy.counts.epochsRatioFell,
    epochs: strategy.lpMinusHodl.length,
  }
}

export const headlines: readonly Headline[] = strategyKeys.map(headline)
