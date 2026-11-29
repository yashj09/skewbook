# SkewBook — Self-Rebalancing Curated Market Making on Uniswap v4

SkewBook is pivoting this repository (`yashj09/skewbook`) from Charter into an Avellaneda–Stoikov curated market-making hook for Uniswap v4 (`beforeSwapReturnDelta` `NoOp` curve + Pyth pull oracle with truncated TWAP fallback + Unichain 200ms `FlashblockNumber` realized volatility).

## Partner & Library Credits

- `lib/uniswap-hooks`: OpenZeppelin Uniswap v4 Hooks (`BaseCustomCurve`, `BaseCustomAccounting`, `BaseHook`, `CurrencySettler`) and OpenZeppelin Contracts v5.5.0 (`ReentrancyGuardTransient`, `EIP712`, `ECDSA`)
- `lib/v4-template` / `v4-core` / `v4-periphery`: Uniswap v4 PoolManager, PositionManager, V4Quoter, StateView
- `lib/hookmate`: Canonical v4 addresses and test deployment helpers
- `replay/data/`: 160,472 Unichain mainnet ETH/USDC 0.05% pool `Swap` events preserved from earlier UHI11 work in this repository
