#!/bin/sh
# Rebuild every replay output from the committed swap CSV, then print their hashes.
set -eu
cd "$(dirname "$0")/.."
python3 -I replay/backtest.py
forge test --match-path 'test/replay/*'
python3 -I replay/chart.py
shasum -a 256 replay/out/epochs.json replay/out/epochs.csv replay/out/fees.json replay/out/fees.svg
