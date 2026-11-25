# Charter attack gallery: Unichain Sepolia

Every row is a real transaction on Unichain Sepolia (chain 1301); click a hash to open it on
Uniscan. Attacks were sent with an explicit gas limit, so they were mined and failed on chain.

- Network: Unichain Sepolia
- Charter: `0x71BF2e19C16d7456857F8F6DC9ea241Bd3072A80` (hook, vault and ERC-6909 share token)
- Demo tokens (worthless, mintable by anyone): `0x0aFaaD3a00873DF81FAA77d824F258F42E9e17aa`, `0x295f8224511aaB16E4F2B56bA2AcCB6497fe9bEB`
- Oracle: `0xB35c871D547cF1750E1569Db7d56F41f45DCB6Dc`, a **demo-only MockOracle** whose price the deployer sets. It stays at 1:1 (tick 0) throughout.
- Owner, guardian and LP: the deployer EOA `0xcD00AF5E429E56296ab6947ad07113d6d2116247`. Curator: DemoDesk `0x4cD4E157D78E7faDE3d977CcE800765300608fdB`, a contract only the deployer can call.
- Mandate: cooldown 15s, rebalance budget 2, maxDeviation 100 ticks, intraBlockDelta 20 ticks, maxLossBps 50, epoch 360s, settlement grace 300s, timelock 60s.

