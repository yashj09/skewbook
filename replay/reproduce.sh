#!/bin/sh
# Rebuild every replay output from the committed swap CSVs, then print their hashes.
set -eu
cd "$(dirname "$0")/.."
python3 -I replay/backtest.py
python3 -I replay/backtest.py --data replay/data/3258f413-64494400-65099200.csv --out replay/out/rising
forge test --match-path 'test/replay/*'
python3 -I replay/chart.py
python3 -I replay/chart.py --out replay/out/rising
shasum -a 256 \
  replay/out/epochs.json replay/out/epochs.csv replay/out/fees.json replay/out/fees.svg \
  replay/out/rising/epochs.json replay/out/rising/epochs.csv replay/out/rising/fees.json replay/out/rising/fees.svg
