# SkewBook

A Uniswap v4 pool that rebalances itself.

SkewBook is a v4 hook that prices every swap itself. It starts from an oracle price and leans the quote toward whichever trade brings the vault back to balance. A trade that rebalances the pool gets a better price, and a trade that unbalances it pays more. Liquidity providers never re-centre a range by hand.

- **Live app:** https://skewbook.vercel.app
- **Network:** Unichain Sepolia (chain id 1301)
- **Built for:** Uniswap Hook Incubator, cohort 11 (UHI11)

## How it works

**Pricing.** The hook takes over the swap with `beforeSwapReturnDelta`, so the pool's own curve is not used. Each quote has two parts, following the Avellaneda–Stoikov market-making model:

- **A lean.** The quote moves away from the oracle price in proportion to how lopsided the vault is.
- **A spread.** A resting spread, widened when recent price movement is high. Volatility is tracked per Unichain Flashblock (200 ms).

Large swaps are priced across the inventory change they cause, so a round trip cannot extract value from LPs.

**Price feed.** The oracle price comes from Pyth's ETH/USD pull feed. When that price is too old, the hook falls back to a price it maintains itself, which may move only a limited number of ticks per timestamp.

**Liquidity.** LPs deposit both tokens into the hook and receive shares. Adding or removing liquidity directly on the pool is disabled.

**Roles and limits.** Each pool is created with a set of limits that LPs can read before they deposit.

| Role | Can do | Cannot do |
|---|---|---|
| Curator | Tune lean, spread, the maximum distance from the oracle price, and the largest share of the vault one trade may take, inside the limits | Go outside the limits |
| Guardian | Pause trading and new deposits, tighten parameters | Block a withdrawal |
| Admin | Propose new limits. Tightening is instant, loosening waits out a timelock | Loosen limits without the wait |

A curator can also sign a tuning change off-chain (EIP-712) for anyone to relay.

## Three pools

| Pool | Lean strength | Resting spread | Character |
|---|---|---|---|
| Safe | 0.60 | 0.12% | Leans gently, widest spread, trades least |
| Balanced | 1.00 | 0.09% | The default |
| Aggressive | 1.40 | 0.07% | Leans hard, tightest spread, trades most |

## Results on real swaps

`replay/` replays 160,472 real ETH/USDC swaps from Unichain mainnet through the three pools and three passive Uniswap positions. The two weeks are a sell-off (Nov 10–17, 2026, ETH down 12.4%) and a rally (Nov 21–28, 2026, ETH up 5.7%). Each position starts with $1,000. Figures are dollars ahead of or behind simply holding both tokens at the end of the week.

| Position | Sell-off week | Rally week | Manual re-centres, both weeks |
|---|---|---|---|
| Safe pool | −$1.08 | −$1.60 | 0 |
| Balanced pool | −$2.26 | −$3.41 | 0 |
| Aggressive pool | −$6.14 | −$6.07 | 0 |
| Wide passive, never rebalanced | −$4.25 | +$4.39 | 0 |
| ±5% passive, re-centred daily | −$9.81 | −$49.60 | 11 |
| ±1% passive, re-centred on exit | −$64.72 | −$46.71 | 191 |

What this shows, and what it does not:

- No pool beat simply holding in either week. The worst shortfall was $6.14 per $1,000.
- The pools stayed far closer to holding than the two actively managed passive positions, with no manual work.
- A wide passive position beat all three pools in the rally week.

The replay uses no lookahead, and the Python model is checked against the Solidity math by `test/replay/SkewBookReplay.t.sol`. The method is in [replay/BACKTEST.md](replay/BACKTEST.md), and `./replay/reproduce.sh` rebuilds everything.

## Deployed contracts (Unichain Sepolia)