| Step | Action | Expected | Tx | Status | Revert (decoded) | As expected |
| --- | --- | --- | --- | --- | --- | --- |
| setup | Deployer funds a throwaway address `0x33259B2E13C19572838c29E6C1986F1dA4802a76` (no role) for the permissionless calls | success | [`0x9a0875d1…`](https://sepolia.uniscan.xyz/tx/0x9a0875d104e44f5ed5da74a4ddd3ccc5d75db007b9456800bfe409eb8247540e) | success (1) |  | yes |
| a.1 | Trader (DemoDesk) pushes Charter's spot to tick 150, 150 ticks off the feed | success | [`0x04615f05…`](https://sepolia.uniscan.xyz/tx/0x04615f05a136c68144b81564e1dd2158665a9e0d1750d6245038a954ae5b6635) | success (1) |  | yes |
| a.2 | LP deposits 10 + 10 at the pushed spot | revert OracleDeviation | [`0xf81e9c28…`](https://sepolia.uniscan.xyz/tx/0xf81e9c283ab81c818fab59e7ffef57948587a1bb8ec8310eeff5e354a7553a83) | reverted (0) | `OracleDeviation(spotTick: 150, referenceTick: 0, maxDeviation: 100) (replayed)` | yes |
| a.3 | Trader unwinds spot back to the feed | success | [`0xe8c766b1…`](https://sepolia.uniscan.xyz/tx/0xe8c766b18806a09271476b3d8867041e18435ff538a7a57ee9ee1a53b83e02e6) | success (1) |  | yes |
| b | Curator re-ranges to [-600, 600] and sells 0.1 token0 on the venue pool | success | [`0xc64fff3c…`](https://sepolia.uniscan.xyz/tx/0xc64fff3c5fea9ca054da881fd87a7e19cb139de1b224387a43e864cf77764f8b) | success (1) |  | yes |
| c | Curator sells 40 token0 into the 100-liquidity venue pool (about 29% price impact) | revert MaxLoss | [`0xabc1c366…`](https://sepolia.uniscan.xyz/tx/0xabc1c366e7d1cfdc593f1aa2c5d3126622fa17c3f53031e85db6c2a3420d173d) | reverted (0) | `MaxLoss(valueIn: 40000000000000000000, valueOut: 28512345906855188965, maxLossBps: 50) (replayed)` | yes |
| d.1 | Trader pumps Charter's spot to tick 150 | success | [`0xdba43952…`](https://sepolia.uniscan.xyz/tx/0xdba43952fd321a9df564d8a2117a634dec5e25a5dc7e995d1ead5ca6667171fc) | success (1) |  | yes |
| d.2 | Curator rebalances around the pumped spot, in a later block | revert OracleDeviation | [`0x96acddf0…`](https://sepolia.uniscan.xyz/tx/0x96acddf0a094f10ec1ba70334f8a1295fb7c4afbaf0ea52945ee03236e5c001c) | reverted (0) | `OracleDeviation(spotTick: 150, referenceTick: 0, maxDeviation: 100) (replayed)` | yes |
| d.3 | Trader unwinds spot back to the feed | success | [`0x2be4f445…`](https://sepolia.uniscan.xyz/tx/0x2be4f445c01228dd322d39a9dddfca65c093d4686f5941c67fb06ea85384ca0b) | success (1) |  | yes |
| e.1 | Curator pushes spot 40 ticks and rebalances in the same transaction (DemoDesk.moveThenRebalance) | revert IntraBlockMove | [`0x1b656d23…`](https://sepolia.uniscan.xyz/tx/0x1b656d23c459bbda329901e179afc834533bee00c8998780aa71e57c1fe9931a) | reverted (0) | `IntraBlockMove(spotTick: 40, blockOpenTick: -1, intraBlockDelta: 20) (replayed)` | yes |
| e.2 | Control: the same rebalance with no push in its block | success | [`0xc97aa963…`](https://sepolia.uniscan.xyz/tx/0xc97aa963ea0d59fc822e954b86014b9600012279004fd69243971642e67cc805) | success (1) |  | yes |
| f | Curator rebalances a third time this epoch (budget 2) | revert Budget | [`0x3148191d…`](https://sepolia.uniscan.xyz/tx/0x3148191d6bb6ae9c45f32e16ee214e0f191149b3f2b68bdc3ccee70750721339) | reverted (0) | `Budget(used: 2, budget: 2) (replayed)` | yes |
| g.1 | Guardian pauses the curator | success | [`0xe4817387…`](https://sepolia.uniscan.xyz/tx/0xe481738701e1c3428ecba6f829a3289d5554ba5f9cb5d6f1c5959038ec8f8331) | success (1) |  | yes |
| g.2 | Curator tries to rebalance while paused | revert CuratorIsPaused | [`0x153c8185…`](https://sepolia.uniscan.xyz/tx/0x153c818592835d73156ed997d14aa400cdf43079075ec47425edf0b26c39531e) | reverted (0) | `CuratorIsPaused (replayed)` | yes |
| g.3 | LP withdraws 10% of their shares while the curator is paused | success | [`0x29b3ad0d…`](https://sepolia.uniscan.xyz/tx/0x29b3ad0da431bf6b717b54749b47cc4041dfbcdf72b6761a2c967e8838fcc380) | success (1) |  | yes |
| g.4 | Owner lifts the pause | success | [`0xb9107b94…`](https://sepolia.uniscan.xyz/tx/0xb9107b9419458eb3f2968b09da857b4a70bee5be3ab2cc4ce800d6ad4c46bc00) | success (1) |  | yes |
| h.1 | Owner proposes a looser mandate (maxLossBps 50 -> 5000, maxDeviation 100 -> 5000) | success | [`0xe7140a54…`](https://sepolia.uniscan.xyz/tx/0xe7140a5432a22888e15cd35327fee2b5aad389ccbd8451815500f6885eb0cb27) | success (1) |  | yes |
| h.2 | Anyone executes it at once | revert TimelockActive | [`0x1a2be0c7…`](https://sepolia.uniscan.xyz/tx/0x1a2be0c7dafff32cd6fcec028bf793ecf33144474313da8afa6270c6d7babbf5) | reverted (0) | `TimelockActive(executableAt: 1795631487) (replayed)` | yes |
| h.3 | LP withdraws another 10% during the timelock, under the terms they agreed to | success | [`0xf3006d5d…`](https://sepolia.uniscan.xyz/tx/0xf3006d5d9ac3062604094b2113262c3a14042cfc0bb08ba972b98fc9e94c9002) | success (1) |  | yes |
| h.4 | Anyone executes the mandate after the timelock | success | [`0x86ed47b9…`](https://sepolia.uniscan.xyz/tx/0x86ed47b921474d8fd6d1e89d48540daf28aad6efbd554e60da93ba9d625b0768) | success (1) |  | yes |
| h.5 | Guardian tightens straight back to the agreed mandate | success | [`0xf39998e0…`](https://sepolia.uniscan.xyz/tx/0xf39998e0947dc6b881d5dfddc3d3f4d77a71d484f6e52ec7953e8378b51c7b0b) | success (1) |  | yes |
| i | A throwaway address with no role settles the epoch | success | [`0x0c4ddabc…`](https://sepolia.uniscan.xyz/tx/0x0c4ddabc1cb5f5cb0c81ab13cbe6a6b9d582e2b8a9257994269d5d160405e886) | success (1) |  | yes |

## Notes

- Step a: DeployDemo already made the first deposit, so the vault is seeded. Step a shows the same gate on a seeded vault: every deposit reverts unless spot is within maxDeviation of the feed. Pushing a seeded pool costs the pusher real tokens, paid to the vault.
- Step e: on a 1-second chain an EOA cannot place a swap and a rebalance in the same block on purpose, so the curator is DemoDesk, a contract the deployer operates, and e.1 does the push and the rebalance in one transaction. 40 ticks is inside maxDeviation (100) of the feed, so only intraBlockDelta (20) stops it. The whole transaction reverts, the push with it.

Gas used by the gallery: 3080540 over 22 transactions (0.000002610093458710 ETH including any L1 data fee).

## After settlement (cast calls)

`trackRecord(curator)`: one entry per settled epoch, (fees, navEnd, hodlEnd, alpha, ratioChange, drawdownBps, feePaid), values in token1 wei at the oracle:

```
[(169995867474636754, 160135876853760009390, 160000000000000000399, 135876853760008991, 849230336000056, 0, 27175370752001792)]
```

`escrow()`: fee tranches held for curators, (curator, epoch, vestsAt, shares, m0, m1):

```
[(0x4cD4E157D78E7faDE3d977CcE800765300608fdB, 0, 2, 13578460383621738, 999830298048844989, 1000679384268800045)]
```

`balanceOf(charter, SHARES)`, the fee shares Charter holds in escrow: 13578460383621738

`tenure()`, ((basket amount0, amount1, shares), relativeHighWaterMark, ratioAtOpen):

```
(99999999999999999999, 99999999999999999999, 100000000000000000000)
1000679384268800045
1000679384268800045
```
