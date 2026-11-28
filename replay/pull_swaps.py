#!/usr/bin/env python3
"""Pull Uniswap v4 Swap events for one pool from Unichain mainnet into a CSV.

Stdlib only. Run with `python3 -I replay/pull_swaps.py ...`.

  discover  count Swap events per pool id over a window and resolve ETH/USDC keys
  pull      write every Swap of one pool over a block range to CSV + .meta.json

The pull is resumable (progress lives in <out>.part and <out>.part.state) and
idempotent: the same pool and block range always yields byte-identical output.
"""

import argparse
import concurrent.futures
import gzip
import hashlib
import http.client
import json
import os
import sys
import time
import urllib.error
import urllib.request

CHAIN_ID = 130
DEFAULT_RPC = "https://mainnet.unichain.org"
POOL_MANAGER = "0x1f98400000000000000000000000000000000004"
POSITION_MANAGER = "0x4529a01c7a0410167c5740c487a8de60232617bf"
USDC = "0x078d782b760474a361dda0af3839290b0ef57ad6"  # Circle native USDC on Unichain
NATIVE = "0x" + "00" * 20
# keccak256("Swap(bytes32,address,int128,int128,uint160,uint128,int24,uint24)")
SWAP_TOPIC = "0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f"
MAX_RANGE = 1000  # mainnet.unichain.org rejects eth_getLogs spans over 1000 blocks
GZIP_OVER = 20 * 1024 * 1024
HEADER = ("block_number,block_timestamp,tx_hash,tx_index,log_index,sender,"
          "amount0,amount1,sqrt_price_x96,liquidity,tick,fee\n")


class Rpc:
    def __init__(self, url):
        self.url = url
        self.calls = 0
        self.retries = 0

    def call(self, method, params):
        body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method,
                           "params": params}).encode()
        delay = 1.0
        for attempt in range(10):
            req = urllib.request.Request(self.url, data=body, headers={
                "Content-Type": "application/json",
                "User-Agent": "json-rpc-client/1.0"})
            try:
                self.calls += 1
                with urllib.request.urlopen(req, timeout=60) as resp:
                    out = json.loads(resp.read())
                if "error" not in out:
                    return out["result"]
                err = out["error"]
                if not _transient(err.get("message", "")):
                    raise RuntimeError(f"{method}: {err}")
                reason = err
            except urllib.error.HTTPError as e:
                if e.code not in (429, 500, 502, 503, 504):
                    raise
                reason = f"HTTP {e.code}"
                retry_after = e.headers.get("Retry-After")
                if retry_after and retry_after.isdigit():
                    delay = max(delay, float(retry_after))
            except (urllib.error.URLError, http.client.HTTPException, TimeoutError,
                    ConnectionError, json.JSONDecodeError) as e:
                reason = repr(e)
            self.retries += 1
            print(f"  retry {attempt + 1} in {delay:.0f}s: {reason}", file=sys.stderr)
            time.sleep(delay)
            delay = min(delay * 2, 60)
        raise RuntimeError(f"{method}: gave up after retries")


def _transient(msg):
    msg = msg.lower()
    return any(s in msg for s in ("rate", "limit exceeded", "too many", "timeout",
                                  "temporarily", "busy"))


def block_ts(rpc, n):
    return int(rpc.call("eth_getBlockByNumber", [hex(n), False])["timestamp"], 16)


def resolve_range(rpc, args):
    if args.to_block is None:
        to_block = int(rpc.call("eth_getBlockByNumber", ["finalized", False])["number"], 16)
    else:
        to_block = args.to_block
    if args.from_block is not None:
        return args.from_block, to_block
    # First block whose timestamp >= ts(to_block) - days.
    target = block_ts(rpc, to_block) - int(args.days * 86400)
    lo, hi = 0, to_block
    while lo < hi:
        mid = (lo + hi) // 2
        if block_ts(rpc, mid) < target:
            lo = mid + 1
        else:
            hi = mid
    return lo, to_block


def get_logs(rpc, start, end, pool_id=None):
    topics = [SWAP_TOPIC] + ([pool_id] if pool_id else [])
    return rpc.call("eth_getLogs", [{"address": POOL_MANAGER, "fromBlock": hex(start),
                                     "toBlock": hex(end), "topics": topics}])


def _signed(word, bits):
    v = int(word, 16) & ((1 << bits) - 1)
    return v - (1 << bits) if v >> (bits - 1) else v


