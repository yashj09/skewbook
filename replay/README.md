# Replay data: Unichain ETH/USDC v4 swaps

Reproduce (stdlib Python 3.9+, public RPC, no keys; about 10 min per command, both resume if interrupted):

    python3 -I replay/pull_swaps.py discover --to-block 64196998 --days 7 --out replay/data/discover-63592198-64196998.json
    python3 -I replay/pull_swaps.py pull --pool 0x3258f413c7a88cda2fa8709a589d221a80f6574f63df5a5b6774485d8acc39d9 --to-block 64196998 --days 7

The pull writes `data/3258f413-63592198-64196998.csv` (sorted by block and log index) and a `.meta.json` with the pool key, block and time range, and the CSV's sha256. The same range always gives byte-identical output. `amount0`/`amount1` are the swapper's deltas (negative means paid into the pool), despite the `IPoolManager` natspec. currency0 is native ETH (18 decimals) and currency1 is USDC (6 decimals). Price in USDC per ETH is `(sqrt_price_x96 / 2**96)**2 * 1e12`.

## Pool selection

Window: blocks 63592198 to 64196998 (2026-11-10 19:55:57 to 2026-11-17 19:55:57 UTC, chain 130; the end was the finalized block when the pull ran). USDC is Circle's native `0x078D782b760474a361dDA0AF3839290b0EF57AD6` (from Circle's contract-address page, and `symbol()` on chain). `discover` counted all 481,425 PoolManager `Swap` logs in the window across 248 pools. It resolved keys for the top 40 through `PositionManager.poolKeys`, checking each id by rehashing the key. It also checked the hookless ETH/USDC ids at the common fee tiers. Any ETH/USDC pool it missed has at most 764 swaps.

| Pool id | Fee | Tick spacing | Hooks | Swaps |
|---|---|---|---|---|
| `0x3258f413…c39d9` **(chosen)** | 500 | 10 | none | 76,802 |
| `0x9bdd7251…396bd` | 100 | 1 | none | 7,461 |
| `0x25939956…0b37c` | 3000 | 60 | none | 4,951 |
| `0x2289791a…00357` | dynamic | 10 | `0x2016c0e4…a40c0` | 1,914 |
| `0x20947aa5…5d90a0` | 10000 | 200 | none | 109 |
| three more ids | 50, 5, 1 | 1 | none | 0 |

Full ids are in `data/discover-63592198-64196998.json`.
