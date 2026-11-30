#!/bin/sh
# Rebuild both 7-day 160,472-swap replay datasets, verify Solidity parity, and print deterministic hashes.
set -eu
cd "$(dirname "$0")/.."

python3 -I replay/backtest.py
python3 -I replay/backtest.py --data replay/data/3258f413-64494400-65099200.csv --out replay/out/rising
forge test --match-path 'test/replay/*' -vv
python3 -I replay/chart.py
python3 -I replay/chart.py --out replay/out/rising

shasum -a 256 \
  replay/out/epochs.json replay/out/epochs.csv replay/out/comparison.svg \
  replay/out/rising/epochs.json replay/out/rising/epochs.csv replay/out/rising/comparison.svg