def decode_swap(log):
    d = log["data"][2:]
    w = [d[i:i + 64] for i in range(0, len(d), 64)]
    return {
        "id": log["topics"][1].lower(),
        "sender": "0x" + log["topics"][2][-40:].lower(),
        "amount0": _signed(w[0], 128),
        "amount1": _signed(w[1], 128),
        "sqrt_price_x96": int(w[2], 16),
        "liquidity": int(w[3], 16),
        "tick": _signed(w[4], 24),
        "fee": int(w[5], 16),
    }


def csv_row(log):
    s = decode_swap(log)
    return ",".join(str(x) for x in (
        int(log["blockNumber"], 16), int(log["blockTimestamp"], 16),
        log["transactionHash"].lower(), int(log["transactionIndex"], 16),
        int(log["logIndex"], 16), s["sender"], s["amount0"], s["amount1"],
        s["sqrt_price_x96"], s["liquidity"], s["tick"], s["fee"])) + "\n"


def chunks(start, end):
    for a in range(start, end + 1, MAX_RANGE):
        yield a, min(a + MAX_RANGE - 1, end)


def pool_key(rpc, pool_id):
    """PositionManager.poolKeys(bytes25); verified by recomputing the pool id."""
    data = "0x86b6be7d" + pool_id[2:52].ljust(64, "0")  # poolKeys(bytes25)
    out = rpc.call("eth_call", [{"to": POSITION_MANAGER, "data": data}, "latest"])[2:]
    w = [out[i:i + 64] for i in range(0, len(out), 64)]
    key = {"currency0": "0x" + w[0][-40:], "currency1": "0x" + w[1][-40:],
           "fee": int(w[2], 16), "tickSpacing": _signed(w[3], 24),
           "hooks": "0x" + w[4][-40:]}
    if keccak256(bytes.fromhex("".join(w[:5]))) != pool_id[2:]:
        return None  # key unknown to PositionManager
    return key


