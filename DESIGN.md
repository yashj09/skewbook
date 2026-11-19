# Charter design sketch

## Problem

Charter has to be one v4 hook that is the sole LP of one pool, an ERC-6909 share ledger, a rebalancer with an external swap leg, a rule engine, a timelocked governance surface and a fee engine that pays against HODL. The constraints that shape it:

- The position owner must be the hook itself (`noSelfCall` is what makes "only the hook may LP" free), and there is no proxy, so all of this ends up at one mined address under the 24,576-byte limit (with linked libraries that run as that address).
- `PoolManager.initialize` takes no hook data and is permissionless. Whoever calls it first picks the opening price, and any key naming the hook would bind to it. The hook has to own its pool from the moment it exists.
- Three things read prices and each has a different manipulation story: pool spot (free to push inside a transaction), the hook's own multi-block memory, and the external feed. The Gamma class is "priced shares off spot". The design has to make that mistake hard to write, not merely absent.
- `withdraw` may depend on nothing a role or a dead feed can break. Every other path is allowed to revert.
- The swap leg runs another pool's hooks in the middle of a rebalance, while the vault's liquidity is out of the pool.
- The build budget is about 36 hours, and the headline (Par-lite) and the gallery have to be testable early and separately.

## Usage (caller's view)

Deploy (script/00_DeployHook.s.sol). The constructor opens the pool, so there is no initialize step:

```solidity
Bindings memory bindings = Bindings({oracle, owner, guardian, timelock: 24 hours, currency0, currency1, fee: 3000, tickSpacing: 60});
Mandate memory mandate = Mandate({curator, pay: PayTerms({perfFeeBps: 2000, aumCapBase: 1_000e18, aumCapStep: 500e18}),
    epochLength: 1 days, rebalanceBudget: 4, cooldown: 1 hours, maxDeviation: 100, intraBlockDelta: 20, minWidth: 120,
    maxWidth: 12_000, maxLossBps: 50, oracleMaxAge: 1 hours, venue: SwapVenue({fee: 500, tickSpacing: 10, hooks: IHooks(address(0))})});
(, bytes32 salt) = HookMiner.find(CREATE2_FACTORY, CHARTER_HOOK_FLAGS, type(Charter).creationCode, abi.encode(poolManager, bindings, mandate));
Charter charter = new Charter{salt: salt}(poolManager, bindings, mandate); // charter.poolKey() is live at the oracle price
poolManager.initialize(anyKeyNamingCharter, sqrtPriceX96);                 // reverts PoolBound (wrapped by the PoolManager)
```

An LP (script/01_Deposit.s.sol makes the first deposit):

```solidity
(uint256 shares, uint256 used0, uint256 used1) = charter.deposit(100e18, 100e18, minShares, me); // the first deposit goes in range and opens epoch 0
(uint256 out0, uint256 out1) = charter.withdraw(shares, min0, min1, me); // no fee; works paused, mid-timelock, feed dead
```

The curator bot, a keeper, and the two roles:

```solidity
charter.rebalance(-600, 600, SwapLeg({zeroForOne: true, amountIn: 2e18})); // reverts MandateLib.MaxLoss, OracleDeviation, ...
EpochRecord memory r = charter.settleEpoch();   // anyone, once the epoch has ended; NoEpoch before the first deposit
charter.proposeMandate(next); /* LPs may leave for `timelock` */ charter.executeMandate();
charter.unpauseCurator();                       // owner, instant
charter.cancelMandate();                        // owner or guardian
charter.pauseCurator(); charter.tighten(narrower); charter.pullToIdle(); // guardian; tighten also cancels a pending proposal
```

