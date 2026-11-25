# Charter demo deployments

Charter's demo on Unichain Sepolia (chain 1301): one script deploys a complete, labelled demo, and a second runs the attack gallery as real transactions, so that each attack shows on [sepolia.uniscan.xyz](https://sepolia.uniscan.xyz) as a failed transaction that Charter refused.

**Everything here is a demo.** Do not send real assets to these contracts.

- **The oracle is a `MockOracle`.** Its price is whatever the deployer sets, and Charter values the vault, gates deposits and settles epochs at that price. The deploy script refuses to bind a mock unless `CHARTER_ALLOW_MOCK_ORACLE=1` is set, and logs the binding as demo-only. The price stays at 1:1 (tick 0) for the whole gallery.
- **The two tokens are worthless.** They are solmate `MockERC20`s named "Charter Demo Token A/B (worthless)", and anyone can mint them.
- **One EOA holds every role.** The deployer is the owner, the guardian, the oracle's owner and the LP. The curator is `DemoDesk` (`script/demo/DemoDesk.sol`), a contract that only the deployer can call. It forwards rebalances and pushes spot with its own demo tokens. It exists for step (e): on a 1-second chain an EOA cannot reliably put a swap and a rebalance in the same block, so `DemoDesk.moveThenRebalance` does both in one transaction.

## Files

| File | What it is |
| --- | --- |
| `script/demo/DeployDemo.s.sol` | Deploys the demo tokens, the MockOracle, DemoDesk, the two linked libraries, Charter at a mined hook address, and a hookless venue pool (fee 500, spacing 10) with full-range liquidity. It then makes the first deposit (100 + 100) at the oracle price. |
| `script/demo/gallery.sh` | Runs the gallery against a deployment file and writes `<name>-gallery.md`. |
| `unichain-sepolia.json`, `unichain-sepolia-gallery.md` | The real deployment and its gallery, once someone runs them. |
| `fork-rehearsal.json`, `fork-rehearsal-gallery.md` | A **local anvil fork rehearsal**. None of its addresses or hashes exist on the real chain. |

The deploy script names its output `fork-rehearsal` when the RPC answers `anvil_nodeInfo` and `unichain-sepolia` otherwise. Set `DEMO_DEPLOYMENT=<name>` to override the name. `gallery.sh` picks the matching file the same way, or takes a path as its argument.

## Environment

| Variable | Used by | Meaning |
| --- | --- | --- |
| `PRIVATE_KEY` | both | The deployer's key. Pass it to forge with `--private-key`. The gallery reads it from the environment and refuses a key that is not the deployer in the JSON. |
| `CHARTER_ALLOW_MOCK_ORACLE=1` | DeployDemo | Required. Acknowledges that the demo binds a MockOracle. |
| `RPC_URL` | gallery.sh | The RPC to send to. Pass the same URL to forge with `--rpc-url`. |
| `DEMO_DEPLOYMENT` | DeployDemo | Optional. Overrides the output name. |

## The demo mandate

The mandate keeps the price gates of the test fixture and shortens every timer so that the gallery fits in one sitting:

- Cooldown 15 s, rebalance budget 2 per epoch, epoch 6 minutes.
- `maxDeviation` 100 ticks, `intraBlockDelta` 20 ticks, `maxLossBps` 50, widths 120 to 12,000.
- Timelock 60 s, the minimum Charter accepts.
- `vestEpochs` 2.
- Settlement grace 5 minutes. The minimum is 1 second, but a settlement sent over a public RPC a few seconds after the epoch ends would then always be late, and a late settlement pays no fee. Five minutes keeps the fee escrow visible.

## Rehearse on a local fork

Use anvil's first default account. It is funded on the fork.

```sh
anvil --fork-url https://sepolia.unichain.org --chain-id 1301 --block-time 1 --port 8547 &

export RPC_URL=http://127.0.0.1:8547
export PRIVATE_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80  # anvil account 0
export CHARTER_ALLOW_MOCK_ORACLE=1

forge script script/demo/DeployDemo.s.sol --rpc-url "$RPC_URL" --private-key "$PRIVATE_KEY" --broadcast
script/demo/gallery.sh
```

`--block-time 1` mines a block every second, as Unichain does, so that each transaction gets its own block.

## Run on Unichain Sepolia

