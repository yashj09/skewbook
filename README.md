# Charter

Curated liquidity on Uniswap v4 that pays the curator only for beating HODL.

Charter is a hook that opens its own pool and is its only LP. LPs deposit into the hook and hold ERC-6909 shares. A curator moves the hook's liquidity inside an on-chain mandate. The curator is paid a performance fee only on NAV per share above both their high-water mark and the value of simply holding, and builds a per-epoch track record on-chain. LPs can always withdraw, with no fee.

**Status: design sketch.** Types, signatures and module boundaries are in place. Every non-trivial body reverts `NotImplemented()`. Read [DESIGN.md](DESIGN.md) first.

## Build and test

```
forge build
forge test
```

The flag, pool-binding and sole-LP tests pass. Everything else fails with `NotImplemented()` until the sketch is filled in.

## Scripts

- `script/00_DeployHook.s.sol` mines the hook address and deploys Charter. The constructor opens the pool at the oracle price.
- `script/01_Deposit.s.sol` makes the first deposit.
- `script/03_Swap.s.sol` swaps through the router.
- `script/testing/00_DeployV4.s.sol` deploys v4 to a local anvil.

## Partner integrations

No partner integrations.

## Credits

- Scaffold, test utilities and scripts: [uniswapfoundation/v4-template](https://github.com/uniswapfoundation/v4-template).
- `BaseHook`: [OpenZeppelin uniswap-hooks](https://github.com/OpenZeppelin/uniswap-hooks) v1.2.1. `TickTrail` follows the truncation idea of its `BaseOracleHook` and `Oracle` library, and uses no code from either.
- Router interfaces and address constants: [hookmate](https://github.com/akshatmittal/hookmate).
- ERC-6909, `HookMiner` and pool libraries: Uniswap v4-core and v4-periphery.
