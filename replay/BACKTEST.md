# Fee-scheme backtest on two real Unichain weeks

This backtest replays one real week of swaps through three model vaults. It then prices what the curator would earn under four fee schemes:

- **5% of gross fees.** The curator takes 5% of the fee income, as Charm does.
- **Share-price high-water-mark (HWM) fee.** The curator takes 20% of NAV per share above its previous peak. There is no HODL benchmark.
- **Charter fee, net of clawback.** Charter's own `ParLite.settle` and `TrackRecordLib` compute it at the same 20%. Charter pays only on new highs of NAV relative to the HODL basket the curator's tenure began with. Each fee is held in escrow for 7 epochs, and the part whose gain the vault gives back in that time is burned. Here one curator runs the whole week, so the basket is the week's opening 50/50 basket.
- **Charter fee before clawback.** The same relative mark with nothing held back: every fee is the curator's when it is paid. This is the Charter fee before the escrow, and it reproduces the Charter series of the previous run (14cb3e3) to the unit.

`fees.json` also keeps the per-epoch settlement Charter used before the relative mark (commit 7dd456f), as `charterPerEpoch`.

![Cumulative curator pay under each scheme against LP minus HODL](out/fees.svg)

Period 1 (falling week): 76,802 `Swap` events of the hookless ETH/USDC 0.05% v4 pool on Unichain, 2026-11-10 19:55 to 11-17 19:55 UTC (see [README.md](README.md)). ETH went from 2,042.56 to 1,789.71 USDC (−12.4%). Day 1 was the only day ETH closed higher. Period 2 (rising week): 83,670 `Swap` events of the same pool, 2026-11-21 06:32 to 11-28 06:32 UTC, where ETH rose from 1,568.33 to 1,657.94 USDC (+5.7%). All figures are in USDC per 1,000 USDC deposited.

## Headline numbers

| Strategy | Gross fee income | LP − HODL, week | 5% of gross fees | Share-price HWM fee | Charter, net of clawback | Charter before clawback | Epochs the ratio fell |
|---|---|---|---|---|---|---|---|
| Wide passive, −33%/+49%, never rebalanced | 7.19 | −4.26 | 0.36 | 1.69 | 0.00 | 0.21 | 3 of 7 |
| Narrow churn, ±1%, 105 re-centres | 238.69 | −64.72 | 11.93 | 1.64 | 0.00 | 0.02 | 4 of 7 |
| Moderate curator, ±5%, 5 re-centres | 53.04 | −9.81 | 2.65 | 2.14 | 0.00 | 1.58 | 4 of 7 |

- **LP − HODL, week** is the vault's NAV minus the opening 50/50 basket at the same closing price, before any curator fee.
- The fee columns are cumulative curator pay, each fee valued at the close of the epoch that paid it. **Net of clawback** scales each fee by the share of its escrowed shares that survived to the end of the week, released or still held. Nothing was still held at the end of this week.
- **The ratio** is NAV per share over the week's basket per share, Charter's benchmark. **Epochs the ratio fell** counts the epochs in which the vault lost ground on holding.

What the LPs keep over HODL after each scheme's fee, at the week's end:

| Strategy | Charter, net of clawback | Charter before clawback | Old per-epoch Charter | 5% of gross fees | Share-price HWM fee |
|---|---|---|---|---|---|
| Wide | −4.26 | −4.45 | −4.32 | −4.61 | −5.82 |
| Narrow | −64.72 | −64.74 | −64.74 | −75.85 | −66.14 |
| Moderate | −9.81 | −11.28 | −10.30 | −12.38 | −11.78 |

Net of clawback, the LPs end exactly at LP − HODL: they paid no fee for the week.

## The three faults

The first run of this backtest found three faults in the old per-epoch Charter fee. The relative high-water mark fixed two of them and made the third worse. The escrow and clawback are the fix for the third.

