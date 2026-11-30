# SkewBook 160,472-Swap Empirical Backtest Methodology

This directory replays **160,472 real ETH/USDC swap logs** recorded on Unichain mainnet (`chainId = 130`, Uniswap v4 `PoolManager` `0x1f98...0004`, pool `0x3258f4...`, fee `500` pips, tick spacing `10`) across:

1. **Volatile Selloff Week (Nov 10 – Nov 17, 2026):** `replay/data/3258f413-63592198-64196998.csv` (`76,802` swaps, blocks `63,592,198..64,196,998`).
2. **Recovery / Rally Week (Nov 21 – Nov 28, 2026):** `replay/data/3258f413-64494400-65099200.csv` (`83,670` swaps, blocks `64,494,400..65,099,200`).

## Exact Integer Parity & Zero-Lookahead Rules

- **No lookahead:** Each SkewBook quote at swap row $t$ uses the **pre-swap** oracle price `sqrtPriceX96` from row $t-1$ and the pre-swap EWMA volatility $\sigma_{t-1}$. Only after the swap resolves does `_afterSwap` observe `post_tick` and update `VolState` (`ASMath.updateVolatility`).
- **Bit-exact math port:** `replay/backtest.py` ports `ASMath.quoteSwap`, `ASMath.updateVolatility`, `ASMath.inventorySkewBps`, `TickMath`, `SqrtPriceMath`, `LiquidityAmounts`, and `Valuation` using exact integer floor/ceil multiplication (`//`, `cdiv`). `test/replay/SkewBookReplay.t.sol` checks Solidity `ASMath` equality directly against `replay/out/epochs.json` parity checkpoints.
- **Fair flow allocation & competitive router gate:** Both passive concentrated v4 LP benchmarks (`±1%`, `±5%`, `-33%/+49%`) and SkewBook tiers start with `$1,000` split 50/50 at opening price and receive an identical active-depth share `ref_liquidity / (pool_liquidity + ref_liquidity)` per swap. Crucially, to avoid synthetic free-fee assumptions, SkewBook only fills swaps where its quoted `effectiveSpreadBps <= v3_cost_bps` (where `v3_cost_bps = fee_pips / 100 + |tick_post - tick_pre| / 2`): when volatility spikes or inventory tilts heavily against a toxic flow direction, defensive quotes gracefully price out toxic flow while rebalancing opposite-side swaps receive taker discounts.

## Reproduce

```sh
./replay/reproduce.sh
```