| Contract | Address |
|---|---|
| Safe pool hook | [`0xe1673D109F3A94861e17b0c087294E8f83d92Ac8`](https://sepolia.uniscan.xyz/address/0xe1673D109F3A94861e17b0c087294E8f83d92Ac8) |
| Balanced pool hook | [`0x9E743e693a50dED63bDD401bfa3E1e592f56AaC8`](https://sepolia.uniscan.xyz/address/0x9E743e693a50dED63bDD401bfa3E1e592f56AaC8) |
| Aggressive pool hook | [`0x60019a3527a75c1107f6c7568EC5ce4e0D926ac8`](https://sepolia.uniscan.xyz/address/0x60019a3527a75c1107f6c7568EC5ce4e0D926ac8) |
| Factory | [`0x13FB61AC251334E528E245c912951a6a3F40A05e`](https://sepolia.uniscan.xyz/address/0x13FB61AC251334E528E245c912951a6a3F40A05e) |
| Router | [`0xB1Ab6a2Ca035ECD56E8B2074B91541835B838C03`](https://sepolia.uniscan.xyz/address/0xB1Ab6a2Ca035ECD56E8B2074B91541835B838C03) |
| Pyth oracle adapter | [`0x6D718a64A2D36Dc77431dA9d432D538631a57554`](https://sepolia.uniscan.xyz/address/0x6D718a64A2D36Dc77431dA9d432D538631a57554) |
| Faucet | [`0xcc8499d3724Ae72077DCA730834dd132763FF0c6`](https://sepolia.uniscan.xyz/address/0xcc8499d3724Ae72077DCA730834dd132763FF0c6) |
| Demo WETH | [`0xd279dB4467E6E59EFB4925969D32411A7D3B8945`](https://sepolia.uniscan.xyz/address/0xd279dB4467E6E59EFB4925969D32411A7D3B8945) |
| Demo USDC | [`0x5a513d1A2e5E14e4e594c484bc43567F3b0Be992`](https://sepolia.uniscan.xyz/address/0x5a513d1A2e5E14e4e594c484bc43567F3b0Be992) |

The full record, including pool ids and keys, is in [deployments/unichain-sepolia.json](deployments/unichain-sepolia.json). Deployment steps are in [deployments/README.md](deployments/README.md).

## The app

Two pages, in light or dark:

- **Landing (`/`):** the idea as one control you can drag, the replay results, and the safety rules.
- **App (`/app`):** one card. **Swap** trades ETH and USDC and shows how the price compares with a normal pool. **Pool** deposits and withdraws. Pick the pool (Safe, Balanced or Aggressive) in the card.
- **Curator (`/curator`):** tune a pool inside its limits, pause it, or try to break the rules.

The header switches between two modes:

- **Demo** runs the real pricing math on simulated funds in the browser. It needs no wallet.
- **Testnet** reads the deployed pools and sends real transactions on Unichain Sepolia. The faucet mints the demo tokens.

## Run it

Contracts (needs [Foundry](https://getfoundry.sh)):

```sh
git clone --recurse-submodules https://github.com/yashj09/skewbook.git
cd skewbook
forge test
```

App (needs Node and pnpm):

```sh
cd app
pnpm install
pnpm dev      # http://localhost:3000
pnpm check    # regenerate contract bindings, typecheck, lint, test, build
```

## Repository layout

| Path | Contents |
|---|---|
| `src/SkewBook.sol` | The hook: pricing, vault shares, roles and limits |
| `src/libraries/ASMath.sol` | The lean, spread and volatility math |
| `src/libraries/CuratorMandateLib.sol` | The limit checks |
| `src/libraries/SkewOracle.sol` | The fallback price |
| `src/oracles/PythOracle.sol` | Pyth adapter |
| `src/SkewBookRouter.sol` | One-transaction swaps and deposits with a Pyth update and token permits |
| `src/SkewBookFactory.sol`, `src/SkewBookFaucet.sol` | Pool creation and the testnet faucet |
| `test/` | Unit, invariant, fork and replay-parity tests |
| `replay/` | Swap data, the backtest and its method |
| `app/` | The Next.js app |

## Tests

- **Contracts:** `forge test` runs 83 tests: 81 pass and 2 are skipped. The invariant suite makes 128,000 calls with no reverts.
- **App:** `pnpm check` runs 63 tests and a production build.

## Known limits

- This is a testnet deployment with demo tokens. The contracts are not audited.
- On testnet, one deployer address holds the admin, curator and guardian roles.
- Pyth's public Hermes endpoint now answers 401 without an API key, so the app sends swaps without a fresh Pyth update, and the hook prices them from its own fallback price. A real swap through the router on the Balanced pool: [`0xd9caa687…`](https://sepolia.uniscan.xyz/tx/0xd9caa687e73594bbfc300a49d1733f8f5faec0ffe5e763f996c27f2f1268306d) (1 WETH in, 1,615.71 USDC out, matching the on-chain quote). The router's `swapExactWithPyth` path is covered by tests, not by a live transaction.
- Demo mode state resets when the page reloads.

## Credits

- [OpenZeppelin Uniswap Hooks](https://github.com/OpenZeppelin/uniswap-hooks) (`BaseHook`, `CurrencySettler`) and OpenZeppelin Contracts (`ReentrancyGuardTransient`, `ECDSA`)
- Uniswap v4 core and periphery (`PoolManager`, `V4Quoter`), and the v4 template
- [hookmate](https://github.com/akshatmittal/hookmate) for canonical v4 addresses
- [Pyth Network](https://pyth.network) for the ETH/USD price feed
- Unichain's `FlashblockNumber` predeploy for sub-block timing

## License

MIT. See [LICENSE](LICENSE).
