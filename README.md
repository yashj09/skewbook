# Charter

Curated liquidity on Uniswap v4 that pays the curator only for beating HODL.

Charter is a hook that opens its own pool and is its only LP. LPs deposit into the hook and hold ERC-6909 shares. A curator moves the hook's liquidity inside an on-chain mandate. The curator is paid a performance fee only on new highs of NAV relative to simply holding the basket the vault had when their tenure began. Each fee is held in escrow for a few epochs, and the part of it whose gain the vault gives back in that time is burned. The curator builds a per-epoch track record on-chain. LPs can always withdraw, with no fee.

On a replayed week of real Unichain ETH/USDC swaps, every Charter fee was paid at a day-1 or day-2 peak and burned by day 4, when every vault had fallen behind HODL; see [replay/BACKTEST.md](replay/BACKTEST.md).

**Status: contracts filled in and reviewed.** Every entry point is implemented and tested, including the fixes from an adversarial review and an invariant suite. Read [DESIGN.md](DESIGN.md) first.

## Build and test

```
forge build
forge test
```

Every suite passes, including the invariant suite under `test/invariant/`. Charter links two libraries, `MandateLib` and `PositionLib`; forge deploys and links them in tests and scripts. `forge build --sizes` puts Charter at 22,048 bytes, 2,528 under the EIP-170 limit.

## Threat model

What an LP is exposed to, with the bound on the demo mandate (`maxDeviation` 100 ticks, `intraBlockDelta` 20, `minWidth` 120, `rebalanceBudget` 4, `maxLossBps` 50, `settlementGrace` 1 hour). DESIGN.md has the derivations.

- **Exit.** `withdraw` reads no oracle, pause flag, pending mandate or deadline, and no role can stop it. The invariant suite has every holder withdraw everything after every step of random sequences that pause, propose, stale the feed and move prices.
- **Share pricing.** Shares are in-kind slices; pool spot never prices one. Every deposit reverts unless spot is within `maxDeviation` of the feed. The first deposit, whose split between position and idle is set at spot, can still be sandwiched inside that gate: 0.19 bps of a balanced first deposit (0.47 bps before the pool fee the back-runner pays).
- **Rebalance backrun.** At most 1.7 bps per rebalance on the narrowest range when the block opened fair, 41.6 bps otherwise, and 166 bps per epoch. With nothing in range at spot only the feed gate binds, so the 41.6 bps row costs a griefer or a colluding curator nothing to reach.
- **Swap-leg bleed.** Each leg may lose up to `maxLossBps` of what it trades at the oracle, so at most `rebalanceBudget x maxLossBps` of NAV per epoch: about 2%. With the backrun, a colluding curator's worst epoch is about 3.7%. Par-lite never pays the curator for it.
- **Settlement timing.** Whoever settles picks the closing price within the 1-hour grace. A settlement after it claws back but pays no fee, releases no vested fee and earns no AUM-cap step, so delay only costs the curator.
- **Capacity.** The AUM cap grows one step per on-time epoch whose NAV-over-HODL ratio rose; an idle vault earns none. A curator can still buy a step with a donation of PoolManager claims worth more than the epoch's shortfall, paid to the LPs.
- **Curator rotation.** One timelocked mandate change naming a fresh address resets a curator's carried loss against HODL. The fresh address starts with the base cap and no record; the owner proposes it and LPs have the timelock to leave.
- **Library code.** Charter's bytecode fixes only its two libraries' addresses. Check the code at them against the hashes in DESIGN.md (Tradeoffs) before trusting a deployment.
- **Tokens.** Plain ERC-20s only. A fee-on-transfer or otherwise short-delivering token makes the deposit revert.
- **Demo oracle.** The Unichain Sepolia demo uses a `MockOracle`, whose price its deployer sets. The deploy script refuses one on any chain but a local anvil unless `CHARTER_ALLOW_MOCK_ORACLE=1`, and logs it as demo-only.

## Scripts

- `script/00_DeployHook.s.sol` mines the hook address and deploys Charter. The constructor opens the pool at the oracle price. Off a local anvil it needs `CHARTER_ORACLE`, or `CHARTER_ALLOW_MOCK_ORACLE=1` for a labelled demo on a `MockOracle`; `CHARTER_TIMELOCK` must fit 32 bits and be at least 60 seconds.
- `script/01_Deposit.s.sol` makes the first deposit.
- `script/03_Swap.s.sol` swaps through the router.
- `script/testing/00_DeployV4.s.sol` deploys v4 to a local anvil.
- `script/demo/DeployDemo.s.sol` and `script/demo/gallery.sh` deploy the labelled Unichain Sepolia demo and run the attack gallery as real transactions; see [deployments/README.md](deployments/README.md).

## Partner integrations

No partner integrations.

## Credits

- Scaffold, test utilities and scripts: [uniswapfoundation/v4-template](https://github.com/uniswapfoundation/v4-template).
- `BaseHook`: [OpenZeppelin uniswap-hooks](https://github.com/OpenZeppelin/uniswap-hooks) v1.2.1. `TickTrail` follows the truncation idea of its `BaseOracleHook` and `Oracle` library, and uses no code from either.
- Router interfaces and address constants: [hookmate](https://github.com/akshatmittal/hookmate).
- ERC-6909, `HookMiner` and pool libraries: Uniswap v4-core and v4-periphery.