Fund the deployer with Unichain Sepolia ETH first. [Cost](#cost) gives the amount.

```sh
export RPC_URL=https://sepolia.unichain.org
export PRIVATE_KEY=0x...   # the deployer
export CHARTER_ALLOW_MOCK_ORACLE=1

forge script script/demo/DeployDemo.s.sol --rpc-url "$RPC_URL" --private-key "$PRIVATE_KEY" --broadcast --slow
script/demo/gallery.sh
```

Run the gallery right after the deploy. It needs one epoch with an unspent budget and about 4 minutes left in it. Otherwise it waits for the running epoch to end and settles it first, which shows as step 0. You can run it again later, against the same deployment, in the same way.

## What the gallery does

Each row of `<name>-gallery.md` is one transaction: the action, the expected outcome, the hash, the receipt status, the decoded revert and whether the outcome matched. The script sends each attack with an explicit gas limit, so no simulation stops it. The attack is mined and fails on chain. The script reads the revert data from the node's call tracer and decodes it against the error selectors in the build artifacts. If the node has no tracer, the script replays the call with `eth_call` on the state of the block before. The error is the same, but arguments that depend on the block, such as a block-open tick, can differ, so the row is marked "(replayed)".

| Step | Shows |
| --- | --- |
| a | A trader pushes spot 150 ticks off the feed, and a deposit then reverts `OracleDeviation`. The deploy already made the first deposit, so this is the same gate on a seeded vault. |
| b | A rebalance with a sane swap leg (0.1 token0 on the venue) succeeds. |
| c | A fat-finger swap leg (40 token0 into the thin venue) reverts `MaxLoss`. |
| d | A pump to tick 150, then a rebalance in a later block, reverts `OracleDeviation`. |
| e | A 40-tick push and a rebalance in one transaction reverts `IntraBlockMove`. The same rebalance with no push in its block then succeeds. |
| f | A third rebalance in an epoch with a budget of 2 reverts `Budget`. |
| g | The guardian pauses the curator. The curator's rebalance reverts `CuratorIsPaused`, the LP's withdrawal succeeds, and the owner unpauses. |
| h | The owner proposes a looser mandate. Executing it at once reverts `TimelockActive`. The LP withdraws during the timelock. After the timelock, execution succeeds, and the guardian then tightens back to the agreed mandate. |
| i | After the epoch ends, a throwaway address with no role settles it. The report appends the curator's track record, the fee escrow and the tenure, read with `cast call`. |

The throwaway address is a fresh key that the gallery creates and funds with a little ETH from the deployer. The script never prints or stores the key, so any dust left at that address is lost.

## Cost

Measured on the fork rehearsal. Unichain Sepolia's L1 data fee for this much calldata is under 0.0000001 ETH, so it is left out.

| Part | Transactions | Gas |
| --- | --- | --- |
| DeployDemo | 19 | 14,404,726 |
| gallery.sh | 22 | 3,080,564 |
| Total | 41 | 17,485,290 |

At 0.0015 gwei, the Unichain Sepolia gas price on 2026-11-22, the total is 0.0000262 ETH, or 0.0000787 ETH with a 3x margin. The gallery also sends 3,000,000 gas' worth at 5x the current price (0.0000225 ETH at 0.0015 gwei, at least 0.00001 ETH) to the throwaway address. Fund the deployer with 0.0002 ETH or more. If the gallery has to roll into a fresh epoch, or you run it again, add about 3,100,000 gas for each run.

## Sandbox factory

`script/demo/DeploySandbox.s.sol` deploys the `SandboxFactory` and the `OpenProbe` (`script/demo/sandbox/`), then creates and launches one example sandbox that the deployer owns. It writes `<name>-sandbox.json` and leaves `<name>.json` alone. The name follows the same rule as the demo deployment: `fork-rehearsal` on an anvil fork, `unichain-sepolia` otherwise, or `DEMO_DEPLOYMENT`.

The factory deploys Charter creation code with one hash only, so a browser must be able to rebuild that code. Both `--libraries` flags therefore pin Charter to the MandateLib and PositionLib that `unichain-sepolia.json` records. Without the flags forge picks the library addresses itself. Today it picks the same two, because DeployDemo deployed them through the CREATE2 deployer, but the flags do not depend on that. The script stops before it sends anything if:

- the chain is not 1301,
- either library has no code or is not linked into Charter's creation code, or
- the linked creation code, with the live vault's constructor arguments and recorded salt, does not give the live Charter address `0x71BF2e19C16d7456857F8F6DC9ea241Bd3072A80`.

A run without `--broadcast` checks all of this and writes no file. It needs no `CHARTER_ALLOW_MOCK_ORACLE`. Every sandbox binds a `SandboxOracle` that its own owner moves.

Rehearse on a local fork, with anvil's first default account:

```sh
anvil --fork-url https://sepolia.unichain.org --chain-id 1301 --block-time 1 --port 8547 &

export RPC_URL=http://127.0.0.1:8547
export PRIVATE_KEY=0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80  # anvil account 0

forge script script/demo/DeploySandbox.s.sol --rpc-url "$RPC_URL" --private-key "$PRIVATE_KEY" --broadcast --slow \
  --libraries src/libraries/MandateLib.sol:MandateLib:0x0aaDa893cAa9765AA51Ab8CC83b4C3A36d17a6B6 \
  --libraries src/libraries/PositionLib.sol:PositionLib:0x4454314492B758a3a27218fff6E882aa93D5Bc96
```

Run on Unichain Sepolia:

```sh
export RPC_URL=https://sepolia.unichain.org
export PRIVATE_KEY=0x...   # the deployer

forge script script/demo/DeploySandbox.s.sol --rpc-url "$RPC_URL" --private-key "$PRIVATE_KEY" --broadcast --slow \
  --libraries src/libraries/MandateLib.sol:MandateLib:0x0aaDa893cAa9765AA51Ab8CC83b4C3A36d17a6B6 \
  --libraries src/libraries/PositionLib.sol:PositionLib:0x4454314492B758a3a27218fff6E882aa93D5Bc96
```

A `--libraries` build leaves linked artifacts in `out/`. Run a plain `forge build` afterwards, before `forge test` or anything that reads the artifacts.

Measured on the fork rehearsal:

| Transaction | Gas |
| --- | --- |
| Deploy SandboxFactory | 3,857,224 |
| Deploy OpenProbe | 1,352,272 |
| `create()` | 3,441,165 |
| `launch()` | 5,741,660 |
| Total | 14,392,321 |

At 0.0015 gwei the total is 0.0000216 ETH. A visitor's own sandbox is the last two rows: about 9,200,000 gas, or 0.0000138 ETH.