| Fault in the old Charter fee | Fixed? | Evidence in this week |
|---|---|---|
| Re-basing the basket each epoch forgave earlier losses. | Yes, by the relative mark | Losses carry forward. Every vault ends below parity and must re-earn 4.26 (wide), 64.72 (narrow) or 9.81 (moderate) on HODL before its next fee. |
| The share-price mark withheld pay for beating HODL in a falling market. | Yes, by the relative mark | Day 2 was a down day. Wide and moderate gained on HODL, and Charter paid them 0.14 and 1.06. The old fee paid nothing. |
| It paid curators whose LPs ended the week behind HODL. | Yes in this week, by the clawback, at a term of 3 epochs or more | Every Charter fee was paid at a ratio peak on day 1 or 2. Every vault fell below parity by day 4, and by then the clawback had burned every fee: 0.21 (wide), 0.02 (narrow), 1.58 (moderate). None had vested. With a 1-epoch term the curator keeps 0.16 (wide) and 0.84 (moderate); with 2 epochs, 0.07 and 0.53. See [Vesting term](#vesting-term). |

## What the data shows

These findings include the ones that cut against the pitch.

1. **5% of gross fees pays the curator whatever the LPs get.** It paid in every epoch where the vault closed behind the week's HODL: 4 of 4 for wide, 6 of 6 for narrow and 4 of 4 for moderate. The narrow churner collected 11.93 while its LPs ended 64.72 behind HODL. Under that scheme its LPs end 75.85 behind HODL, against 64.72 before fees.
2. **Charter never paid in an epoch where the vault was behind the week's HODL or where its ratio fell.** That is 0 of 14 and 0 of 11 epochs across the three strategies. On all 21 epochs, the test asserts four things, with and without the escrow: no fee at or below the mark the epoch closed against, no fee behind the week's HODL, a fee of at most 20% of alpha, and never a burn and a mint in the same settlement.
3. **The relative mark pays for beating HODL in a falling market.** On day 2, ETH fell and the week's basket went from 1,008.10 to 993.06. NAV per share fell for every vault. Wide's ratio still rose from 1.00035 to 1.00100, and moderate's from 1.0026 to 1.0074. Charter paid 0.14 and 1.06 on that gain. The old fee paid nothing, because NAV per share was below its day-1 mark.
4. **The clawback followed the give-back day by day.** Wide's ratio fell on day 3 from 1.00100 to 1.00057, below its mark. That gave back part of the day-2 gain, and the clawback burned 0.06 of the 0.14 fee, 40% of it. On day 4 the ratio fell to 0.9954, below parity, and the rest went: 0.16, both tranches. Moderate's day-3 fall from 1.0074 to 1.0026 burned 0.74 of the 1.06 day-2 fee (70%), and day 4 at 0.9991 burned the remaining 0.84. Narrow's ratio fell below parity on day 2, which burned its 0.02 day-1 fee. Each burn lowered the mark to the ratio it left, so the curator is not asked to re-earn a gain whose fee is gone. After day 4 every mark is back at parity.
5. **Fault 1 is fixed in this week, but only because the reversal came inside the term.** Every fee in the falling week was paid on day 1 or 2, at a peak of the ratio, and every vault was below parity two days later. A 7-epoch term held every fee through that. A gain that holds for the whole term and is given back afterwards is not clawed back. (See the [rising week](#second-period-rising-week-nov-2128-2026) below for an example where a day-7 payout remains in escrow at week's end.)
6. **The clawback returns the fee; it does not make the LPs whole.** All three vaults lost to HODL: 4.26, 64.72 and 9.81. The clawback only means the LPs paid nothing on top of that. Without it, moderate's LPs would end 11.28 behind HODL, after paying 1.58 for a gain they did not keep.
7. **Charter now pays less than either baseline for every strategy.** Net of clawback it paid nothing, against 0.36, 11.93 and 2.65 for 5% of gross and 1.69, 1.64 and 2.14 for the share-price HWM. Before the clawback it paid 0.21, 0.02 and 1.58.
8. **In the falling week the share-price HWM paid only on day 1, for market gains.** That was the only up day. After day 1, NAV per share stayed below the peak, so the HWM paid nothing more. That single week did not test whether a share-price HWM pays while LPs trail HODL. The rising week below tests that claim directly and finds 6 behind-HODL epochs where the HWM paid (turning wide passive's +4.39 gain vs HODL into −5.88 net).
9. **The pool is thin, so results depend on size.** A 1,000 USDC narrow vault takes 5.7% of the pool's week of fees (4,201.72 USDC on 76,801 swaps). At 100,000 USDC it would take 84%, which makes "the vault doesn't move the price" untenable. The headline therefore uses 1,000 USDC (see [Size](#size)).

## Vesting term

The same week under four escrow terms, from `charterNetByVestEpochs` in `fees.json`. Each cell is what the curator keeps at the week's end, released or still in escrow, out of what Charter paid (0.21 wide, 0.02 narrow, 1.58 moderate), at each fee's payment close.

| Term (epochs) | Wide | Narrow | Moderate | What happened |
|---|---|---|---|---|
| 1 | 0.16 | 0.00 | 0.84 | The day-1 fee vests at day 2, before the reversal. The day-2 fee is partly clawed back on day 3, then vests. |
| 2 | 0.07 | 0.00 | 0.53 | The day-1 fee vests at day 3, when day 3's fall reaches only the day-2 fee. |
| 3 | 0.00 | 0.00 | 0.00 | Day 4's fall below parity reaches both fees before either vests. |
| 7 (headline) | 0.00 | 0.00 | 0.00 | As for 3. Nothing vests inside the week. |

Narrow's only fee was clawed back at the first settlement after it, so every term burns it. With a 1-epoch term the clawback still runs at the settlement that releases a fee, before the release.

## Method

`backtest.py` treats the vault as a concentrated position added on top of the recorded pool. It keeps assets in raw token units and computes them with integer ports of v4's `TickMath`, `SqrtPriceMath` and `LiquidityAmounts` and of Charter's `Valuation`. The Foundry test recomputes every NAV, HODL value and fee value from the emitted holdings with Charter's own `Valuation`, and asserts each one equals the Python value to the wei.

- **Start.** Capital is split 50/50 by value at the first swap's post-swap price. That basket is the week's HODL and epoch 0's HODL basket. The first deploy is a re-centre: it swaps to the range's ratio and pays the pool fee.
- **Fees per swap.** The fee is |input| × `fee` / 10⁶, with input the side the swapper paid in. The vault earns the fee × L_vault / (L_pool + L_vault) on the part of the price path inside its range. Earned fees accrue in X128 fixed point, as v4's fee growth does, and are floored only when collected. L_pool is the event's `liquidity`, which is the active liquidity *after* the swap. The model treats it as constant along the path. A swap that ends partly outside the range is pro-rated by the overlap in √P when token1 is the input, or in 1/√P when token0 is. That is exact for constant liquidity. The pre-swap price is the previous event's post-swap price. That is exact in v4, because only swaps move the price.
- **Re-centre.** The vault removes all liquidity and collects its fees. It swaps to the token ratio the new range needs at the pool price, which is close to 50/50 for these symmetric ranges, and pays 0.05% on the input. Then it adds the most liquidity the balances allow, rounding as the pool rounds, and keeps the rest idle. Ranges are centred on the swap's tick rounded to the tick spacing of 10.
- **Strategies.**
  - *Wide*: ±4,000 ticks, never re-centred. It stayed in range all week.
  - *Narrow*: ±100 ticks, re-centred on the first swap that ends outside the range.
  - *Moderate*: ±490 ticks, at most one re-centre per epoch. The vault re-centres on the first swap that leaves the range. After that it waits out of range until the next epoch. The first deploy does not count against the budget.
- **Epochs.** There are seven 24-hour epochs from the window start. An epoch closes at the pool price after its last swap, which stands in for the oracle. At close, the vault collects its position's fees into idle balances, as `Charter._settleEpoch` does. `epochs.json` also records each epoch's opening basket: the vault's holdings at the previous close's price. Only the old per-epoch Charter fee uses it.
- **Fee schemes** (`test/replay/ReplayFees.t.sol`).
  - Supply starts at `ShareMath.seedShares` of the opening basket.
  - *Charter, net of clawback*: `TrackRecordLib.begin` starts one tenure at epoch 0 on the opening basket over the seed supply, with the mark at 1. Each epoch, `ParLite.settle` runs with that tenure, the escrow, the epoch's fees, the epoch's index and the supply, and `TrackRecordLib.append` keeps the mark, the opening ratio and the live tranches. The supply grows by each fee's shares and shrinks by each burn. `perfFeeBps` is 2000 and `vestEpochs` 7, as in `CharterFixture` and the deploy script. The value net of clawback at a close is, for each fee paid so far, its value at its own payment close times the fraction of its shares that are not burned.
  - *Charter before clawback*: the same `ParLite.settle` and the same mark, run with an empty escrow every epoch, so every fee is the curator's when it is paid and nothing is burned. This is Charter's fee before the escrow; it equals the Charter series of the previous run, at 14cb3e3, to the unit.
  - *Vesting term*: the escrowed scheme again for each of the terms 1, 2, 3 and 7, on fresh tenures.
  - *Old per-epoch Charter* (`charterPerEpoch`, in the LP table only): the old `ParLite.settle` restated in the test, with its roundings. Each epoch's basket is the vault's holdings at its open, and the hurdle is the higher of that basket per share and a share-price mark. The mark starts at the opening NAV per share and moves to post-fee NAV per share on a payout. Its fee series equals the Charter series of the previous run, at 7dd456f, to the unit.
  - *5% of gross*: 5% of `Valuation.quote(fees0, fees1, close)`.
  - *Share-price HWM*: 20% of NAV per share above the mark. The mark starts at the opening NAV per share and moves to post-fee NAV per share on a payout, the rule the old Charter mark followed.
  - Each scheme pays in shares worth its fee, sized as `ParLite.settle` sizes them. A clawback burns shares and moves no assets. NAV is therefore identical across schemes, and only ownership differs. `fees.json` also gives each scheme's `lpNetMinusHodl`: the LPs' own shares minus HODL.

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
| Cumulative pay is the nominal sum of each epoch's fee at its close. Fee shares are not re-marked. Net of clawback scales each fee by the share of its shares that survive. | Overstates what fee shares paid early in a falling week are worth at the end. That inflates every scheme that paid on days 1 and 2, except Charter net of clawback, which kept nothing. |
| Fee shares still in escrow at the week's end count as kept. | None were left at the end of this week under any term, so it moves no number here. In general it flatters the curator: a fee still in escrow can still be burned. |
| No LP joins or leaves during the week. | A clawback refunds whoever holds shares when it lands, so with flows it would not return the fee to exactly the LPs who paid it. The LP-net figures assume the same LPs all week. |
| One curator runs each vault all week, so Charter has one tenure and one basket. | A curator change would start a new tenure at parity and drop the earlier tenure's loss. The replay does not exercise that. |
| Two weeks, one pool (−12.4% falling and +5.7% rising). | Both weeks test opposing directions over 7 days each. Longer multi-week rallies where a curator's edge holds past 7 days are unmeasured; in a sustained outperformance, a 7-epoch term defers vesting until day 8. |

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
- **Port.** For all 21 epochs, the Foundry test asserts that `Valuation.nav`, each epoch's basket value and the fee value equal the Python numbers exactly. It also asserts that Charter's `hodlEnd` is the week's basket scaled to the supply. The Python `TickMath` port reproduces the event `tick` for all 76,802 swaps.
- **Old schemes.** The restated old Charter fee, the two baselines and the vault's NAV series match the `fees.json` committed at 7dd456f to the unit. Charter before clawback matches the Charter series committed at 14cb3e3 to the unit: fees, cumulative pay, supply, LP net and final mark.
- **Clawback bookkeeping.** At every close, each Charter fee paid so far is held, released or clawed back, and the three add up to what was paid. The test asserts the escrow never holds more than `ParLite.MAX_VEST_EPOCHS` tranches.

## Second period: rising week (Nov 21–28, 2026)

Replaying the second week (83,670 swaps, 2026-11-21 06:32 to 11-28 06:32 UTC; ETH `1,568.33 -> 1,657.94 USDC`, +5.7%, peaking at 1,734.27 on day 6) tests the rising-market half of the design:

![Cumulative curator pay under each scheme against LP minus HODL — rising week](out/rising/fees.svg)

| Strategy | Gross fee income | LP − HODL, week | 5% of gross | Share-price HWM | Charter, net of clawback | Charter, before clawback | Epochs ratio fell |
|---|---|---|---|---|---|---|---|
| Wide passive, −33%/+49%, 0 re-centres | 6.61 | +4.39 | 0.33 | 10.33 | 0.88 | 0.88 | 4 of 7 |
| Narrow churn, ±1%, 86 re-centres | 217.83 | −46.72 | 10.89 | 1.22 | 0.00 | 0.00 | 5 of 7 |
| Moderate curator, ±5%, 6 re-centres | 43.70 | −49.60 | 2.19 | 7.02 | 0.00 | 0.00 | 5 of 7 |

- **Share-price HWM over-charges in a rising market even when LPs lag HODL.** On wide passive, ETH's surge on days 1–2 and day 6 let the share-price HWM collect 5.44, 3.43, and 1.46 (`10.33` total) across 3 behind-HODL epochs, leaving LPs `−5.88` net vs HODL despite `+4.39` pre-fee outperformance. On narrow and moderate, re-centring into the rally lost 46.72 and 49.60 against HODL; share-price HWM still charged `1.22` (1 behind-HODL epoch) and `7.02` (2 behind-HODL epochs), pushing moderate LPs to `−56.28` vs HODL.
- **Charter paid 0 in every lagging strategy and traced wide passive's relative edge.** Wide earned `0.42` on day 4's pullback (`ratio 1.00204`), burned `0.11` on day 5 and the remaining `0.31` on day 6 as ETH rallied (`ratio 0.99851`), then earned `0.88` on day 7 when ETH returned to `1,657.94` (`ratio 1.00427`, net LP − HODL `+3.51`, held in escrow at day 7). Because early over-payments on days 5–6 were clawed back before day 7, both net and gross settle at `0.88` across 1, 2, 3, and 7-epoch terms.
- **Combined across both weeks (160,472 swaps, 42 vault-epochs):** Charter paid in **0 of 32** epochs behind week HODL and **0 of 25** epochs where the ratio fell; the share-price HWM paid in **6 of 32** behind-HODL epochs and **5 of 25** ratio-fell epochs.

## Reproduce

Run these commands from the repo root. You need Python 3.9 or later with the standard library only, and Foundry.

```sh
python3 -I replay/backtest.py                                                        # falling week -> replay/out/
python3 -I replay/backtest.py --data replay/data/3258f413-64494400-65099200.csv --out replay/out/rising
forge test --match-path 'test/replay/*'                                              # reads both epochs.json, writes fees.json
python3 -I replay/chart.py                                                           # falling week SVG -> replay/out/fees.svg
python3 -I replay/chart.py --out replay/out/rising                                   # rising week SVG  -> replay/out/rising/fees.svg
```

`replay/reproduce.sh` runs both periods end to end and prints the SHA-256 of every generated output:

```
751b74842360a93bf7ff961dfda66adfde92f1a68e6695a9b664cf2cfca8bc65  replay/out/epochs.json
440006a622bc1a2f75b4c8060f75b4bd02ea36bf8d865421a53ec91c493908b3  replay/out/epochs.csv
0b6cdd32724572cebdb4a69e00257ea08df206df56f70f96df7c835d5d83898e  replay/out/fees.json
22c4c5fb70f224a3f1d04a5cc3d5c28d35fb1a1b21edace392e06baab11f2e66  replay/out/fees.svg
5cce7803f09c5a1c761bc0b1ff65ed6d7ffbb74dea33777b630c40fd6068970c  replay/out/rising/epochs.json
a1857a1360f1708984ad25b4273274ce8d274b7e52726584da28f31894e3b9f4  replay/out/rising/epochs.csv
a60427fa212c3f4314d11d838100624a041bbe628380e0c27f835faa1baf0813  replay/out/rising/fees.json
73a6f7d15ee4e1e920f0066eb350d1a62a63ec9bb4858415e1a4b557cb56a3ed  replay/out/rising/fees.svg
```

Keep everything inside `replay/out/` only if you want exact checksum matches (lines for the falling week remain unchanged from baseline):
22c4c5fb70f224a3f1d04a5cc3d5c28d35fb1a1b21edace392e06baab11f2e66  replay/out/fees.svg
```

`epochs.json` and `epochs.csv` are unchanged from the previous run, because the vault model did not change.

`foundry.toml` grants `read-write` on `replay/out/` so the test can read `epochs.json` and write `fees.json`. `backtest.py` checks the CSV against the SHA-256 in its `.meta.json` before it runs.

## Files

| File | What it is |
|---|---|
| `replay/backtest.py` | The vault model; writes `out/epochs.json` and `out/epochs.csv` |
| `test/replay/ReplayFees.t.sol` | Runs the epochs through `ParLite.settle` and `TrackRecordLib` with and without the escrow, the restated old Charter fee and the two baselines; writes `out/fees.json` |
| `replay/chart.py` | Renders `out/fees.svg` |
| `replay/out/epochs.json` | Falling-week (Nov 10–17) per-strategy and per-epoch breakdown: prices, HODL basket, holdings at close, fees, NAV, HODL value, re-centres and pool fees |
| `replay/out/fees.json` | Falling-week fee simulation output: per scheme pay, escrow state, vesting-term breakdown, ratios, alpha, and `counts` |
| `replay/out/rising/epochs.json`, `epochs.csv`, `fees.json`, `fees.svg` | Same outputs for the rising-week period (Nov 21–28, 83,670 swaps, ETH +5.7%) |