def keccak256(data):
    # hashlib.sha3_256 is FIPS SHA-3, not Keccak; do Keccak-f[1600] by hand.
    rc = [0x0000000000000001, 0x0000000000008082, 0x800000000000808A, 0x8000000080008000,
          0x000000000000808B, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
          0x000000000000008A, 0x0000000000000088, 0x0000000080008009, 0x000000008000000A,
          0x000000008000808B, 0x800000000000008B, 0x8000000000008089, 0x8000000000008003,
          0x8000000000008002, 0x8000000000000080, 0x000000000000800A, 0x800000008000000A,
          0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008]
    rot = [[0, 36, 3, 41, 18], [1, 44, 10, 45, 2], [62, 6, 43, 15, 61],
           [28, 55, 25, 21, 56], [27, 20, 39, 8, 14]]
    m = (1 << 64) - 1
    rate = 136
    data = bytearray(data) + b"\x01"
    data += b"\x00" * (-len(data) % rate)
    data[-1] |= 0x80
    a = [[0] * 5 for _ in range(5)]
    for off in range(0, len(data), rate):
        for i in range(rate // 8):
            a[i % 5][i // 5] ^= int.from_bytes(data[off + 8 * i:off + 8 * i + 8], "little")
        for r in range(24):
            c = [a[x][0] ^ a[x][1] ^ a[x][2] ^ a[x][3] ^ a[x][4] for x in range(5)]
            dd = [c[(x - 1) % 5] ^ (((c[(x + 1) % 5] << 1) | (c[(x + 1) % 5] >> 63)) & m)
                  for x in range(5)]
            a = [[a[x][y] ^ dd[x] for y in range(5)] for x in range(5)]
            b = [[0] * 5 for _ in range(5)]
            for x in range(5):
                for y in range(5):
                    n = rot[x][y]
                    b[y][(2 * x + 3 * y) % 5] = ((a[x][y] << n) | (a[x][y] >> (64 - n))) & m
            a = [[b[x][y] ^ ((~b[(x + 1) % 5][y]) & b[(x + 2) % 5][y]) for y in range(5)]
                 for x in range(5)]
            a[0][0] ^= rc[r]
    return b"".join(a[i % 5][i // 5].to_bytes(8, "little") for i in range(4)).hex()


def pool_id_of(key):
    words = [key["currency0"][2:].rjust(64, "0"), key["currency1"][2:].rjust(64, "0"),
             hex(key["fee"])[2:].rjust(64, "0"),
             hex(key["tickSpacing"] & ((1 << 256) - 1))[2:].rjust(64, "0"),
             key["hooks"][2:].rjust(64, "0")]
    return "0x" + keccak256(bytes.fromhex("".join(words)))


def cmd_discover(args):
    rpc = Rpc(args.rpc)
    start, end = resolve_range(rpc, args)
    print(f"window {start}..{end}", file=sys.stderr)
    # Checkpoint per-chunk counts so an interrupted scan resumes where it stopped.
    state_path = (args.out or "discover.json") + ".state"
    done = {}
    if os.path.exists(state_path):
        with open(state_path) as f:
            saved = json.load(f)
        if (saved["fromBlock"], saved["toBlock"]) == (start, end):
            done = {int(k): v for k, v in saved["chunks"].items()}
    todo = [c for c in chunks(start, end) if c[0] not in done]
    print(f"{len(done)} chunks cached, {len(todo)} to fetch", file=sys.stderr)

    def scan(c):
        n = {}
        for log in get_logs(rpc, *c):
            pid = log["topics"][1].lower()
            n[pid] = n.get(pid, 0) + 1
        return c[0], n

    with concurrent.futures.ThreadPoolExecutor(args.workers) as pool:
        for i, (a, n) in enumerate(pool.map(scan, todo)):
            done[a] = n
            if i % 25 == 24 or i == len(todo) - 1:
                _write_state(state_path, {"fromBlock": start, "toBlock": end,
                                          "chunks": done})
                print(f"  {len(done)} chunks done", file=sys.stderr)
    counts = {}
    for n in done.values():
        for pid, k in n.items():
            counts[pid] = counts.get(pid, 0) + k
    ranked = sorted(counts.items(), key=lambda kv: (-kv[1], kv[0]))
    # Hookless ETH/USDC ids at common fee tiers are always checked, whatever their rank.
    standard = {}
    for fee, ts in [(100, 1), (500, 10), (3000, 60), (10000, 200), (50, 1), (5, 1), (1, 1)]:
        k = {"currency0": NATIVE, "currency1": USDC, "fee": fee, "tickSpacing": ts,
             "hooks": NATIVE}
        standard[pool_id_of(k)] = k
    top = [pid for pid, _ in ranked[:args.top]]
    candidates, unresolved = [], []
    for pid in top + sorted(set(standard) - set(top)):
        n = counts.get(pid, 0)
        key = pool_key(rpc, pid) or standard.get(pid)
        if key is None and n:
            unresolved.append({"id": pid, "swaps": n})
        if key and key["currency0"] == NATIVE and key["currency1"] == USDC:
            candidates.append({"id": pid, "swaps": n, "key": key})
    result = {"chainId": CHAIN_ID, "poolManager": POOL_MANAGER, "fromBlock": start,
              "toBlock": end, "totalSwaps": sum(counts.values()),
              "poolsWithSwaps": len(ranked), "ethUsdcCandidates": candidates,
              "unresolvedTopPools": unresolved,
              "swapsOfLastResolvedRank": ranked[min(args.top, len(ranked)) - 1][1],
              "note": f"keys resolved for the top {args.top} pools by swap count via "
                      "PositionManager.poolKeys, plus hookless ETH/USDC ids at common "
                      "fee tiers; any other ETH/USDC pool has at most "
                      "swapsOfLastResolvedRank swaps in the window"}
    text = json.dumps(result, indent=2) + "\n"
    if args.out:
        with open(args.out, "w") as f:
            f.write(text)
    print(text)
    print(f"rpc calls={rpc.calls} retries={rpc.retries}", file=sys.stderr)


def _write_state(path, state):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(state, f)
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp, path)


def cmd_pull(args):
    rpc = Rpc(args.rpc)
    pool_id = args.pool.lower()
    start, end = resolve_range(rpc, args)
    out = args.out or os.path.join(os.path.dirname(os.path.abspath(__file__)), "data",
                                   f"{pool_id[2:10]}-{start}-{end}.csv")
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    part, state_path = out + ".part", out + ".part.state"
    want = {"pool": pool_id, "fromBlock": start, "toBlock": end}

    state = None
    if os.path.exists(state_path):
        with open(state_path) as f:
            state = json.load(f)
        if {k: state.get(k) for k in want} != want:
            sys.exit(f"{state_path} is for a different pull: {state}")
    if state is None:
        state = dict(want, next=start, bytes=len(HEADER), rows=0)
        with open(part, "w") as f:
            f.write(HEADER)
        _write_state(state_path, state)
    else:
        print(f"resuming at block {state['next']} ({state['rows']} rows)", file=sys.stderr)
    with open(part, "r+") as f:  # drop anything written after the last saved state
        f.truncate(state["bytes"])

    def fetch_sorted(c):
        a, b = c
        logs = [l for l in get_logs(rpc, a, b, pool_id) if not l.get("removed")]
        for l in logs:
            if l["topics"][1].lower() != pool_id:
                sys.exit(f"RPC returned a log for another pool: {l}")
        logs.sort(key=lambda l: (int(l["blockNumber"], 16), int(l["logIndex"], 16)))
        return b, len(logs), "".join(csv_row(l) for l in logs)

    todo = list(chunks(state["next"], end))
    batch_size = max(1, args.workers * 4)
    with open(part, "a") as f, concurrent.futures.ThreadPoolExecutor(args.workers) as pool:
        for idx in range(0, len(todo), batch_size):
            batch = todo[idx:idx + batch_size]
            batch_count = 0
            last_b = state["next"] - 1
            for b, count, rows_text in pool.map(fetch_sorted, batch):
                f.write(rows_text)
                batch_count += count
                last_b = b
            f.flush()
            os.fsync(f.fileno())
            state.update(next=last_b + 1, bytes=f.tell(), rows=state["rows"] + batch_count)
            _write_state(state_path, state)
            print(f"  {last_b}/{end} rows={state['rows']}", file=sys.stderr)

    with open(part, "rb") as f:
        raw = f.read()
    sha_csv = hashlib.sha256(raw).hexdigest()
    final = out
    if len(raw) > GZIP_OVER:
        final = out + ".gz"
        with open(final, "wb") as f:  # mtime=0 and no filename keep the .gz reproducible
            with gzip.GzipFile(filename="", mode="wb", fileobj=f, mtime=0) as g:
                g.write(raw)
        os.remove(part)
    else:
        os.replace(part, out)
    os.remove(state_path)

    key = pool_key(rpc, pool_id)
    meta = {
        "chainId": CHAIN_ID,
        "poolManager": POOL_MANAGER,
        "poolId": pool_id,
        "poolKey": key,
        "event": "Swap(bytes32 indexed id,address indexed sender,int128 amount0,"
                 "int128 amount1,uint160 sqrtPriceX96,uint128 liquidity,int24 tick,uint24 fee)",
        "fromBlock": start,
        "toBlock": end,
        "fromTimestamp": block_ts(rpc, start),
        "toTimestamp": block_ts(rpc, end),
        "rpc": args.rpc,
        "rows": raw.count(b"\n") - 1,
        "csv": os.path.basename(out),
        "csvBytes": len(raw),
        "csvSha256": sha_csv,
        "gzipped": final != out,
        "columns": HEADER.strip().split(","),
        "notes": "sorted by (block_number, log_index); amounts are signed raw units "
                 "from the swapper's view (negative = paid into pool) per v4 Swap; "
                 "currency0 = native ETH (18 dp), currency1 = USDC (6 dp); fee is in "
                 "hundredths of a bip",
    }
    if final != out:
        with open(final, "rb") as f:
            meta["gzSha256"] = hashlib.sha256(f.read()).hexdigest()
    with open(os.path.splitext(out)[0] + ".meta.json", "w") as f:
        f.write(json.dumps(meta, indent=2) + "\n")
    print(json.dumps({k: meta[k] for k in ("rows", "csvBytes", "csvSha256", "gzipped")}))
    print(f"wrote {final}; rpc calls={rpc.calls} retries={rpc.retries}", file=sys.stderr)


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    for name in ("discover", "pull"):
        s = sub.add_parser(name)
        s.add_argument("--rpc", default=DEFAULT_RPC)
        s.add_argument("--from-block", type=int)
        s.add_argument("--to-block", type=int, help="default: the finalized block")
        s.add_argument("--days", type=float, default=7.0,
                       help="window length when --from-block is not given")
        s.add_argument("--out")
    sub.choices["discover"].add_argument("--top", type=int, default=40)
    sub.choices["discover"].add_argument("--workers", type=int, default=4)
    sub.choices["pull"].add_argument("--pool", required=True, help="bytes32 pool id")
    sub.choices["pull"].add_argument("--workers", type=int, default=4)
    args = p.parse_args()
    {"discover": cmd_discover, "pull": cmd_pull}[args.cmd](args)


if __name__ == "__main__":
    main()
