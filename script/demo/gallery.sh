#!/usr/bin/env bash
# DEMO ONLY. Runs Charter's attack gallery as real transactions against a deployment written by
# script/demo/DeployDemo.s.sol, and writes deployments/<name>-gallery.md: one row per transaction with what it
# does, what Charter should do, the hash, the receipt status and the decoded revert.
#
# Attacks are sent with an explicit gas limit, so nothing simulates them first: each one is mined and lands
# on chain as a failed transaction (status 0) whose revert is Charter refusing it.
#
#   RPC_URL=...  PRIVATE_KEY=0x...  script/demo/gallery.sh [deployments/<name>.json]
#
# The JSON defaults to deployments/fork-rehearsal.json on an anvil RPC and deployments/unichain-sepolia.json
# otherwise. PRIVATE_KEY is the deployer's: it is the owner, the guardian, the oracle's owner, the LP and the
# DemoDesk operator. The permissionless calls (executeMandate, settleEpoch) come from a throwaway key made
# here and funded with a little ETH from the deployer. Written for the bash 3.2 macOS ships.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
RPC=${RPC_URL:?set RPC_URL}
PK=${PRIVATE_KEY:?set PRIVATE_KEY to the deployer key}
ATTACK_GAS=3000000

if [ $# -ge 1 ]; then
    JSON=$1
elif cast rpc anvil_nodeInfo --rpc-url "$RPC" >/dev/null 2>&1; then
    JSON=$ROOT/deployments/fork-rehearsal.json
else
    JSON=$ROOT/deployments/unichain-sepolia.json
fi
[ -f "$JSON" ] || { echo "no deployment file at $JSON: run script/demo/DeployDemo.s.sol first" >&2; exit 1; }
NAME=$(basename "$JSON" .json)
OUT=$ROOT/deployments/$NAME-gallery.md
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

j() { jq -r ".$1" "$JSON"; }
CHARTER=$(j charter)
DESK=$(j curator)
ORACLE=$(j oracle)
T0=$(j token0)
T1=$(j token1)
NETWORK=$(j network)
EXPLORER=$(j explorer)
COOLDOWN=$(j cooldown)
TIMELOCK=$(j timelock)
DEPLOYER=$(cast wallet address "$PK")
[ "$DEPLOYER" = "$(j deployer)" ] || { echo "PRIVATE_KEY is not the deployer $(j deployer)" >&2; exit 1; }
[ "$(cast chain-id --rpc-url "$RPC")" = "$(j chainId)" ] || { echo "RPC is not chain $(j chainId)" >&2; exit 1; }
KEY="($T0,$T1,$(j charterFee),$(j charterTickSpacing),$CHARTER)"
LOWER=-600
UPPER=600
NO_SWAP="(false,0)"

# ---------------------------------------------------------------- error table, from the build artifacts

(cd "$ROOT" && forge build --silent >/dev/null)
ERRORS=$WORK/errors
for artifact in Charter.sol/Charter MandateLib.sol/MandateLib PositionLib.sol/PositionLib \
    OraclePrice.sol/OraclePriceLib MockOracle.sol/MockOracle DemoDesk.sol/DemoDesk; do
    jq -r '.abi[] | select(.type == "error")
        | "\(.name)(\(.inputs | map(.type) | join(",")))|\(.inputs | map(.name) | join(","))"' \
        "$ROOT/out/$artifact.json"
done | sort -u | while IFS='|' read -r sig names; do
    echo "$(cast sig "$sig")|$sig|$names"
done >"$ERRORS"
printf '0x08c379a0|Error(string)|reason\n0x4e487b71|Panic(uint256)|code\n' >>"$ERRORS"

# Revert data -> "Name(arg: value, ...)". Unknown selectors come back raw.
decode_error() {
    local data=$1 sel row sig names types values
    sel=$(echo "${data:0:10}" | tr 'A-F' 'a-f')
    row=$(grep "^$sel|" "$ERRORS" | head -1 || true)
    [ -n "$row" ] || { echo "$data"; return; }
    sig=$(echo "$row" | cut -d'|' -f2)
    names=$(echo "$row" | cut -d'|' -f3)
    types=${sig#*(}
    types=${types%)}
    if [ -z "$types" ]; then echo "${sig%%(*}"; return; fi
    values=$(cast abi-decode "f()($types)" "0x${data:10}" | sed 's/ \[.*\]$//' | tr '\n' '|')
    echo "$sig|$names|$values" | awk -F'|' '{
        name = $1; sub(/\(.*/, "", name)
        n = split($2, k, ","); out = name "("
        for (i = 1; i <= n; i++) out = out (i > 1 ? ", " : "") k[i] ": " $(i + 2)
        print out ")"
    }'
}

# The revert data of a mined, failed transaction, from the node's call tracer. A node without one gets the
# same call replayed with eth_call on the state of the block before; that replay runs in a different block,
# so the error is the transaction's but block-dependent arguments (a block-open tick) can differ, and the
# row says "(replayed)".
revert_data() {
    local tx=$1 data t block
    data=$(cast rpc debug_traceTransaction "$tx" '{"tracer":"callTracer"}' --rpc-url "$RPC" 2>/dev/null \
        | jq -r '.output // empty' 2>/dev/null || true)
    if [ -n "$data" ] && [ "$data" != "0x" ]; then echo "$data"; return; fi
    t=$(cast rpc eth_getTransactionByHash "$tx" --rpc-url "$RPC")
    block=$(cast to-dec "$(echo "$t" | jq -r .blockNumber)")
    data=$(cast call --block $((block - 1)) --from "$(echo "$t" | jq -r .from)" --gas-limit "$ATTACK_GAS" \
        "$(echo "$t" | jq -r .to)" "$(echo "$t" | jq -r .input)" --rpc-url "$RPC" 2>&1 \
        | grep -oE 'data: "0x[0-9a-fA-F]+"' | tail -1 | grep -oE '0x[0-9a-fA-F]+' || true)
    if [ -n "$data" ]; then echo "$data replayed"; else echo unavailable; fi
}

# ---------------------------------------------------------------- the table

ROWS=$WORK/rows
: >"$ROWS"
STEP=0
FAILED=0
GAS_TOTAL=0
WEI_TOTAL=0

link() {
    if [ -n "$EXPLORER" ]; then echo "[\`${1:0:10}…\`]($EXPLORER/tx/$1)"; else echo "\`$1\`"; fi
}

# send <ok|attack> <step id> <action> <expected> <expected error or -> <key> <to> <calldata> [value]
send() {
    local kind=$1 id=$2 action=$3 expected=$4 want_error=$5 key=$6 to=$7 data=$8 value=${9:-0}
    local tx receipt status gas price l1 revert="" decoded verdict="yes" shown
    STEP=$((STEP + 1))
    printf '[%s] %s ... ' "$id" "$action"
    if [ "$kind" = attack ]; then
        tx=$(cast send --async --gas-limit "$ATTACK_GAS" --private-key "$key" --rpc-url "$RPC" "$to" "$data")
    elif [ "$data" = 0x ]; then
        tx=$(cast send --async --value "$value" --private-key "$key" --rpc-url "$RPC" "$to")
    else
        # Gas is estimated, so a step expected to succeed that would revert is caught here and not sent.
        if ! tx=$(cast send --async --private-key "$key" --rpc-url "$RPC" "$to" "$data" 2>"$WORK/send.err"); then
            FAILED=$((FAILED + 1))
            echo "NOT SENT: $(tr '\n' ' ' <"$WORK/send.err")"
            printf '| %s | %s | %s | not sent | simulation reverted | `%s` | NO |\n' "$id" "$action" "$expected" \
                "$(grep -oE '0x[0-9a-fA-F]{8,}' "$WORK/send.err" | head -1 | while read -r d; do decode_error "$d"; done)" >>"$ROWS"
            write_report
            return 0
        fi
    fi
    receipt=$(cast receipt "$tx" --json --rpc-url "$RPC" | jq '.data // .')
    status=$(echo "$receipt" | jq -r '.status')
    gas=$(cast to-dec "$(echo "$receipt" | jq -r '.gasUsed')")
    price=$(cast to-dec "$(echo "$receipt" | jq -r '.effectiveGasPrice')")
    l1=$(echo "$receipt" | jq -r '.l1Fee // "0x0"')
    GAS_TOTAL=$((GAS_TOTAL + gas))
    WEI_TOTAL=$(echo "$WEI_TOTAL + $gas * $price + $(cast to-dec "$l1")" | bc)
    if [ "$status" = "0x1" ] || [ "$status" = "1" ]; then
        shown="success (1)"
        [ "$kind" = ok ] || verdict="NO"
    else
        shown="reverted (0)"
        set -- $(revert_data "$tx")
        decoded=$(decode_error "$1")
        revert="$decoded${2:+ ($2)}"
        if [ "$kind" = ok ] || [ "${decoded%%(*}" != "$want_error" ]; then verdict="NO"; fi
    fi
    [ "$verdict" = yes ] || FAILED=$((FAILED + 1))
    echo "$shown${revert:+ $revert} [as expected: $verdict]"
    printf '| %s | %s | %s | %s | %s | %s | %s |\n' "$id" "$action" "$expected" "$(link "$tx")" "$shown" \
        "${revert:+\`$revert\`}" "$verdict" >>"$ROWS"
    write_report
}

cd_() { cast calldata "$@"; }

now() { cast block latest -f timestamp --rpc-url "$RPC"; }

wait_until() {
    local target=$1 why=$2 t
    t=$(now)
    while [ "$t" -lt "$target" ]; do
        printf '    waiting %ss: %s\n' "$((target - t))" "$why"
        sleep $(((target - t) > 30 ? 30 : (target - t)))
        t=$(now)
    done
}

# Word `i` of the raw return data of a view call, as a decimal.
word() { local raw=$1 i=$2; cast to-dec "0x${raw:$((2 + 64 * i)):64}"; }
epoch_raw() { cast call "$CHARTER" "epoch()" --rpc-url "$RPC"; }
shares_of() { cast call "$CHARTER" "balanceOf(address,uint256)(uint256)" "$1" 0 --rpc-url "$RPC" | sed 's/ .*//'; }

NOTES=$WORK/notes
: >"$NOTES"
note() { echo "$1" >>"$NOTES"; echo "    $1"; }

write_report() {
    {
        if [ -z "$EXPLORER" ]; then
            echo "# Charter attack gallery: LOCAL FORK REHEARSAL"
            echo
            echo "**This is a rehearsal on a local anvil fork of Unichain Sepolia, not the real chain.** Every"
            echo "transaction below was mined by anvil on this machine; none of these hashes exist on"
            echo "sepolia.uniscan.xyz. The real run writes \`deployments/unichain-sepolia-gallery.md\`."
        else
            echo "# Charter attack gallery: Unichain Sepolia"
            echo
            echo "Every row is a real transaction on Unichain Sepolia (chain 1301); click a hash to open it on"
            echo "Uniscan. Attacks were sent with an explicit gas limit, so they were mined and failed on chain."
        fi
        echo
        echo "- Network: $NETWORK"
        echo "- Charter: \`$CHARTER\` (hook, vault and ERC-6909 share token)"
        echo "- Demo tokens (worthless, mintable by anyone): \`$T0\`, \`$T1\`"
        echo "- Oracle: \`$ORACLE\`, a **demo-only MockOracle** whose price the deployer sets. It stays at 1:1 (tick 0) throughout."
        echo "- Owner, guardian and LP: the deployer EOA \`$DEPLOYER\`. Curator: DemoDesk \`$DESK\`, a contract only the deployer can call."
        echo "- Mandate: cooldown ${COOLDOWN}s, rebalance budget $(j rebalanceBudget), maxDeviation $(j maxDeviation) ticks, intraBlockDelta $(j intraBlockDelta) ticks, maxLossBps $(j maxLossBps), epoch $(j epochLength)s, settlement grace $(j settlementGrace)s, timelock ${TIMELOCK}s."
        echo
        echo "| Step | Action | Expected | Tx | Status | Revert (decoded) | As expected |"
        echo "| --- | --- | --- | --- | --- | --- | --- |"
        cat "$ROWS"
        echo
        if [ -s "$NOTES" ]; then
            echo "## Notes"
            echo
            sed 's/^/- /' "$NOTES"
            echo
        fi
        echo "Gas used by the gallery: $GAS_TOTAL over $STEP transactions ($(cast from-wei "$WEI_TOTAL") ETH including any L1 data fee)."
    } >"$OUT"
}

# ---------------------------------------------------------------- run

echo "Gallery on $NETWORK, Charter $CHARTER -> $OUT"
DESK_REBALANCE=$(cd_ "rebalance(int24,int24,(bool,uint128))" $LOWER $UPPER "$NO_SWAP")

# A throwaway address with no role makes the permissionless calls.
STRANGER_PK=$(cast wallet new --json | jq -r '(.data // .)[0].private_key')
STRANGER=$(cast wallet address "$STRANGER_PK")
GAS_PRICE=$(cast gas-price --rpc-url "$RPC")
# Its three transactions use about 400k gas; send 3M gas' worth at 5x today's price, and at least 0.00001 ETH.
FUND=$(echo "x = $GAS_PRICE * 3000000 * 5; if (x < 10000000000000) x = 10000000000000; x" | bc)

# The gallery needs one epoch with an unspent budget and time for two cooldowns and the timelock.
RAW=$(epoch_raw)
ENDS=$(word "$RAW" 2)
USED=$(word "$RAW" 3)
NEED=$((2 * COOLDOWN + TIMELOCK + 150))
T=$(now)
if [ "$USED" -gt 0 ] || [ $((ENDS - T)) -lt "$NEED" ]; then
    note "Step 0 rolled the vault into a fresh epoch: the running one had $((ENDS > T ? ENDS - T : 0))s left and $USED rebalances spent, and the gallery needs ${NEED}s and a full budget."
    wait_until $((ENDS + 1)) "the running epoch to end"
    send ok 0 "Anyone settles the running epoch, opening a fresh one" "success" - "$PK" "$CHARTER" "$(cd_ "settleEpoch()")"
fi

send ok setup "Deployer funds a throwaway address \`$STRANGER\` (no role) for the permissionless calls" \
    "success" - "$PK" "$STRANGER" "0x" "$FUND"

# (a) The deposit gate. The deploy already made the first deposit, so this is the gate on a seeded vault.
send ok a.1 "Trader (DemoDesk) pushes Charter's spot to tick 150, 150 ticks off the feed" "success" - \
    "$PK" "$DESK" "$(cd_ "moveTo((address,address,uint24,int24,address),int24)" "$KEY" 150)"
send attack a.2 "LP deposits 10 + 10 at the pushed spot" "revert OracleDeviation" OracleDeviation \
    "$PK" "$CHARTER" "$(cd_ "deposit(uint256,uint256,uint256,address)" 10000000000000000000 10000000000000000000 0 "$DEPLOYER")"
send ok a.3 "Trader unwinds spot back to the feed" "success" - \
    "$PK" "$DESK" "$(cd_ "moveTo((address,address,uint24,int24,address),int24)" "$KEY" 0)"
note "Step a: DeployDemo already made the first deposit, so the vault is seeded. Step a shows the same gate on a seeded vault: every deposit reverts unless spot is within maxDeviation of the feed. Pushing a seeded pool costs the pusher real tokens, paid to the vault."

# (b) A sane rebalance with a small swap leg.
send ok b "Curator re-ranges to [-600, 600] and sells 0.1 token0 on the venue pool" "success" - \
    "$PK" "$DESK" "$(cd_ "rebalance(int24,int24,(bool,uint128))" $LOWER $UPPER "(true,100000000000000000)")"
LAST=$(now)

wait_until $((LAST + COOLDOWN + 1)) "the rebalance cooldown"

# (c) Fat-finger swap leg.
send attack c "Curator sells 40 token0 into the 100-liquidity venue pool (about 29% price impact)" "revert MaxLoss" MaxLoss \
    "$PK" "$DESK" "$(cd_ "rebalance(int24,int24,(bool,uint128))" $LOWER $UPPER "(true,40000000000000000000)")"

# (d) Pump, then rebalance at the pumped price.
send ok d.1 "Trader pumps Charter's spot to tick 150" "success" - \
    "$PK" "$DESK" "$(cd_ "moveTo((address,address,uint24,int24,address),int24)" "$KEY" 150)"
send attack d.2 "Curator rebalances around the pumped spot, in a later block" "revert OracleDeviation" OracleDeviation \
    "$PK" "$DESK" "$DESK_REBALANCE"
send ok d.3 "Trader unwinds spot back to the feed" "success" - \
    "$PK" "$DESK" "$(cd_ "moveTo((address,address,uint24,int24,address),int24)" "$KEY" 0)"

# (e) Same-block push, then rebalance: one transaction through DemoDesk.
send attack e.1 "Curator pushes spot 40 ticks and rebalances in the same transaction (DemoDesk.moveThenRebalance)" \
    "revert IntraBlockMove" IntraBlockMove \
    "$PK" "$DESK" "$(cd_ "moveThenRebalance((address,address,uint24,int24,address),int24,int24,int24,(bool,uint128))" "$KEY" 40 $LOWER $UPPER "$NO_SWAP")"
note "Step e: on a 1-second chain an EOA cannot place a swap and a rebalance in the same block on purpose, so the curator is DemoDesk, a contract the deployer operates, and e.1 does the push and the rebalance in one transaction. 40 ticks is inside maxDeviation (100) of the feed, so only intraBlockDelta (20) stops it. The whole transaction reverts, the push with it."
send ok e.2 "Control: the same rebalance with no push in its block" "success" - "$PK" "$DESK" "$DESK_REBALANCE"
LAST=$(now)

wait_until $((LAST + COOLDOWN + 1)) "the rebalance cooldown"

# (f) Over budget: b and e.2 spent the epoch's budget of 2.
send attack f "Curator rebalances a third time this epoch (budget 2)" "revert Budget" Budget "$PK" "$DESK" "$DESK_REBALANCE"

# (g) Guardian pause: the curator stops, the LP does not.
SHARES=$(shares_of "$DEPLOYER")
TENTH=$(echo "$SHARES / 10" | bc)
send ok g.1 "Guardian pauses the curator" "success" - "$PK" "$CHARTER" "$(cd_ "pauseCurator()")"
send attack g.2 "Curator tries to rebalance while paused" "revert CuratorIsPaused" CuratorIsPaused "$PK" "$DESK" "$DESK_REBALANCE"
send ok g.3 "LP withdraws 10% of their shares while the curator is paused" "success" - \
    "$PK" "$CHARTER" "$(cd_ "withdraw(uint256,uint256,uint256,address)" "$TENTH" 0 0 "$DEPLOYER")"
send ok g.4 "Owner lifts the pause" "success" - "$PK" "$CHARTER" "$(cd_ "unpauseCurator()")"

# (h) A looser mandate waits out the timelock; the LP can leave first.
send ok h.1 "Owner proposes a looser mandate (maxLossBps 50 -> 5000, maxDeviation 100 -> 5000)" "success" - \
    "$PK" "$CHARTER" "$(j calldataProposeLoose)"
PROPOSED_AT=$(now)
send attack h.2 "Anyone executes it at once" "revert TimelockActive" TimelockActive \
    "$STRANGER_PK" "$CHARTER" "$(cd_ "executeMandate()")"
send ok h.3 "LP withdraws another 10% during the timelock, under the terms they agreed to" "success" - \
    "$PK" "$CHARTER" "$(cd_ "withdraw(uint256,uint256,uint256,address)" "$TENTH" 0 0 "$DEPLOYER")"
wait_until $((PROPOSED_AT + TIMELOCK + 1)) "the ${TIMELOCK}s timelock"
send ok h.4 "Anyone executes the mandate after the timelock" "success" - "$STRANGER_PK" "$CHARTER" "$(cd_ "executeMandate()")"
send ok h.5 "Guardian tightens straight back to the agreed mandate" "success" - "$PK" "$CHARTER" "$(j calldataTightenBack)"

# (i) Permissionless settlement.
ENDS=$(word "$(epoch_raw)" 2)
wait_until $((ENDS + 2)) "the epoch to end"
send ok i "A throwaway address with no role settles the epoch" "success" - "$STRANGER_PK" "$CHARTER" "$(cd_ "settleEpoch()")"

# cast annotates big numbers ("123 [1.23e2]"); the report keeps the exact values only.
plain() { sed -E 's/ \[[0-9.e+-]+\]//g'; }
RECORDS=$(cast call "$CHARTER" "trackRecord(address)((uint256,uint256,uint256,int256,int256,uint16,uint256)[])" "$DESK" --rpc-url "$RPC" | plain)
ESCROW=$(cast call "$CHARTER" "escrow()((address,uint32,uint32,uint256,uint256,uint256)[])" --rpc-url "$RPC" | plain)
TENURE=$(cast call "$CHARTER" "tenure()((uint256,uint256,uint256),uint256,uint256)" --rpc-url "$RPC" | plain)
ESCROWED=$(shares_of "$CHARTER")
{
    echo
    echo "## After settlement (cast calls)"
    echo
    echo "\`trackRecord(curator)\`: one entry per settled epoch, (fees, navEnd, hodlEnd, alpha, ratioChange, drawdownBps, feePaid), values in token1 wei at the oracle:"
    echo
    echo '```'
    echo "$RECORDS"
    echo '```'
    echo
    echo "\`escrow()\`: fee tranches held for curators, (curator, epoch, vestsAt, shares, m0, m1):"
    echo
    echo '```'
    echo "$ESCROW"
    echo '```'
    echo
    echo "\`balanceOf(charter, SHARES)\`, the fee shares Charter holds in escrow: $ESCROWED"
    echo
    echo "\`tenure()\`, ((basket amount0, amount1, shares), relativeHighWaterMark, ratioAtOpen):"
    echo
    echo '```'
    echo "$TENURE"
    echo '```'
} >"$WORK/after"
write_report
cat "$WORK/after" >>"$OUT"
cat "$WORK/after"

echo
echo "Gallery gas: $GAS_TOTAL over $STEP transactions, $(cast from-wei "$WEI_TOTAL") ETH. Report: $OUT"
if [ "$FAILED" -gt 0 ]; then
    echo "$FAILED step(s) did not go as expected" >&2
    exit 1
fi
