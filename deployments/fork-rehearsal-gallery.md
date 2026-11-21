# Charter attack gallery: LOCAL FORK REHEARSAL

**This is a rehearsal on a local anvil fork of Unichain Sepolia, not the real chain.** Every
transaction below was mined by anvil on this machine; none of these hashes exist on
sepolia.uniscan.xyz. The real run writes `deployments/unichain-sepolia-gallery.md`.

- Network: LOCAL ANVIL FORK of Unichain Sepolia (rehearsal; nothing here exists on the real chain)
- Charter: `0x7508e52Dcce3D55e3b62274C58cCde024d18Aa80` (hook, vault and ERC-6909 share token)
- Demo tokens (worthless, mintable by anyone): `0x22753E4264FDDc6181dc7cce468904A80a363E44`, `0xA7c59f010700930003b33aB25a7a0679C860f29c`
- Oracle: `0xfaAddC93baf78e89DCf37bA67943E1bE8F37Bb8c`, a **demo-only MockOracle** whose price the deployer sets. It stays at 1:1 (tick 0) throughout.
- Owner, guardian and LP: the deployer EOA `0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266`. Curator: DemoDesk `0x276C216D241856199A83bf27b2286659e5b877D3`, a contract only the deployer can call.
- Mandate: cooldown 15s, rebalance budget 2, maxDeviation 100 ticks, intraBlockDelta 20 ticks, maxLossBps 50, epoch 360s, settlement grace 300s, timelock 60s.

| Step | Action | Expected | Tx | Status | Revert (decoded) | As expected |
| --- | --- | --- | --- | --- | --- | --- |
| setup | Deployer funds a throwaway address `0xECc4E49Dc140187DEB130971E7EB7F06a2a1f761` (no role) for the permissionless calls | success | `0xe78ded9832c736f4457d289b6761606494293e78a644ab71a771473ffae55ec1` | success (1) |  | yes |
| a.1 | Trader (DemoDesk) pushes Charter's spot to tick 150, 150 ticks off the feed | success | `0x5444e8f59ff4c796e75675bd19a07930f9a12d11d8891460c864a6e5882b338e` | success (1) |  | yes |
| a.2 | LP deposits 10 + 10 at the pushed spot | revert OracleDeviation | `0xfab694a194198daeab70537654b71b640495e99b84a3d9f4b01bdd2122f54093` | reverted (0) | `OracleDeviation(spotTick: 150, referenceTick: 0, maxDeviation: 100)` | yes |
| a.3 | Trader unwinds spot back to the feed | success | `0x942d4758a9ec13cc75ebc2481f839220108dfd5ea35b60096b9a6ebeafca66f7` | success (1) |  | yes |
| b | Curator re-ranges to [-600, 600] and sells 0.1 token0 on the venue pool | success | `0xd233cfd9ca5b2a92f216f5542bb1d55595355fcf98107d11c3e472ef261171cb` | success (1) |  | yes |
| c | Curator sells 40 token0 into the 100-liquidity venue pool (about 29% price impact) | revert MaxLoss | `0x9185928f93824552507ce064085ed00236574f2ceed6ede7412e1d4a52a6e9c6` | reverted (0) | `MaxLoss(valueIn: 40000000000000000000, valueOut: 28512345906855188965, maxLossBps: 50)` | yes |
| d.1 | Trader pumps Charter's spot to tick 150 | success | `0x946128d652500f8da26bd3a7def7907ad1e24dd096b0067d3a399a5ef1bb8809` | success (1) |  | yes |
| d.2 | Curator rebalances around the pumped spot, in a later block | revert OracleDeviation | `0xbeb05d6995cb34e91a3e2d282291fd98dab30b9a224c60598a3f446078b9fccb` | reverted (0) | `OracleDeviation(spotTick: 150, referenceTick: 0, maxDeviation: 100)` | yes |
| d.3 | Trader unwinds spot back to the feed | success | `0xcdd5175d790b22812149bf9fb44db80d7048710efa55e8062a029415aa8c3464` | success (1) |  | yes |
| e.1 | Curator pushes spot 40 ticks and rebalances in the same transaction (DemoDesk.moveThenRebalance) | revert IntraBlockMove | `0x66d441e36142863d34a649d0118640525a7ddf65304f9e4fe43e9cdd80379965` | reverted (0) | `IntraBlockMove(spotTick: 40, blockOpenTick: -1, intraBlockDelta: 20)` | yes |
| e.2 | Control: the same rebalance with no push in its block | success | `0xac53387107af57e8902b2ef302901e766da4be4bcc362bd12444c1539f5bebcb` | success (1) |  | yes |
| f | Curator rebalances a third time this epoch (budget 2) | revert Budget | `0x448e1e06b04421b2936980386b201fa738c5cf323407a38670ed0500463bc4e0` | reverted (0) | `Budget(used: 2, budget: 2)` | yes |
| g.1 | Guardian pauses the curator | success | `0x7f2f136a8615f40720dc50097ad114fbad4f916331107d30eb248e0c3ed42972` | success (1) |  | yes |
| g.2 | Curator tries to rebalance while paused | revert CuratorIsPaused | `0x6873b7138e302296482d6084c1fbb630091bf3ec89a2a6d9d536e43c8628a47c` | reverted (0) | `CuratorIsPaused` | yes |
| g.3 | LP withdraws 10% of their shares while the curator is paused | success | `0x4b332cf1e5f5f792d561db0f54483aca415434279f7ae50f21435a02f27472e4` | success (1) |  | yes |
| g.4 | Owner lifts the pause | success | `0x5ece8ca31d27cfa36e63beeb943daeb88c8fe07de30224481ba00e4a3bbd1826` | success (1) |  | yes |
| h.1 | Owner proposes a looser mandate (maxLossBps 50 -> 5000, maxDeviation 100 -> 5000) | success | `0xeb3b9f656247e3cb4dcbec3145fd6e7d8c2e9a45af45c62284a98c875d7f9a62` | success (1) |  | yes |
| h.2 | Anyone executes it at once | revert TimelockActive | `0xd825d34ed920add79ac305bfbda56fc1253ad755a436a408223ba77c37db7250` | reverted (0) | `TimelockActive(executableAt: 1795288953)` | yes |
| h.3 | LP withdraws another 10% during the timelock, under the terms they agreed to | success | `0xac2b4520c8687f1f6ba0391eccb0fb4965d95309cafde7d6b3a92b97c895f287` | success (1) |  | yes |
| h.4 | Anyone executes the mandate after the timelock | success | `0x7d874f20348f15a733ed173999a9933f35c3d77fd186bb8967fc0edb2befd733` | success (1) |  | yes |
| h.5 | Guardian tightens straight back to the agreed mandate | success | `0xf76850099695e6616cfa54a9ddc6770ba6ce9e5f51b7eadbc841ec7bb7d5a52f` | success (1) |  | yes |
| i | A throwaway address with no role settles the epoch | success | `0x10f74ac4082f382135d433851438a25a53d4667872d218fd0a2cfb48863ffe3c` | success (1) |  | yes |

