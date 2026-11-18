# Fee-scheme backtest on a real Unichain week

This backtest replays one real week of swaps through three model vaults. It then prices what the curator would earn under three fee schemes:

- **5% of gross fees.** The curator takes 5% of the fee income, as Charm does.
- **Share-price high-water-mark (HWM) fee.** The curator takes 20% of NAV per share above its previous peak. There is no HODL benchmark.
- **Charter fee.** Charter's own `ParLite.settle` and `TrackRecordLib` compute it at the same 20%. Charter pays only on NAV per share above both the curator's high-water mark and the epoch's HODL basket.

![Cumulative curator pay under each scheme against LP minus HODL](out/fees.svg)

Data: 76,802 `Swap` events of the hookless ETH/USDC 0.05% v4 pool on Unichain, 2026-11-10 19:55 to 11-17 19:55 UTC (see [README.md](README.md)). ETH went from 2,042.56 to 1,789.71 USDC (−12.4%). Day 1 was the only day ETH closed higher. All figures are in USDC per 1,000 USDC deposited.

## Headline numbers

| Strategy | Gross fee income | LP − HODL, week | 5% of gross fees | Share-price HWM fee | Charter fee | Epochs behind their HODL basket |
|---|---|---|---|---|---|---|
| Wide passive, −33%/+49%, never rebalanced | 7.19 | −4.26 | 0.36 | 1.69 | 0.07 | 1 of 7 |
| Narrow churn, ±1%, 105 re-centres | 238.69 | −64.72 | 11.93 | 1.64 | 0.02 | 5 of 7 |
| Moderate curator, ±5%, 5 re-centres | 53.04 | −9.81 | 2.65 | 2.14 | 0.53 | 4 of 7 |

- **LP − HODL, week** is the vault's NAV minus the opening 50/50 basket at the same closing price, before any curator fee.
- The three fee columns are the cumulative curator pay, each epoch's fee valued at that epoch's close.
- **Epochs behind their HODL basket** counts the epochs where NAV closed below the basket the epoch opened with. That basket is Charter's benchmark.

## What the data shows

These findings include the ones that cut against the pitch.

1. **5% of gross fees pays the curator whatever the LPs get.** It paid in every epoch where the vault trailed its HODL basket: 1 of 1 for wide, 5 of 5 for narrow and 4 of 4 for moderate. The narrow churner collected 11.93 while its LPs ended 64.72 behind HODL. Under that scheme its LPs end 75.85 behind HODL, against 64.72 before fees.
2. **Charter never paid in an epoch where NAV trailed HODL.** The test asserts this on all 21 epochs, together with "fee ≤ 20% of the outperformance".
3. **In this week the share-price HWM paid only on day 1, for market gains.** That was the only up day. The HWM fee was 1.64 to 2.14, against 0.02 to 0.53 for Charter. After day 1, NAV per share stayed below the peak, so the HWM paid nothing more. This week does *not* show the HWM paying while LPs trail HODL. On day 1 all three vaults were ahead of HODL. What the HWM did was charge 4 to 97 times Charter's fee for gains that holding would also have made. The claim that a share-price HWM pays in a rising market while LPs trail HODL is tested here on one day only. One falling week cannot settle it.
4. **Charter also paid curators whose LPs ended the week behind HODL.** All three vaults were ahead of HODL at the day-1 close, so Charter paid each curator then (0.07, 0.02 and 0.53). All three ended the week behind HODL. Charter settles per epoch and claws nothing back. The flag `epochsCharterPaidWhileBehindWeekHodl` in `fees.json` is 0 only because day 1 was an up day.
5. **Charter withheld pay from real per-epoch outperformance in the falling market.** NAV per share stayed under the day-1 mark, so no later epoch paid. That held even where NAV beat the epoch's HODL basket: wide beat it on 6 of 7 days, moderate on 3 and narrow on 2. Twenty percent of every positive epoch would have been 0.84, 0.74 and 0.81. Charter paid 0.07, 0.02 and 0.53. In a falling market the mark binds well before the HODL hurdle does, which is hard on curators.
6. **The per-epoch HODL benchmark is not the week's HODL.** Each epoch re-bases the basket to what the vault holds at its open. Wide's per-epoch alphas sum to +3.02, but over the week it trailed HODL by 4.26. Re-basing forgives impermanent loss built up in earlier epochs. In this week the mark covered that gap. In a choppy market that ends higher, it would not.
7. **The pool is thin, so results depend on size.** A 1,000 USDC narrow vault takes 5.7% of the pool's week of fees (4,201.72 USDC on 76,801 swaps). At 100,000 USDC it would take 84%, which makes "the vault doesn't move the price" untenable. The headline therefore uses 1,000 USDC (see [Size](#size)).