Another pool or a page reading the credential: `charter.trackRecord(curator)`, `charter.tenure()` (the running curator's basket and relative mark), `charter.aumCap()`, `charter.nav()`.

## Shape

**Module map.** One stateful shell and six libraries, each owning one kind of knowledge.

| File | Owns | Needs a PoolManager to test |
|---|---|---|
| `Charter.sol` | All storage, every PoolManager call, roles, the unlock choreography | yes |
| `MandateLib.sol` | `Mandate`, `validate`, `tightens`, `checkRebalance`, `checkSwapLeg`, `store`, and the gallery's errors. Linked. | no |
| `RebalanceLib.sol` | `Range`, `Rebalance`, the rebalance's snapshot (`check`) and unlock body (`run`), `modify` (the one `modifyLiquidity` call site) and `settleClaims`. Linked; runs as Charter. | yes |
| `ShareMath.sol` | `Holdings`, `Slice`, seed shares, `sliceIn` / `sliceOut` | no |
| `OraclePrice.sol` + `Valuation.sol` | The staleness-checked price type, `quote`, `amountsAt`, `nav` | no |
| `ParLite.sol` | `PayTerms`, `EpochState`, `HodlBasket`, `Tenure`, `EpochRecord`, `TrackRecord`, `settle`, `ratio`, `aumCap`, and `TrackRecordLib`, the only writer of a record and of the tenure | no |
| `TickTrail.sol` | Block-open tick and truncated tick in one slot | no |

A flow is the shell plus one library (`ParLite` also calls `Valuation.quote`): `RebalanceLib.check` gathers a `RebalanceSnapshot` for `Charter.rebalance`, `MandateLib.checkRebalance` decides. `Charter._settleEpoch` builds an `EpochClose`, `ParLite.settle` scores it against the `Tenure` and returns a `Settlement`, `TrackRecordLib.append` stores it.

**Data structures.**

- `Bindings` (immutables): pool key fields, oracle, owner, guardian, timelock. Fixed for life.
- `Mandate`: one value holding every term LPs opted into, including the curator, the swap venue and the `PayTerms`. It is only ever replaced whole. Whether the curator is paused is not a term.
- `PayTerms {perfFeeBps, aumCapBase, aumCapStep}`: inside the mandate, and copied whole into each epoch when it opens.
- `Holdings {idle0, idle1, liquidity, tickLower, tickUpper}`: never stored. `holdings()` reads idle as the hook's ERC-6909 claim balances in the PoolManager and liquidity as its position there (per single source of truth). The hook stores only the range. The constructor sets the first range: the mandate's `maxWidth` around the opening tick (floored to the spacing, clamped to the usable ticks). That is the least concentrated position the mandate allows, so the first deposit is in range before the curator has made any call, and no new mandate field or binding is needed.
- `EpochState`: start, end, rebalance count, the curator, the `PayTerms` and fees collected. The end, curator and terms are copied from the mandate at open.
- `Tenure {HodlBasket basket, relativeHighWaterMark, ratioAtOpen}`: one, for the running curator. The basket is the amounts the vault held when the tenure began and the supply they backed. See [Par-lite](#par-lite-a-relative-high-water-mark).
- `TrackRecord {nonNegativeEpochs, EpochRecord[]}` per curator, across all their tenures. `aumCap = aumCapBase + aumCapStep * nonNegativeEpochs`, with the running epoch's terms and its curator's count.
- `Trail {blockOpenTick, truncatedTick, blockNumber}`: one slot, seeded in the constructor, written at most once per block.
- `curatorPaused`: a flag beside the mandate, not in it.

**Load-bearing decisions.**

1. *Functional core, one shell* (per boundary-discipline). Every rule and every formula is a pure function over a snapshot struct. `Charter` reads state, calls the function, applies the result. Five of the six gallery rules and all Par-lite arithmetic can be unit-tested and fuzzed before the unlock path exists, which is the order the day plan needs. `ParLiteScoringTest` already pins the pay rules with literal numbers and no pool.
2. *Shares are in-kind slices, and value has its own type* (per type-system-discipline). A share is a claim on a fraction of each component of `Holdings`. Deposits pay `sliceIn` (rounded up) and withdrawals take `sliceOut` (rounded down). `ShareMath.sol` imports no price type, so share minting has no price input to push. Anything that puts a value on the vault takes `OraclePrice`, which only `OraclePriceLib.read` constructs after a staleness check, and `Valuation.amountsAt` re-prices the position at the oracle instead of reading it at spot. A permissionless `settleEpoch` caller who pushes spot first changes nothing that is read.
3. *The mandate is a value with one partial order* (per encode-lessons-in-structure). The owner replaces it through the timelock. The guardian replaces it at once if `MandateLib.validate(next)` passes and `MandateLib.tightens(current, next)` holds, and that cancels any pending proposal. "Guardian can only tighten" is one predicate, not a family of setters each with its own idea of tighter. The swap venue sits inside the mandate, so the curator's swap leg is two fields and cannot be routed through a pool of their choosing.

### Par-lite: a relative high-water mark

The curator is paid only for new highs of NAV per share relative to a HODL basket fixed when their tenure began. A replay of a real week (`replay/BACKTEST.md`) found three faults in the per-epoch scheme this replaces:

1. It paid on day 1, although every vault ended the week behind HODL.
2. Re-basing the basket each epoch forgave earlier losses.
3. The share-price high-water mark in its hurdle withheld pay for real outperformance in a falling market, because NAV per share never regained its peak.

This scheme fixes the second and third faults. It does not fix the first. A fee paid at a peak of the ratio is kept when the ratio later falls, and on the replay week this scheme pays more at such peaks than the old one did (see *What it does not do* below).

- *Tenure.* An epoch that opens under a curator other than the last epoch's begins a tenure. The first epoch does, and so does every curator change. `begin` freezes the basket: the amounts `Valuation.amountsAt` gives for the vault's holdings at the oracle, and the supply they back. One share's part is `amount / shares`. In-kind deposits and withdrawals move holdings and supply in proportion, so the basket stays valid without being touched. The basket does not re-base at the next epoch.
- *Ratio.* At settlement, `hodlEnd` is the basket's value at the oracle scaled to the closing supply, and `r = navEnd / hodlEnd` in WAD. That is NAV per share over HODL per share, with one rounding. The tenure starts at `r = 1`, because the basket is what the vault holds.
- *Fee.* There is a fee only when `r` exceeds the relative mark: `feePaid = perfFeeBps x (r - mark) x hodlEnd`. That is `perfFeeBps x (r - mark)` times HODL per share, over the closing supply. Fee shares are sized off NAV, as before, so they are worth at most `feePaid`. After a paid epoch the mark is the ratio measured after the mint, so an unchanged vault next epoch sits exactly at the mark. A `max` keeps rounding at a 100% fee from lowering it. An unpaid epoch leaves the mark where it was: gains the LPs were never charged for are not a level the curator must re-earn.
- *Bounds.* The mark starts at 1 and never falls, so `r <= mark` implies NAV is at most the mark times HODL. Then nothing is paid, and nothing is paid at or below HODL. A fee is at most `perfFeeBps` of NAV above the mark, and so at most `perfFeeBps` of alpha. A loss against the basket lowers `r`, and every later fee waits until `r` is back above the mark. No absolute share-price level appears anywhere in the hurdle, so a market-wide fall cannot block pay that beating HODL earned.
- *Record.* `EpochRecord` keeps `navEnd`, `hodlEnd`, `fees` and `feePaid`. `alpha = navEnd - hodlEnd` is cumulative over the tenure. `ratioChange` is this epoch's change in `r` before its fee, measured from `Tenure.ratioAtOpen`, the post-fee ratio of the epoch before. `drawdown` is `(mark - r) / mark` in bps at close. `nonNegativeEpochs`, which grows the AUM cap, counts epochs with `ratioChange >= 0`, paid or not.
- *Rounding.* NAV and the basket both go through `Valuation.quote`, rounding down, so an untouched vault scores `alpha == 0` and `ratioChange == 0` exactly. HODL at the closing supply rounds up, and the ratio, the fee and the fee shares round down. Each of these goes against the curator. A basket worth nothing at the oracle gives `r = 0`, which pays nothing.
- *What it does not do.* There is no clawback. A fee paid at a ratio peak stays paid if the ratio later falls. The next fee waits for a new peak, but LPs have paid for a gain they did not keep. Removing the share-price mark makes this more frequent, because a falling market no longer blocks pay at a ratio peak. A curator who returns after another curator begins a fresh tenure at parity. The loss of the earlier tenure is not carried; this takes two owner mandate changes through the timelock.

**Invariants encoded in structure.**

- `CHARTER_HOOK_FLAGS` is the only statement of permissions. `getHookPermissions` and the miner both derive from it.
- *The hook opens its own pool.* The constructor calls `poolManager.initialize` on its key at the oracle price. The PoolManager skips a hook's callbacks when the hook is the caller, so that is the one initialize `beforeInitialize` does not see, and `beforeInitialize` reverts `PoolBound` for everyone else, on Charter's key or any other key naming the hook. One key is bound for life, nobody races to pick the opening price, and `beforeSwap` never checks the key. The trail and the initial range are seeded at the same tick.
- *Holdings are never mirrored.* Idle inventory is the hook's ERC-6909 claims in the PoolManager, and liquidity is the position's. Every op ends in `_settleClaims`, which nets the open delta against claims (mint on a credit, burn on a debt). ERC-20s move only for the user's own tokens: `_pay` on `deposit`, `take` on `withdraw`. An ERC-20 sent to the hook's address is not a claim, so it cannot move NAV, alpha or the cap. A claim minted or transferred to the hook inside the PoolManager is holdings: like `PoolManager.donate`, it is a gift to every share that costs the donor its full value.
- *An epoch exists exactly when `totalShares > 0`.* The first deposit mints shares and opens epoch 0 in one call, every settlement opens the next, and dead shares keep supply above zero for good. `settleEpoch` reverts `NoEpoch` before that. There is no sentinel field. The first deposit also begins the first tenure, so `ParLite.settle` never sees a basket backing zero shares.
- *An epoch keeps the terms it opened with.* `_openEpoch` copies the curator, the `PayTerms` and `endsAt` from the mandate. `ParLite.settle` reads the fee rate from the epoch, and `aumCap()` reads the epoch's cap terms. A mandate change, from the owner or the guardian, never reprices or reschedules a live epoch; it applies from the next one.
- `RebalanceLib.modify` is the only call site of `modifyLiquidity` and books `feesAccrued` into the epoch; Charter reaches it through `_modifyPosition`, and `RebalanceLib.run` through the same private body. `_settleEpoch` is the only place an epoch closes. `TrackRecordLib` is the only writer of a record, its `nonNegativeEpochs` and the `Tenure`: `begin` strikes a new curator's basket and sets the mark and opening ratio to parity, and `append` pushes the record and takes the settlement's mark and post-fee ratio. The mark moves only when a fee was paid. `_mintShares` and `_burnShares` are the only writers of `totalShares`. `_store` (through `MandateLib.store`) is the only writer of a stored `Mandate` and `_load` the only reader of a whole one.
- `withdraw` carries `nonReentrant` and no other modifier, and depends only on holdings and shares. It burns before its unlock and cuts the slice against the supply before the burn. The one piece of epoch state on its path is the fee counter `_modifyPosition` adds to; it gates nothing.
- *Pause is its own flag.* `pauseCurator` (guardian) sets `curatorPaused`, `unpauseCurator` (owner) clears it at once, and nothing else writes it. `executeMandate` never touches it, so a proposal queued before the pause cannot lift it. Unpausing needs no timelock because it restores the mandate LPs already accepted and gives the curator no power that mandate did not grant: there is nothing new for LPs to exit ahead of. `validate` rejects a zero budget, so there is no second way to pause.
- *A tightening cannot be discarded.* `tighten` cancels any pending proposal. The proposal was written against the looser mandate, and executing it later would undo the tightening. The owner must re-propose, which restarts the LP exit window.
- *The guardian cannot brick the vault.* `validate` runs on every write of a mandate, `tighten` included. It requires a tick spacing of at least 1, `oracleMaxAge > 0`, `minWidth <= maxWidth`, a nonzero budget and epoch length, and `perfFeeBps <= 10_000`. `tightens` alone would accept most of those, and each one would stop deposits, settlement or rebalancing. `tightens` also keeps `oracleMaxAge` fixed: deposits and settlement read the feed with it, so an age shorter than the feed's heartbeat would let the guardian stop LPs, not only the curator. Two guardian powers remain and are accepted. Tightening the deviation, intra-block or cooldown bounds, or the budget down to 1, can leave no rebalance that passes; that stops only the curator, which `pauseCurator` already does. Lowering `aumCapBase` or `aumCapStep` closes deposits from the next epoch once NAV is above the new cap; that limits new money only, never `withdraw` or `settleEpoch`.
- *Nothing re-enters a Charter op.* The swap leg runs the venue's hooks while the vault's liquidity is out of its pool and the tokens it freed sit in the unlock's deltas, not in claims. Three walls close that window (test/Reentrancy.t.sol, with a venue hook that is also the curator and the guardian, so every role check passes):
  1. `deposit`, `withdraw`, `rebalance`, `settleEpoch`, `executeMandate` and `pullToIdle` share one transient lock, set before their unlock and cleared after it. A call from the venue's hooks reverts `Reentrancy`.
  2. Every path that moves holdings needs an unlock, and the PoolManager refuses a second one (`AlreadyUnlocked`). That wall misses `settleEpoch`, which skips its unlock when the position is empty, as it is mid-rebalance; the lock catches it, and so would `EpochNotEnded`, because `rebalance` only runs inside a live epoch.
  3. `beforeSwap` reverts `Reentrancy` while the lock is held. Mid-rebalance Charter's pool is empty, so a swap from the venue's hooks would move spot for free just before the add (with this check removed, that swap succeeds and the rebalance adds at the pushed price). Outside a Charter op `beforeSwap` never reverts.

  The views that read holdings, `holdings()` and `nav()`, revert `Reentrancy` mid-op too. Unguarded, `nav()` would value only the idle claims and miss the freed principal, a read-only re-entry for any protocol pricing shares off it. Share transfers and the role setters read no holdings and take no lock.

**Idempotence.** A second `settleEpoch` reverts `EpochNotEnded` because the first moved `endsAt` forward. A second `executeMandate` reverts `NoPendingMandate`. `pauseCurator`, `unpauseCurator`, `cancelMandate` and `pullToIdle` are no-ops when repeated. A rebalance is one unlock and cannot half-apply.

**Where validation lives.** At the boundary: the constructor, `proposeMandate` and `tighten` validate a mandate once, through `_validate`: `MandateLib.validate` plus a refusal of any venue naming this hook, which is either Charter's own pool or a pool that can never be initialized. The constructor also refuses native currency0 and a dynamic fee (`InvalidBindings`). `OraclePriceLib.read` validates the feed (the constructor reads it too, for the opening price), and `beforeInitialize` refuses every outside initialize. Libraries trust their inputs.

**Settled while filling in the shell.**

- Unlock data is `abi.encode(Op, args...)`, flat, sent through one `_unlock`. Each branch of `unlockCallback` decodes its own tuple.
- `deposit` reads the oracle once, settles an overdue epoch at that price, runs one unlock, then mints shares (dead shares and epoch 0 on the first deposit) and checks the cap at the same price. `withdraw` burns first (checks, effects, interactions) and passes the supply before the burn into its op.
- The first deposit takes its whole budget: `getLiquidityForAmounts` at spot on the initial range, the rest idle. Later deposits run `_collectFees`, size shares with `sharesForBudget` against `_chargeAtSpot` (the position's amounts at spot, rounded up and branched on slot0's tick exactly as `Pool.modifyLiquidity` charges), and pay `sliceIn`. A budget that buys zero shares reverts `DepositTooSmall`.
- `_settleEpoch` takes the price its caller read, collects fees only when liquidity is deployed, and mints fee shares to the epoch's curator, not the mandate's. `_openEpoch` begins a tenure when the mandate's curator differs from the last epoch's. `validate` refuses a zero curator, so the first epoch (whose predecessor slot is empty) always begins one, and an unchanged curator never re-bases.
- `rebalance` reads the oracle once, gates through `RebalanceLib.check` (which reads spot and the trail and calls `checkRebalance`), books the rebalance count and time, then runs one unlock, `RebalanceLib.run`: remove the whole position through `modify` (its fees go to the epoch), trade the leg if any, set `_range`, add `getLiquidityForAmounts` at spot over the idle claims plus the unlock's open deltas, and net both currencies into claims. Spot is the price the gate checked: removing liquidity does not move it, and `beforeSwap` refuses a swap while the op runs. A leg larger than the vault holds reverts at the sizing, not at the final burn.
- The pre-trade gate starts with `EpochOverdue`: after `endsAt` a rebalance would spend a closed epoch's budget and move the NAV that epoch is scored on, so `settleEpoch` (anyone) opens the next one first. Before the first deposit `endsAt` is 0 and the same rule refuses rebalancing an empty vault. It ends with `SwapLegNotAllowed`, before any trade, because a swapless venue's key names a pool that cannot exist and the PoolManager would revert `PoolNotInitialized` instead. `checkSwapLeg` keeps its own copy of that check.
- `pullToIdle` reads only the position: no oracle, epoch or mandate. It does not pause the curator, whose next rebalance can redeploy the claims; the guardian pauses separately when that should wait.
- Charter writes its four flagged callbacks directly instead of inheriting OpenZeppelin's `BaseHook`. The PoolManager never calls the other ten, and they cost 1.4 KB. The constructor still checks the address against `getHookPermissions()`.

**Interface depth.** An LP learns two functions. Behind `deposit` are the first-deposit case, dead shares, opening epoch 0, fee collection before the slice is cut, sizing shares to a budget, the rounding direction, an overdue-epoch settlement and the AUM cap. Behind `rebalance(lower, upper, leg)` are the mandate checks, the unlock, the venue key and the net settlement against claims. Behind `settleEpoch()` are valuation, the benchmark, the fee mint, the record and the epoch roll. What stays exposed is the `Mandate` struct, on purpose: it is the document LPs agree to. The surface does not expose stages (no `collectFees`, no `previewDeposit` needed to call `deposit`, no separate `openEpoch`).

**What it does not do.** No native ETH, no multiple positions or share classes, no bond or slashing, no skew cap (it would be a post-trade check beside `checkSwapLeg`), no real oracle adapter, no sweep for tokens sent to the hook's address.

**Tests.** The gallery, the Par-lite integration suite, `WithdrawNeverBlocked`, `Roles`, `Vault`, `Settlement`, `Bindings`, `Rebalance`, `PullToIdle` and `Reentrancy` run against a live PoolManager through the public surface; the libraries have their own unit suites under `test/unit`. A test that only needs the vault funded and in range calls `_fundVault()` (one deposit). The rebalance tests call `_seedVault()`, which adds the curator's redeploy at `HALF_WIDTH` around spot, because their price-impact numbers are tuned for that range.

**Scripts.** `00_DeployHook` rewritten for Charter; the constructor opens the pool, so no script initializes it. `01_Deposit` makes the first deposit. `01_CreatePoolAndAddLiquidity`, `02_AddLiquidity` and `base/LiquidityHelpers` deleted (they add liquidity through the PositionManager, which a Charter pool refuses). `03_Swap` reads the key from the hook. `foundry.toml` turns the optimizer on.

## Synthesis decision

**Base: candidate-2 (Fable).** Judge score 27/30, against 26 and 22.5 for the other two. Reasons:

- Exit rights are structural. `ShareMath` imports no price type and only `OraclePriceLib.read` constructs an `OraclePrice`, so pricing shares off spot does not type-check.
- The cleanest boundaries: one stateful shell, pure libraries, and each flow is the shell plus one library.
- The smallest stub (12.2 KB of 24.6 KB before synthesis, 10.9 KB after), which leaves the most room for the bodies.
- The strongest integration stubs: the gallery runs against a live PoolManager with a real external venue and asserts outcomes, not calls.

**Grafts.**

1. *Pool binding*, from candidate-1 (`Charter` constructor and `_beforeInitialize`). The hook initializes its own key at the oracle price in its constructor and `_beforeInitialize` always reverts. The base's trail seeding moved into the constructor, and `01_InitPoolAndDeposit` became `01_Deposit`.
2. *Idle inventory as ERC-6909 claims*, from candidate-1 (`Holdings`, "Holdings are never mirrored"). `holdings()` reads claim balances in the PoolManager, and the unlock pseudocode nets every delta against claims. It replaces the base's raw `balanceOfSelf`, which let a donation count as NAV.
3. *Epoch lifecycle*, from candidate-3 (the `NoEpoch` guard and `Epoch` copying fee terms at open, `CharterTypes.sol`). No epoch exists until the first deposit opens one, and the guard is `totalShares == 0`, which replaces the base's `startedAt == 0` sentinel and the divide-by-zero it hid. The epoch copies `PayTerms` and `endsAt` at open. `PayTerms` became one struct inside the mandate so the copy is a single value.
4. *High-water mark per curator*. The mark starts at NAV per share when the curator's first epoch opens, from candidate-3 (`TrackRecord.openIfNeeded`). It advances only on an epoch that paid a fee, from candidate-1 (`ParLite.score`'s `Marks.hwm`). `TrackRecordLib` is the one writer of records, the mark and `nonNegativeEpochs`, and `aumCap` stays derived as in the base. The replay later replaced this share-price mark with the relative mark under [Par-lite](#par-lite-a-relative-high-water-mark).
5. *Pause as its own flag with an instant owner unpause*, from candidate-3 (`unpauseCurator`). Synthesis also stopped `executeMandate` from clearing the flag, which the base did.
6. *`cancelMandate` for the owner or the guardian*, from candidate-1. Synthesis added the rule that a guardian `tighten` cancels any pending proposal, so `executeMandate` can never discard a tightening.
7. *`validate` on every mandate write*, a fix found in review. `tighten` now validates, and `validate` requires `oracleMaxAge > 0`, `minWidth <= maxWidth`, a nonzero budget and epoch length, and `perfFeeBps <= 10_000`.
8. *Tests*. `ParLiteScoringTest` comes from candidate-1, adapted to `ParLite.settle` and extended with a trailing-HODL case at an exact 4:1 price. From candidate-3 come `Roles.t.sol` (sole-LP stranger, curator only, guardian cannot loosen, dead shares), `test_withdraw_chargesNoFee` and the `ShareMath` rounding fuzz. New tests cover the new rules: a guardian pause survives `executeMandate`, `tighten` cancels a pending proposal, `tighten` cannot write an invalid mandate, `settleEpoch` before the first deposit reverts `NoEpoch`, outside initializes revert, and a mid-epoch mandate change does not reprice the epoch.

**Rejected.**

- Candidate-3's curator-chosen swap venue (the `SwapLeg` carries a `PoolKey`). The curator could route the leg through a pool and hooks of their own. The venue stays in the mandate.
- Candidate-3's stored, compounding AUM cap (`TrackRecord.aumCap` written at append, grown by `capStepBps`). A stored cap is a second value to keep in step with the record. The cap stays `base + step * nonNegativeEpochs`, computed on read.
- Candidate-3's exact-shares deposit API (`deposit(shares, max0, max1, receiver)`). It makes the LP compute a share count off-chain from live holdings. The budget API (`amount0Max`, `amount1Max`, `minShares`) stays.
- Candidate-3's 32.5 KB stub. It is over EIP-170 before any body is written.
- Candidate-1's pause inside the mandate. Unpausing would wait out the full timelock for no LP benefit, and any proposal queued before the pause (written with `curatorPaused = false`) would lift it when executed.
- Candidate-1's 65,535-slot truncated-TWAP ring (OpenZeppelin's `Oracle` library). The one-slot `TickTrail` stays, for the reasons under Alternatives.

## Tradeoffs accepted

- We accept one contract plus two linked libraries in exchange for one owner of all state and no cross-contract trust. Filled in, Charter is 23,386 bytes (1,190 to spare) under the legacy pipeline at 200 runs. Linking is done only where a body outweighs encoding its arguments: `MandateLib` (`validate`, `tightens`, `checkRebalance`, `checkSwapLeg`, `store`) and `RebalanceLib`; `ParLite.settle` does not qualify. A linked library runs by DELEGATECALL as Charter, so it adds no trust boundary and no proxy: its code is fixed in Charter's bytecode at deployment, a direct call to its state-changing functions reverts, and a delegatecall from anything else touches only that caller's storage. The price is gas: every liquidity move is a DELEGATECALL with its arguments encoded, a few thousand gas per deposit, withdraw or rebalance.
- We accept an extra zero-delta `modifyLiquidity` in `deposit` and `withdraw` in exchange for cutting slices after fees are idle claims, with no fee-splitting arithmetic.
- We accept that every `withdraw` opens an unlock, even from an all-idle vault, because idle inventory lives in claims, in exchange for one settlement path and no ERC-20 balance in NAV.
- We accept that an LP can withdraw just before settlement and skip that epoch's fee dilution. The epoch end is public, and between `endsAt` and the first `settleEpoch` the fee is owed but not yet minted. The fee then falls only on the LPs who stay, and the curator's pay shrinks with the exits. In exchange, `withdraw` needs no oracle, no epoch deadline and no fee arithmetic.
- We accept that NAV values the position as if arbitraged to the oracle price, which slightly understates what the vault holds when spot is off the oracle, in exchange for spot having no effect on NAV, fees or the cap.
- We accept that tokens transferred straight to the hook are stranded (they are not claims, and there is no sweep) in exchange for no ERC-20 transfer reaching NAV, alpha or the cap. A `PoolManager.donate` to the pool still lands in the position as fees, and a claim minted or transferred to the hook in the PoolManager lands in idle; either costs the donor more than the curator can earn from it.
- We accept that a donation of PoolManager claims to the hook counts as NAV, so a curator can buy a non-negative epoch (and its `aumCapStep`) just before `settleEpoch`. It costs the whole shortfall, paid to the shareholders: lifting the epoch's ratio change from -X to 0 takes X times HODL in claims, and every share owns its slice of them. A donation past the relative mark comes back only as `perfFeeBps` of the excess, in fee shares that also raise the mark the curator must re-earn. The one discount is the curator's own stake: shares the curator holds get their slice back, so a curator owning a fraction f of supply pays (1 - f) * X. In exchange, idle inventory has one source of truth (claims) and no allow-list of who may credit the hook.
- We accept that a rebalance can be backrun. The new range is placed at spot, and whoever trades spot back to the true price takes the gap from the vault. On Unichain the mempool is private, but flashblocks stream the rebalance, so a backrun in the same block is the realistic leak (05 §1.2(a)); a colluding curator and arbitrageur get the same number. Per rebalance it is bounded by `intraBlockDelta` when the block opened at a fair price (spot is within that of the block-open tick) and by `maxDeviation` otherwise (spot is within that of the feed and of the truncated tick); per epoch by `rebalanceBudget`. Worked bound for the demo mandate (`intraBlockDelta` 20, `maxDeviation` 100, `minWidth` 120, budget 4), as loss in bps of the redeployed position's value, ignoring the 0.3% pool fee the backrunner pays:

  | Gap at the rebalance | Price gap | Narrowest range, worst aligned placement | Fixture's 1,200-tick range, centred | Per epoch (4 rebalances, narrowest range) |
  |---|---|---|---|---|
  | `intraBlockDelta`, 20 ticks | 0.20% | 1.7 bps | 0.17 bps | 6.7 bps |
  | `maxDeviation`, 100 ticks | 1.00% | 41.6 bps | 4.2 bps | 166 bps |

  For any range the ceiling is the price gap on the inventory that changes hands, 1 - 1.0001^-gap of it: 20 bps at 20 ticks, 99.5 bps at 100. Tighter `intraBlockDelta`, `maxDeviation`, a wider `minWidth` or a smaller budget all shrink it. Ordinary LVR between rebalances is not part of this number; Par-lite scores it against HODL.
- We accept that the owner can lift a guardian pause without a timelock in exchange for a pause that no queued proposal can undo. Unpausing restores the mandate LPs already accepted and nothing more.
- We accept that a guardian `tighten` throws away an unrelated pending proposal, which the owner must re-propose and the LPs wait out again, in exchange for `executeMandate` never discarding a tightening.
- We accept that the curator cannot pick the best venue per trade in exchange for LPs knowing the venue and no per-call key validation.
- We accept that a dead oracle or a lost owner key means deploying a new Charter and migrating (and the constructor reads the feed, so a Charter cannot be deployed against a dead one) in exchange for the pool, the feed and the exit window never changing under LPs.
- We accept a one-slot `TickTrail` with no TWAP windows in exchange for one SSTORE per block in `beforeSwap` and no `afterInitialize` flag.
- We accept that a depositor is benchmarked against the tenure's basket per share, struck before they joined (no equalization), and that an epoch's record, fee rate, cap terms and end are fixed at its open, in exchange for a `Tenure` and an `EpochState` that deposits, withdrawals and mandate changes never touch. A depositor who joins while the ratio is below the mark gets the recovery to the mark without a fee. One who joins after an unpaid gain is charged on the next new high as if they had shared it.
- We accept that the gallery stubs are integration tests whose numbers will need tuning as bodies land, in exchange for tests that survive any refactor behind `ICharter`.

## Alternatives considered

- **Inherit OpenZeppelin `BaseCustomAccounting` and `BaseOracleHook`.** It hides the add/remove unlock and gives a TWAP ring. It lost because its unlock callback knows one operation and Charter has five, so rebalance, the swap leg and fee collection would go around the base class. Its public `addLiquidity` / `removeLiquidity` take ticks, salts and deadlines that mean nothing to a Charter LP, and the oracle base needs the `afterInitialize` flag and a 65,535-slot array. More surface exposed, less of Charter's complexity hidden.
- **Thin hook plus a separate vault (and a separate track-record registry).** The hook would keep the gates and the trail; a vault would hold shares, the mandate and Par-lite. It buys bytecode headroom and a record that could span pools. It lost because the position owner must be the hook, so the vault would have to drive the hook for every liquidity move: two contracts writing one invariant, a new authorization edge, and callers holding two addresses. External libraries give the headroom without splitting state.
- **NAV-priced shares (ERC-4626 style, single-asset deposits at the oracle).** A simpler caller experience: one token in, shares out. It lost because it puts a price in the mint path. A wrong or lagging feed then misprices shares, which is the Gamma class arriving through the oracle, and deposits would share a failure mode with settlement. In-kind slices expose two amounts to the caller and hide no price dependency.
- **Per-field guardian and owner setters.** A smaller call for each change. It lost because every setter needs its own "is this tighter" rule and its own timelock bookkeeping, and a new mandate field needs a new function. One `Mandate` value with `tightens` states the rule once.

## Open questions and risks

- Settled: the filled-in hook fits under the legacy pipeline. From 28,324 bytes with every body in Charter: linking `MandateLib`'s four rules gave 26,734; moving the rebalance's snapshot and unlock body, `modify` and `settleClaims` into a linked `RebalanceLib` gave 23,773 (the oracle-tick conversion alone, `getTickAtSqrtPrice`, was 852 bytes that only `rebalance` used); moving the field-by-field `store` into `MandateLib` gave 23,248, 1,328 under the limit. via-IR was not needed, so builds stay at about 6 s and `OraclePrice`'s staleness test is untouched. Tests (`deployCodeTo`, `type(Charter).creationCode`), the hook-address miner and `script/00_DeployHook.s.sol` all link the two libraries; forge deploys them first.
- Should `withdraw` try a best-effort settlement (try/catch) once `endsAt` has passed, so an LP leaving after an epoch ended but before anyone settled still pays that epoch's fee? It would narrow the accepted leak to the window before `endsAt`.
- Settled: the mark is on NAV relative to a HODL basket fixed for the tenure, not on NAV per share (see [Par-lite](#par-lite-a-relative-high-water-mark)). Open: should a fee paid at a ratio peak be partly held back (escrowed for some epochs) so that a later reversal claws it back? And should a curator who returns keep their last tenure's mark?
- Currency1 is the numeraire. On Unichain ETH/USDC that is USDC. Should the numeraire be a binding for pairs where the quote token sorts first?
- Should the deviation gate check both the external feed and the truncated tick, as sketched, or the feed only? And is `MAX_STEP = 50` ticks per observed block the right pace?
- When the mandate names a new curator mid-epoch, the running epoch's record and fee go to the curator at its open, at that epoch's rate. Should `executeMandate` close the epoch instead, at the cost of needing a live oracle to change the mandate?
- The pool opens at the oracle price, but while it holds no liquidity (before the first deposit, or after `pullToIdle`) anyone can move spot for free, and the curator must move it back inside the gate before deploying. Is a zero-cost nudge in the curator's own transaction acceptable for the demo? A spot pushed before the first deposit does not misprice it: the range was fixed at the opening tick, so the deposit goes in single-sided and the pusher can only trade back through the range at the range's prices.
- The venue's hooks run arbitrary code during the swap leg. The lock, the PoolManager's single unlock and the `beforeSwap` guard keep that code out of Charter (see "Nothing re-enters a Charter op"), and `maxLossBps` bounds what a hook's own fee or delta can take. A hooked venue stays allowed; a hookless one is still the safer mandate.
- `drawdown` is the ratio below the tenure's relative mark at close, not the worst point inside the epoch. Is the end-of-epoch figure enough for the track record?
- First-deposit share count: `sqrt(amount0 * amount1)` with a fallback for a single-sided seed, or something simpler?
- `owner`, `guardian` and `timelock` are immutable. The demo wants a timelock of minutes; is a second deployment with a short timelock acceptable for the video?

## Next implementation step

Every entry point is filled in and Charter fits. Next: the real-price replay (`replay/`) against the filled-in vault, then the README threat model, which carries the two residuals above (claims donations, the backrun bound) with their numbers.
