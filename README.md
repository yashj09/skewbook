# Charter

Charter is a Uniswap v4 hook for curated liquidity that pays the curator only for beating HODL. The hook opens its own pool and is the only LP in it. LPs deposit into the hook and receive ERC-6909 shares. A curator, a person or a bot, moves the hook's liquidity, and every move must pass an on-chain mandate that the LPs agreed to. The curator earns a performance fee only on new highs of NAV relative to the HODL basket that the vault held when their tenure began. Each fee waits in escrow, and the part whose gain the vault gives back in that time is burned. Every settled epoch goes into the curator's on-chain track record, and the vault's AUM cap grows only from that record. LPs can withdraw at any time, with no fee, and no role can stop them.

## Try Charter

- [Live demo vault](https://charter-hook.vercel.app/vault). View the vault or connect a wallet to mint test tokens, deposit and withdraw.
- [Personal sandbox](https://charter-hook.vercel.app/sandbox). Connect a wallet, set up a sandbox, then launch your own vault. Both transactions require Unichain Sepolia ETH for gas. You can use an extension wallet or a temporary browser wallet that stays in the current tab.
- [Backtest and transaction records](https://charter-hook.vercel.app/#evidence). Compare fee models and inspect the supporting evidence.

## The problem: managers get paid when LPs trail holding

Liquidity managers are usually paid in one of two ways, and neither asks whether the LPs would have done better holding the two tokens.

- **A cut of gross fee income.** The manager is paid in every epoch that earns fees, including epochs where the position lost more to price moves than it earned. In the replayed week below, a churning strategy earned 238.69 USDC of fees per 1,000 USDC deposited and ended 64.72 USDC behind HODL. A 5% cut still paid its manager 11.93.
- **A performance fee above a share-price high-water mark.** The hurdle is share price, with no HODL benchmark. A rising market lifts share price and pays the manager whether or not the LPs beat holding. A falling market holds share price under its peak, so a manager who beat holding is paid nothing.

Charter replaces both with one rule. The curator is paid a share of what the vault gained over holding, and keeps it only if the gain lasts.

**At a glance**

- The fee is `perfFeeBps x (r - mark) x hodlEnd`, where `r` is NAV over the value of the tenure's frozen HODL basket. Nothing is paid at or below HODL.
- Each fee is escrowed for `vestEpochs` settlements and clawed back in proportion to the gain given back.
- Across two replayed weeks of real Unichain ETH/USDC swaps (a −12.4% falling week and a +5.7% rising week, 160,472 swaps total), Charter paid in 0 of 32 epochs where LPs trailed HODL and 0 of 25 epochs where the ratio fell — charging 0.00 in every losing strategy and 0.88 on rising wide passive (LP net +3.51 vs HODL, against a share-price HWM fee that took 10.33 and pushed LPs to −5.88). See [the caveats](#what-the-backtest-does-not-show).
- `forge test` runs 266 local tests in 34 suites passing (plus 1 Pyth Unichain Sepolia fork test that skips offline and passes with `--fork-url`), including a 4-invariant suite that withdraws every holder's whole balance after every random call.
- The attack gallery records 22 transactions on Unichain Sepolia. Every attack reverted with the expected error, and every control transaction succeeded.

[DESIGN.md](DESIGN.md) is the full design reference.

## How Charter compares

| Feature | Charm | Arrakis | Enzyme / dHEDGE | **Charter** |
|---|---|---|---|---|
| **Fee benchmark** | % of gross fees | % of gross fees | Share-price HWM | **HODL at the oracle** |
| **Fee enforcement** | Vault logic | Vault logic | Fund contract | **On-chain in the hook** |
| **Fee clawback** | None | None | None | **Escrowed, burned on give-back** |
| **Withdrawal** | May be gated by manager | Timelocked | Redemption queue | **Never gated, no fee** |
| **Mandate** | TWAP deviation only | Timelocked params | None on-chain | **Oracle gate, intra-block bound, width, budget, max-loss, idle skew, timelock** |
| **Curator track record** | Off-chain | Off-chain | Off-chain | **On-chain per epoch** |
| **AUM growth** | Manager decision | Manager decision | TVL-driven | **Earned from settled positive epochs** |

## How Charter works

Four roles act on a Charter vault. The **curator** rebalances inside the mandate. The **owner** proposes mandate changes through a timelock and can lift a pause at once. The **guardian** can pause the curator, pull liquidity to idle, and change the mandate only to a stricter one. **Anyone** can deposit, withdraw and settle an ended epoch.

### The mandate bounds every rebalance

The mandate is one `Mandate` value that holds every term LPs opted into. `MandateLib.checkRebalance` and `MandateLib.checkSwapLeg` enforce it, and each failed gate reverts with its own error:

| Gate | Rule | Error |
|---|---|---|
| `maxDeviation` | Spot is within N ticks of the oracle feed. Every deposit must pass the same gate. | `OracleDeviation` |
| Truncated tick | With liquidity in range, spot is within `maxDeviation` of the hook's own multi-block tick, which moves at most 50 ticks per observed block. | `OracleDeviation` |
| `intraBlockDelta` | With liquidity in range, spot is within N ticks of the block-open tick. | `IntraBlockMove` |
| `minWidth`, `maxWidth` | The new range width is inside the bounds and aligned to the tick spacing. | `Width`, `MisalignedRange` |
| `rebalanceBudget` | At most N rebalances per epoch. | `Budget` |
| `cooldown` | At least N seconds between rebalances. | `Cooldown` |
| `maxLossBps` | The swap leg, on the mandate's own `venue` pool, returns at least `1 - maxLossBps` of its input's value at the oracle. | `MaxLoss` |
| `maxSkewBps` | Post-rebalance idle inventory skew at the oracle stays within N bps of vault NAV (`0` disables). | `SkewExceeded` |
| Epoch end | No rebalance after `endsAt` until someone settles the epoch. | `EpochOverdue` |

The owner replaces the mandate only through `proposeMandate` and `executeMandate`, with a timelock that gives LPs time to leave. The guardian's `tighten` applies at once, but only if `MandateLib.tightens(current, next)` holds, and it cancels any pending proposal.

### Withdraw is never gated

`withdraw` carries `nonReentrant` and no other modifier. It reads no oracle, pause flag, pending mandate or deadline, and charges no fee. Shares are in-kind slices of the vault's holdings, and `ShareMath` imports no price type, so pool spot never prices a share. `test/WithdrawNeverBlocked.t.sol` withdraws while the curator is paused, with a mandate pending and with a stale feed. The invariant suite has every holder withdraw everything after each call of random sequences that pause the curator, propose mandates, let the feed go stale and move prices.

### The pay rule is a relative high-water mark

When an epoch opens under a new curator, a tenure begins. `TrackRecordLib.begin` freezes the basket, which is the amounts the vault holds at the oracle and the share supply they back. The basket does not re-base at later epochs.

At each settlement, `ParLite.settle` computes:

- `hodlEnd`, the basket's value at the oracle, scaled to the closing supply.
- `r = navEnd / hodlEnd`, which is NAV per share over HODL per share. A tenure starts at `r = 1`.
- A fee only when `r` is above the relative mark: `feePaid = perfFeeBps x (r - mark) x hodlEnd`.

The mark starts at 1. A paid epoch raises it, and a clawback can lower it, but never below 1. A loss against the basket lowers `r`, and every later fee waits until `r` is back above the mark. No share-price level appears in the hurdle, so a falling market does not block pay that beating HODL earned. `test_parLite_fallingMarketBeatingHodlIsPaid` and `test_parLite_trailingHodlPaysNothingAtANewHigh` pin both directions.

### Escrow and clawback follow the gain

A paid epoch mints its fee shares to Charter's own address and records a `Tranche` with the span `[m0, m1]` of the ratio the fee paid for. The shares count in the supply at once, so LPs are diluted exactly as if the curator held them.

- **Clawback.** When `r` closes below the mark, each live tranche with `m1 > r` burns `(m1 - r) / (m1 - m0)` of its shares, and all of them once `r <= m0`. Burned shares leave the supply, so every remaining share is worth more.
- **Vesting.** A tranche paid at epoch `e` is released to its curator at the settlement of epoch `e + vestEpochs`, after that settlement's clawback.
- **Curator change.** A change of curator neither releases, burns nor freezes the escrow. Each tranche stays exposed to clawback against the successor's tenure.

`testFuzz_clawback_noGainIsPaidTwice` checks over random paths that no gain is paid twice.

### Settlement timing makes delay cost the curator

`settleEpoch` is permissionless and reads the oracle when it runs, so the caller picks the closing price. A settlement is on time when `block.timestamp <= endsAt + settlementGrace`. A late settlement still claws back, but it pays no fee, releases no tranche and earns no AUM-cap step. A curator therefore gains nothing by waiting for a better price after the grace.

### The AUM cap grows from the track record

`aumCap = aumCapBase + aumCapStep x positiveEpochs`. `positiveEpochs` counts the curator's on-time epochs in which `r` rose. An idle vault scores a ratio change of exactly zero and earns no step (`test_parLite_anIdleCuratorEarnsNoCapacity`). A deposit that would take NAV above the cap reverts `AumCapExceeded`. The record itself is public through `trackRecord(curator)`, `tenure()` and `escrow()`.

### A rebalance is one unlock

`Charter.rebalance` reads the oracle, runs the mandate gates through `PositionLib.check`, and then makes one `PoolManager.unlock`. Everything below happens inside it, so a rebalance either applies whole or reverts whole.

```mermaid
sequenceDiagram
    participant C as Curator
    participant H as Charter hook
    participant PM as PoolManager
    C->>H: rebalance(tickLower, tickUpper, swapLeg)
    H->>H: read oracle, MandateLib.checkRebalance
    H->>PM: unlock(Op.Rebalance)
    PM->>H: unlockCallback, runs PositionLib.unlock
    H->>PM: modifyLiquidity removes the whole position, fees booked to the epoch
    opt swap leg
        H->>PM: swap on the mandate's venue pool
        H->>H: checkSwapLeg reverts MaxLoss past maxLossBps at the oracle
    end
    H->>PM: modifyLiquidity adds the new range at spot
    H->>PM: net both currencies into ERC-6909 claims
```

While the unlock runs, a transient lock makes `deposit`, `withdraw`, `rebalance`, `rebalanceWithIntent`, `settleEpoch`, `executeMandate`, `pullToIdle` and any swap on Charter's pool revert `Reentrancy`. `test/Reentrancy.t.sol` re-enters each one from a venue hook that holds every role.

### Signed-intent rebalancing (EIP-712)

The curator does not need to send rebalance transactions directly. `Charter.rebalanceWithIntent(intent, signature)` accepts an EIP-712 `RebalanceIntent(tickLower, tickUpper, zeroForOne, amountIn, nonce, deadline)` under the vault's domain (`name = "Charter"`, `version = "1"`, `chainId`, `address(this)`) so any keeper or relayer can submit it:

- The signer is recovered with OpenZeppelin `ECDSA` and must match the active mandate's `curator` while `!curatorPaused`.
- Sequential per-curator `nonces(curator)` prevent replay, and `invalidateNonce()` lets the curator cancel an unused signed order at any time (even while paused).
- Intents expire past `deadline`, inherit `oracleMaxAge` and the external `venue` from the active mandate, and go through the exact same `PositionLib.check` and `PoolManager.unlock` path as direct `rebalance` calls (`test/SignedIntent.t.sol`).

### An epoch settles in one call

```mermaid
flowchart TD
    A["Epoch passes endsAt"] --> B["Anyone calls settleEpoch"]
    B --> C["Collect fees, value NAV and hodlEnd at the oracle, r = navEnd / hodlEnd"]
    C --> D{"r against the mark"}
    D -- "r below the mark" --> E["Claw back: burn part or all of each live tranche whose span is above r"]
    D -- "r above the mark, on time" --> F["Mint fee shares to Charter as a new tranche, mark moves up"]
    D -- "otherwise" --> K["No fee, no burn"]
    E --> G{"On time?"}
    F --> G
    K --> G
    G -- "yes" --> H["Release tranches that reached vestsAt, and a rise in r adds an AUM-cap step"]
    G -- "late" --> I["No fee, no release, no cap step"]
    H --> J["Append the EpochRecord and open the next epoch"]
    I --> J
```

## Evidence: two replayed weeks of real Unichain swaps

`replay/` replays two 7-day periods of `Swap` events from the hookless ETH/USDC 0.05% v4 pool on Unichain through three model vaults, then runs every epoch through Charter's own `ParLite.settle` and `TrackRecordLib` in `test/replay/ReplayFees.t.sol` across four fee schemes: 5% of gross fees, a 20% fee above a share-price high-water mark, and Charter's 20% fee with and without the clawback. [replay/BACKTEST.md](replay/BACKTEST.md) has the method, the assumptions and their bias.

### Period 1: falling week (Nov 10–17, 2026)

76,802 swaps, 2026-11-10 19:55 to 11-17 19:55 UTC; ETH fell from 2,042.56 to 1,789.71 USDC (−12.4%).

![Cumulative curator pay under each scheme against LP minus HODL](replay/out/fees.svg)

All figures are USDC per 1,000 USDC deposited.

| Strategy | Gross fee income | LP − HODL, week | 5% of gross fees | Share-price HWM fee | Charter, net of clawback | Charter before clawback | Epochs the ratio fell |
|---|---|---|---|---|---|---|---|
| Wide passive, −33%/+49%, never rebalanced | 7.19 | −4.26 | 0.36 | 1.69 | 0.00 | 0.21 | 3 of 7 |
| Narrow churn, ±1%, 105 re-centres | 238.69 | −64.72 | 11.93 | 1.64 | 0.00 | 0.02 | 4 of 7 |
| Moderate curator, ±5%, 5 re-centres | 53.04 | −9.81 | 2.65 | 2.14 | 0.00 | 1.58 | 4 of 7 |

- Charter never paid in an epoch where the vault was behind the week's HODL or where its ratio fell: 0 of 14 and 0 of 11 epochs across the three strategies.
- On day 2, ETH fell and NAV per share fell for every vault. Wide and moderate still gained on HODL, and Charter paid them 0.14 and 1.06. The share-price HWM fee paid nothing that day, because NAV per share was below its day-1 peak.
- Every Charter fee was paid at a ratio peak on day 1 or 2. Every vault fell below parity by day 4, and by then the clawback had burned every fee.

### Period 2: rising week (Nov 21–28, 2026)

83,670 swaps, 2026-11-21 06:32 to 11-28 06:32 UTC; ETH rose from 1,568.33 to 1,657.94 USDC (+5.7%, peaking at 1,734.27 on day 6).

![Cumulative curator pay under each scheme against LP minus HODL — rising week](replay/out/rising/fees.svg)

All figures are USDC per 1,000 USDC deposited.

| Strategy | Gross fee income | LP − HODL, week | 5% of gross fees | Share-price HWM fee | Charter, net of clawback | Charter before clawback | Epochs the ratio fell |
|---|---|---|---|---|---|---|---|
| Wide passive, −33%/+49%, never rebalanced | 6.61 | +4.39 | 0.33 | 10.33 | 0.88 | 0.88 | 4 of 7 |
| Narrow churn, ±1%, 86 re-centres | 217.83 | −46.72 | 10.89 | 1.22 | 0.00 | 0.00 | 5 of 7 |
| Moderate curator, ±5%, 6 re-centres | 43.70 | −49.60 | 2.19 | 7.02 | 0.00 | 0.00 | 5 of 7 |

- In the rising week, active re-centring underperformed HODL on narrow (−46.72) and moderate (−49.60). The share-price HWM still paid 1.22 and 7.02 across 3 behind-HODL epochs, and collected 10.33 on wide (across 3 behind-HODL epochs), turning wide's +4.39 outperformance over HODL into −5.88 net.
- Charter paid 0.00 on narrow and moderate and 0.88 on wide (held in escrow at day 7, leaving LPs +3.51 ahead of HODL; early days 5–6 clawbacks burned the 0.42 day-4 payout before day 7 minted 0.88).
- Combined across both weeks (160,472 swaps): Charter paid in 0 of 32 epochs behind HODL and 0 of 25 epochs where the ratio fell, while the share-price HWM paid in 6 of 32 and 5 of 25.

### What the backtest does not show

These caveats are as [replay/BACKTEST.md](replay/BACKTEST.md) states them.

- **Each period spans seven daily epochs.** Multi-week rallies longer than the vesting term are unmeasured: a gain held for 7 epochs vests on day 8 even if given back later.
- **The clawback result depends on the vesting term.** In the falling week it burned all fees at a term of 3 epochs or more (with a 1-epoch term the curator kept 0.16 wide and 0.84 moderate; with 2 epochs, 0.07 and 0.53). In the rising week wide kept 0.88 under all tested terms (1, 2, 3, and 7 epochs).
- **The clawback returns the fee; it does not make the LPs whole.** Every losing strategy (all three falling strategies plus rising narrow and moderate) still lost to HODL; the clawback only means LPs paid nothing on top of that loss.

To rebuild every file in `replay/out/` and `replay/out/rising/` from the committed swap CSVs, run `./replay/reproduce.sh`.

## Attack gallery

Each attack below has a Foundry test that runs against a live PoolManager, and a step in the gallery that `script/demo/gallery.sh` sends as real transactions. The rehearsal ran on a local anvil fork of Unichain Sepolia, so none of its hashes exist on the real chain. [deployments/fork-rehearsal-gallery.md](deployments/fork-rehearsal-gallery.md) has every transaction and its decoded revert.

| Attack or property | Test | Rehearsal outcome |
|---|---|---|
| Push spot 150 ticks off the feed, then deposit | `test_gallery_pumpThenDeposit_revertsPastTheFeedGainsNothingWithin` | a.2 reverted `OracleDeviation(spotTick: 150, referenceTick: 0, maxDeviation: 100)` |
| Fat-finger swap leg: 40 token0 into a thin venue | `test_gallery_fatFingerSwapLeg_revertsMaxLoss` | c reverted `MaxLoss(valueIn: 40e18, valueOut: 28.51e18, maxLossBps: 50)`. The sane 0.1 token0 leg in step b succeeded. |
| Pump spot, then rebalance in a later block | `test_gallery_pumpThenRebalance_revertsOracleDeviation` | d.2 reverted `OracleDeviation(spotTick: 150, referenceTick: 0, maxDeviation: 100)` |
| Push spot 40 ticks and rebalance in the same transaction | `test_gallery_sameBlockPush_revertsIntraBlockMove` | e.1 reverted `IntraBlockMove(spotTick: 40, blockOpenTick: -1, intraBlockDelta: 20)`. The same rebalance with no push (e.2) succeeded. |
| Rebalance a third time in an epoch with a budget of 2 | `test_gallery_overBudgetRebalance_revertsBudget` | f reverted `Budget(used: 2, budget: 2)` |
| Curator acts while the guardian has paused it | `test_withdraw_succeedsWhileCuratorPaused` | g.2 reverted `CuratorIsPaused`. The LP's withdrawal in g.3 succeeded. |
| Owner loosens the mandate (`maxLossBps` 50 to 5,000, `maxDeviation` 100 to 5,000) | `test_gallery_mandateLoosening_lpExitsBeforeItApplies` | h.2 reverted `TimelockActive`. The LP withdrew during the timelock (h.3). The guardian then tightened back (h.5). |
| Settle the epoch from an address with no role | `test_parLite_settleEpochIsPermissionlessAndOnlyAfterEpochEnds` | i succeeded, and the gallery read the new record, escrow and tenure with `cast call` |

Further attacks are covered by tests only:

- Re-enter Charter from the venue's hooks mid-rebalance: `test/Reentrancy.t.sol`.
- Grief an empty or out-of-range pool with free swaps: `test/EmptyPool.t.sol`.
- Sandwich the first deposit, or push spot past the initial range first: `test/FirstDeposit.t.sol`.
- Deposit a fee-on-transfer token: `test/FeeToken.t.sol`.
- Initialize another pool naming the hook: `test_binding_outsideInitializeReverts`.
- Add liquidity to the Charter pool as a stranger: `test_soleLp_aStrangerCannotAddLiquidityToTheCharterPool`.

### Live on Unichain Sepolia

Charter runs on Unichain Sepolia (chain 1301) at [`0x71BF2e19C16d7456857F8F6DC9ea241Bd3072A80`](https://sepolia.uniscan.xyz/address/0x71BF2e19C16d7456857F8F6DC9ea241Bd3072A80). The whole gallery above ran there as 22 real transactions on 2026-11-26: every attack was mined and failed with the expected error, and every legitimate step succeeded, including LP withdrawals while the curator was paused and while a looser mandate was pending. The table with a Uniscan link per transaction is [`deployments/unichain-sepolia-gallery.md`](deployments/unichain-sepolia-gallery.md), and every address is in [`deployments/unichain-sepolia.json`](deployments/unichain-sepolia.json).

The demo uses two worthless demo tokens and a **demo-only MockOracle** whose price the deployer sets, because test tokens cannot follow a real feed. The deployer is owner, guardian and LP; the curator is a small contract (`DemoDesk`) only the deployer can call, so a push and a rebalance can share one transaction on a 1-second chain. For production feeds, [`PythOracle`](src/oracles/PythOracle.sol) adapts Pyth pull prices (with decimal scaling, inversion, and configurable staleness) to `IPriceOracle` and is exercised against Pyth on Unichain Sepolia (`0x2880aB155794e7179c9eE2e38200202908C17B43`) in `test/fork/PythOracle.fork.t.sol`.

## Threat model

These are the residual risks to an LP, with the bound on the default mandate in `script/00_DeployHook.s.sol` and `test/utils/CharterFixture.sol` (`maxDeviation` 100 ticks, `intraBlockDelta` 20, `minWidth` 120, `rebalanceBudget` 4, `maxLossBps` 50, `settlementGrace` 1 hour). [DESIGN.md, Tradeoffs accepted](DESIGN.md#tradeoffs-accepted) has the derivations.

| Risk | Bound |
|---|---|
| Rebalance backrun | At most 1.7 bps per rebalance on the narrowest range when the block opened at a fair price, 41.6 bps otherwise, and 166 bps per epoch. With nothing in range at spot, only the feed gate applies, so a griefer or a colluding curator reaches the 41.6 bps row at no cost. |
| Swap-leg bleed | Each leg may lose up to `maxLossBps` of what it trades, valued at the oracle. Per epoch that is at most `rebalanceBudget x maxLossBps` of NAV, about 2%. With the backrun, a colluding curator's worst epoch is about 3.7%. Par-lite never pays the curator for the loss, but the LPs bear it. |
| First-deposit sandwich | Every deposit reverts unless spot is within `maxDeviation` of the feed. Inside that gate, a sandwich of a balanced 200-token first deposit costs it 0.19 bps, or 0.47 bps before the pool fee the back-runner pays. `test_firstDeposit_sandwichInsideTheGate_costsTheDepositorUnderOneBasisPoint` asserts under 1 bp. |
| Settlement timing | The settler picks the closing price within the 1-hour grace. A later settlement pays no fee, so delay only costs the curator. |
| Bought capacity | A curator can buy an AUM-cap step by donating PoolManager claims worth more than the epoch's shortfall. The donation goes to the LPs. |
| Curator rotation | One timelocked mandate change to a fresh curator address resets the carried loss against HODL. The owner must propose it, the fresh address starts with the base cap, and LPs have the timelock to leave. |
| Library code | Charter's bytecode fixes only the addresses of `MandateLib` and `PositionLib`. Check the code at them against the hashes in [DESIGN.md](DESIGN.md#tradeoffs-accepted) before trusting a deployment. `test/LibraryCode.t.sol` asserts those hashes. |
| Tokens | Plain ERC-20s only. A fee-on-transfer or short-delivering token makes the deposit revert `NotPlainErc20`. |
| Demo oracle | The demo binds a `MockOracle` whose price its deployer sets. The deploy scripts refuse one off a local anvil unless `CHARTER_ALLOW_MOCK_ORACLE=1` is set. |

## Run it

You need [Foundry](https://getfoundry.sh). The replay also needs Python 3.9 or later, standard library only.

```sh
git submodule update --init --recursive
forge build --sizes
forge test
```

To run only the invariant suite (4 invariants, 128 runs of 300 calls each):

```sh
forge test --match-path 'test/invariant/*'
```

To rebuild the backtest from the committed swap CSV and print the SHA-256 of each output:

```sh
./replay/reproduce.sh
```

To rehearse the demo and the attack gallery on a local fork of Unichain Sepolia:

```sh
anvil --fork-url https://sepolia.unichain.org --chain-id 1301 --block-time 1 --port 8547 &

export RPC_URL=http://127.0.0.1:8547
export PRIVATE_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80  # anvil account 0
export CHARTER_ALLOW_MOCK_ORACLE=1

forge script script/demo/DeployDemo.s.sol --rpc-url "$RPC_URL" --private-key "$PRIVATE_KEY" --broadcast
script/demo/gallery.sh
```

`gallery.sh` writes `deployments/fork-rehearsal-gallery.md`. [deployments/README.md](deployments/README.md) covers the live run on Unichain Sepolia, the demo mandate and the gas cost.

The other scripts are:

- `script/00_DeployHook.s.sol` mines the hook address and deploys Charter. The constructor opens the pool at the oracle price.
- `script/01_Deposit.s.sol` makes the first deposit.
- `script/03_Swap.s.sol` swaps through the router.
- `script/testing/00_DeployV4.s.sol` deploys v4 to a local anvil.

## Architecture

Charter is one stateful contract and a set of libraries. Each library owns one kind of knowledge, and all rules and formulas are pure functions over snapshot structs.

| Module | Owns |
|---|---|
| `Charter` (`src/Charter.sol`) | All storage, every PoolManager call, the roles, the ERC-6909 share ledger, the four hook callbacks (`beforeInitialize`, `beforeAddLiquidity`, `beforeRemoveLiquidity`, `beforeSwap`), and opening and closing epochs |
| `PositionLib` (linked) | Charter's whole unlock callback: the deposit, withdraw, rebalance, pull-to-idle and fee-collection bodies, the only `modifyLiquidity` call site, and netting deltas into claims. Also the rebalance snapshot, `check`. |
| `MandateLib` (linked) | The `Mandate` value, `validate`, `tightens`, the rebalance and swap-leg gates, and `settle`, the linked entry point to `ParLite.settle` |
| `ParLite` | Pay terms, the tenure and its HODL basket, the escrow tranches, `settle` (score, claw back, vest, escrow) and `aumCap`. `TrackRecordLib`, in the same file, is the only writer of a track record, the tenure and the escrow. |
| `ShareMath` | Seed shares, in-kind slices in and out, and sizing a deposit to a budget. It imports no price type. |
| `Valuation` | `quote`, `amountsAt` and `nav` at the oracle price, rounding down |
| `OraclePrice` | The `OraclePrice` type. Only `OraclePriceLib.read` constructs one, after a staleness check. |
| `TickTrail` | The block-open tick and the truncated tick in one storage slot |

Verified at this commit:

- `forge build --sizes` reports Charter at 24,274 bytes of runtime code, 302 bytes under the EIP-170 limit of 24,576. `MandateLib` is 11,321 bytes and `PythOracle` is 2,789 bytes. `PositionLib` is 12,607 bytes in its build artifact (`--sizes` does not list it, because its bytecode carries a link placeholder for `MandateLib`).
- `forge test` runs 267 tests in 34 suites: 266 local tests pass (6 are the template's `EasyPosm` tests, 260 cover Charter, its libraries, `PythOracle` unit tests, and both replayed weeks), and 1 Pyth Unichain Sepolia fork test skips offline unless run with `--fork-url`.

## Partner integrations

No partner integrations.

## Credits and prior art

Code not written during the Hookathon:

- [uniswapfoundation/v4-template](https://github.com/uniswapfoundation/v4-template) at commit 1fbf955 is the starting point, copied without history in this repo's first commit, bf9f05c. From it come the Foundry layout, the CI workflow, the MIT `LICENSE`, `script/base/BaseScript.sol`, `script/03_Swap.s.sol` (adapted), `script/testing/00_DeployV4.s.sol`, `test/utils/BaseTest.sol`, `test/utils/Deployers.sol` and `test/utils/libraries/EasyPosm.sol` with its test.
- [OpenZeppelin uniswap-hooks](https://github.com/OpenZeppelin/uniswap-hooks) v1.2.1 is a submodule, and its own submodules supply v4-core, v4-periphery and OpenZeppelin Contracts. Charter uses OpenZeppelin's `Math` library. It does not inherit `BaseHook`, and writes its four callbacks directly. `TickTrail` follows the truncation idea of the package's `BaseOracleHook` and `Oracle` library, and uses no code from either.
- Uniswap [v4-core](https://github.com/Uniswap/v4-core) and [v4-periphery](https://github.com/Uniswap/v4-periphery) supply ERC-6909, `HookMiner`, `LiquidityAmounts` and the pool libraries.
- [hookmate](https://github.com/akshatmittal/hookmate) supplies the router interface and address constants.
- [forge-std](https://github.com/foundry-rs/forge-std) supplies the test and script base. The demo tokens are solmate's `MockERC20`.

Prior art that Charter builds on:

- **Morpho vault roles.** Morpho vaults separate owner, curator, allocator and guardian roles. A change that adds risk waits out a timelock, and the guardian can revoke it while it is pending. Charter splits owner, guardian and curator the same way and puts every owner change to the mandate behind a timelock. Its guardian can only make the mandate stricter, and that rule is one predicate, `MandateLib.tightens`.
- **Charm and Arrakis rebalance guards.** Charm's vaults check spot against a TWAP before a rebalance. Arrakis's vaults check spot against an oracle and bound swap slippage. Charter's `maxDeviation`, truncated-tick, `intraBlockDelta` and `maxLossBps` gates are the same kind of guard, enforced inside the hook that owns the liquidity.
- **High-water-mark performance fees.** On-chain fund platforms such as Enzyme and dHEDGE already charge them on share price. Charter does not claim performance fees as new.

What is new in Charter:

- The hurdle is relative to HODL. The mark is on NAV over a basket frozen per curator tenure, not on share price. The curator is paid for beating HODL in a falling market and never while trailing it. The UHI11 theme deck's own example of a performance hook is a share-price high-water mark.
- Each fee is escrowed as a tranche with the ratio span it paid for, and clawed back in proportion to the gain given back. The escrow survives curator changes, so neither side can use a change to release or burn pay.
- The settlement timing rule makes a late settlement pay nothing, so a permissionless settlement cannot be timed to pay the curator.
- Curation, the mandate, the share ledger, the pay rule and the track record all live in one v4 hook that is the only LP of a pool it opens in its own constructor. `withdraw` depends on nothing a role or a dead feed can break.