## Method

`backtest.py` treats the vault as a concentrated position added on top of the recorded pool. It keeps assets in raw token units and computes them with integer ports of v4's `TickMath`, `SqrtPriceMath` and `LiquidityAmounts` and of Charter's `Valuation`. The Foundry test recomputes every NAV, HODL value and fee value from the emitted holdings with Charter's own `Valuation`, and asserts each one equals the Python value to the wei.

- **Start.** Capital is split 50/50 by value at the first swap's post-swap price. That basket is the week's HODL and epoch 0's HODL basket. The first deploy is a re-centre: it swaps to the range's ratio and pays the pool fee.
- **Fees per swap.** The fee is |input| × `fee` / 10⁶, with input the side the swapper paid in. The vault earns the fee × L_vault / (L_pool + L_vault) on the part of the price path inside its range. Earned fees accrue in X128 fixed point, as v4's fee growth does, and are floored only when collected. L_pool is the event's `liquidity`, which is the active liquidity *after* the swap. The model treats it as constant along the path. A swap that ends partly outside the range is pro-rated by the overlap in √P when token1 is the input, or in 1/√P when token0 is. That is exact for constant liquidity. The pre-swap price is the previous event's post-swap price. That is exact in v4, because only swaps move the price.
- **Re-centre.** The vault removes all liquidity and collects its fees. It swaps to the token ratio the new range needs at the pool price, which is close to 50/50 for these symmetric ranges, and pays 0.05% on the input. Then it adds the most liquidity the balances allow, rounding as the pool rounds, and keeps the rest idle. Ranges are centred on the swap's tick rounded to the tick spacing of 10.
- **Strategies.**
  - *Wide*: ±4,000 ticks, never re-centred. It stayed in range all week.
  - *Narrow*: ±100 ticks, re-centred on the first swap that ends outside the range.
  - *Moderate*: ±490 ticks, at most one re-centre per epoch. The vault re-centres on the first swap that leaves the range. After that it waits out of range until the next epoch. The first deploy does not count against the budget.
- **Epochs.** There are seven 24-hour epochs from the window start. An epoch closes at the pool price after its last swap, which stands in for the oracle. At close, the vault collects its position's fees into idle balances, as `Charter._settleEpoch` does. The next epoch's basket is the vault's holdings at that same price, as in `Charter._openEpoch`.
- **Fee schemes** (`test/replay/ReplayFees.t.sol`).
  - Supply starts at `ShareMath.seedShares` of the opening basket.
  - *Charter*: `ParLite.settle` runs with the epoch's basket, fees and supply. `TrackRecordLib.open` and `append` keep the mark. `perfFeeBps` is 2000, as in `CharterFixture`.
  - *5% of gross*: 5% of `Valuation.quote(fees0, fees1, close)`.
  - *Share-price HWM*: 20% of NAV per share above the mark. The mark starts at the opening NAV per share and moves to post-fee NAV per share on a payout, the same rule Charter's mark follows.
  - Each scheme pays in shares worth its fee, sized as `ParLite.settle` sizes them. NAV is therefore identical across schemes, and only ownership differs. `fees.json` also gives each scheme's `lpNetMinusHodl`: the LPs' own shares minus HODL.

## Assumptions and their bias