## Notes

- Step a: DeployDemo already made the first deposit, so the vault is seeded. Step a shows the same gate on a seeded vault: every deposit reverts unless spot is within maxDeviation of the feed. Pushing a seeded pool costs the pusher real tokens, paid to the vault.
- Step e: on a 1-second chain an EOA cannot place a swap and a rebalance in the same block on purpose, so the curator is DemoDesk, a contract the deployer operates, and e.1 does the push and the rebalance in one transaction. 40 ticks is inside maxDeviation (100) of the feed, so only intraBlockDelta (20) stops it. The whole transaction reverts, the push with it.

Gas used by the gallery: 3080564 over 22 transactions (0.000001540466709564 ETH including any L1 data fee).

## After settlement (cast calls)

`trackRecord(curator)`: one entry per settled epoch, (fees, navEnd, hodlEnd, alpha, ratioChange, drawdownBps, feePaid), values in token1 wei at the oracle:

```
[(169995867474636754, 160135876853760009390, 160000000000000000399, 135876853760008991, 849230336000056, 0, 27175370752001792)]
```

`escrow()`: fee tranches held for curators, (curator, epoch, vestsAt, shares, m0, m1):

```
[(0x276C216D241856199A83bf27b2286659e5b877D3, 0, 2, 13578460383621738, 999830298048844989, 1000679384268800045)]
```

`balanceOf(charter, SHARES)`, the fee shares Charter holds in escrow: 13578460383621738

`tenure()`, ((basket amount0, amount1, shares), relativeHighWaterMark, ratioAtOpen):

```
(99999999999999999999, 99999999999999999999, 100000000000000000000)
1000679384268800045
1000679384268800045
```
