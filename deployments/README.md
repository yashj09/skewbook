# SkewBook Unichain Sepolia Deployments

Deployments target **Unichain Sepolia (`chainId = 1301`)**:

- `PoolManager`: `0x00B036B58a818B1BC34d502D3fE730Db729e62AC`
- `V4Quoter`: `0x572B9cDBcd8c2b8F3Fe849B9d250F35284455d7f`
- `Pyth`: `0x2880aB155794e7179c9eE2e38200202908C17B43` (`ETH/USD`: `0xff61491a931112ddf1bd8147cd1b641375f79f5825126d665480874634fd0ace`)
- `FlashblockNumber`: `0x056466f1a50a6B5e4DCCF106074ee0083D721a42`

## Rehearse on Sepolia Fork (No Key Needed)

```sh
forge script script/DeploySkewBookSepolia.s.sol \
  --fork-url https://sepolia.unichain.org -vv
```

This simulates the complete 3-tier deployment + initial liquidity seeding against live Sepolia state and writes `deployments/fork-rehearsal.json`.

## Broadcast Live to Unichain Sepolia

```sh
export PRIVATE_KEY=0x...
export DEPLOY_OUT=deployments/unichain-sepolia.json
forge script script/DeploySkewBookSepolia.s.sol \
  --rpc-url https://sepolia.unichain.org \
  --private-key "$PRIVATE_KEY" \
  --broadcast --verify
```