| Assumption | Direction of bias |
|---|---|
| The vault's liquidity does not change the price path, arbitrage flow or other LPs' positions. | Small at 1,000 USDC (at most about 6% of active liquidity, for narrow). It grows with size; see [Size](#size). |
| L_pool is the post-swap active liquidity, constant across the swap. | Unsigned noise on swaps that cross ticks. |
| The protocol fee is zero; the LP fee is the event's `fee` (500). | If a protocol fee were on, every vault's fee income would be overstated. |
| Re-centres trade at the pool price with no price impact, gas, MEV or delay. | Flatters narrow most (105 re-centres; it still pays 24.32 in swap fees) and moderate less. Wide is unaffected. |
| The vault re-centres at the price of the swap that pushed it out. | Flatters churn: a real keeper acts later, usually at a worse price. |
| Collected fees sit idle until the next re-centre and are never compounded into liquidity. | Understates fee income slightly, mostly for wide, which never re-centres. |
| The pool price at close stands in for the oracle. | Neutral between schemes: NAV, HODL and fees all use the same price. |
| Epoch 0 opens at the first swap's post-price (54 s into the window). That swap's fee is excluded. | Negligible. |
| Fees are paid as minted shares, not skimmed from fee tokens (Charm skims). | Equal value to LPs when paid. Later compounding differs at the second order. |
| Cumulative pay is the nominal sum of each epoch's fee at its close. Fee shares are not re-marked. | Overstates what fee shares paid early in a falling week are worth at the end. That inflates every scheme that paid on day 1, which is all three. |
| One week, one pool, one direction (ETH −12.4%, one up day). | The result for rising markets is unmeasured, beyond day 1. |

## Size

The table below runs the same week at other starting capitals (`backtest.py --capital N`). All figures are per 1,000 USDC deposited.

| Capital (USDC) | Wide fees | Wide LP − HODL | Narrow fees | Narrow share of pool fees | Narrow LP − HODL | Moderate fees | Moderate LP − HODL |
|---|---|---|---|---|---|---|---|
| 100 | 7.20 | −4.24 | 253.49 | 0.6% | −52.37 | 53.68 | −9.21 |
| **1,000** | **7.19** | **−4.26** | **238.69** | **5.7%** | **−64.72** | **53.04** | **−9.81** |
| 10,000 | 7.08 | −4.36 | 153.16 | 36% | −135.74 | 47.48 | −15.12 |
| 100,000 | 6.14 | −5.29 | 35.15 | 84% | −233.01 | 23.35 | −38.12 |

Between 100 and 1,000 USDC, fee income per unit of capital barely changes for wide and moderate, so 1,000 USDC is still in the "small LP" regime. Narrow already loses about 6% of its per-unit fees at 1,000 USDC to its own liquidity. Above that size, each vault competes with itself for the same fees. The direction of every finding holds at every size: wide stays close to HODL, narrow loses the most, and every vault ends the week behind HODL.

## Sanity checks

- **Price path.** The first and last swap prices are 2,042.56 and 1,789.71 USDC. The week's HODL is 1,000 × (0.5 × 1,789.71 / 2,042.56 + 0.5) = 938.10, which matches `hodlWeek` in `fees.json`.
- **Wide against closed form.** A ±4,000-tick position opened at 2,042.56 and marked at 1,789.71 loses 1.20% to HODL (11.28 on 938.10). The replay's fees add 7.19, so the closed form predicts −4.09. The replay gives −4.26. The 0.17 gap comes from three sources: fees taken in ETH lose value as ETH falls, collected fees sit idle, and the first deploy paid a swap fee.
- **Port.** For all 21 epochs, the Foundry test asserts that `Valuation.nav`, the HODL value and the fee value equal the Python numbers exactly. The Python `TickMath` port reproduces the event `tick` for all 76,802 swaps.

## Reproduce

Run these commands from the repo root. You need Python 3.9 or later with the standard library only, and Foundry.

```sh
python3 -I replay/backtest.py                  # writes replay/out/epochs.json and epochs.csv
forge test --match-path 'test/replay/*'        # reads epochs.json, writes replay/out/fees.json
python3 -I replay/chart.py                     # writes replay/out/fees.svg
```

`replay/reproduce.sh` runs all three commands and prints the SHA-256 of each output. Two clean runs, with `cache/`, `out/` and `replay/out/` deleted in between, gave the same hashes:

```
751b74842360a93bf7ff961dfda66adfde92f1a68e6695a9b664cf2cfca8bc65  replay/out/epochs.json
440006a622bc1a2f75b4c8060f75b4bd02ea36bf8d865421a53ec91c493908b3  replay/out/epochs.csv
b3f0b459b284d09207e32445ccf131a06a61e107bf4b82ef18126fcaed74d207  replay/out/fees.json
f34ee51f41a4d62bbb3afd3d60f683f144b43536a69da90a0076fac9fdc9b374  replay/out/fees.svg
```

`foundry.toml` grants `read-write` on `replay/out/` so the test can read `epochs.json` and write `fees.json`. `backtest.py` checks the CSV against the SHA-256 in its `.meta.json` before it runs.

## Files

| File | What it is |
|---|---|
| `replay/backtest.py` | The vault model; writes `out/epochs.json` and `out/epochs.csv` |
| `test/replay/ReplayFees.t.sol` | Runs the epochs through `ParLite.settle`, `TrackRecordLib` and the two baselines; writes `out/fees.json` |
| `replay/chart.py` | Renders `out/fees.svg` |
| `replay/out/epochs.json` | Per strategy and epoch: prices, HODL basket, holdings at close, fees, NAV, HODL value, re-centres and pool fees |
| `replay/out/fees.json` | Per strategy: each scheme's fee per epoch and cumulative, supply after each epoch, LP-net minus HODL, Charter's alpha and mark, and the trailing-epoch counts |
