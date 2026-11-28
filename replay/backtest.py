#!/usr/bin/env python3
"""Replay a week of real ETH/USDC v4 swaps through three model vaults and write their daily epochs.

Usage: python3 -I replay/backtest.py [--capital USDC] [--out DIR]   (stdlib only, deterministic)

Reads  replay/data/<pool>-<from>-<to>.csv and its .meta.json.
Writes replay/out/epochs.json and replay/out/epochs.csv.

The vault is a small concentrated LP added on top of the recorded pool: it earns its share of each
swap's fee but never moves the price. Assets are modelled in raw token units with the same integer
formulas the contracts use (TickMath, SqrtPriceMath, LiquidityAmounts, Valuation), so the Foundry
replay test can re-derive every NAV and HODL value from these holdings and match to the wei.
Every assumption, and the direction it biases the result, is listed in replay/BACKTEST.md.
"""
import argparse
import csv
import hashlib
import json
import os
from fractions import Fraction

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "data", "3258f413-63592198-64196998.csv")
META = DATA[: -len(".csv")] + ".meta.json"
DEFAULT_OUT = os.path.join(HERE, "out")

Q96 = 1 << 96
Q192 = 1 << 192
PIPS = 1_000_000
TICK_SPACING = 10
EPOCH_SECONDS = 86_400
EPOCHS = 7
USDC = 10**6
DEFAULT_CAPITAL_USDC = 1_000  # split 50/50 by value at the opening price; see BACKTEST.md on size

# name, half-width in ticks, re-centre policy
STRATEGIES = [
    ("wide", 4_000, "never"),  # 1.0001^4000 = 1.49: about -33% to +49%; never leaves range this week
    ("narrow", 100, "on_exit"),  # 1.0001^100 = 1.010
    ("moderate", 490, "once_per_epoch"),  # 1.0001^490 = 1.050
]
LABELS = {
    "wide": "Wide passive (-33%/+49%, never rebalanced)",
    "narrow": "Narrow churn (\u00b11%, re-centred on every exit)",
    "moderate": "Moderate curator (\u00b15%, at most one re-centre per day)",
}


# ---------------------------------------------------------------- v4 integer math (ports)

MAX_UINT256 = (1 << 256) - 1
_TICK_RATIOS = [
    (0x2, 0xFFF97272373D413259A46990580E213A),
    (0x4, 0xFFF2E50F5F656932EF12357CF3C7FDCC),
    (0x8, 0xFFE5CACA7E10E4E61C3624EAA0941CD0),
    (0x10, 0xFFCB9843D60F6159C9DB58835C926644),
    (0x20, 0xFF973B41FA98C081472E6896DFB254C0),
    (0x40, 0xFF2EA16466C96A3843EC78B326B52861),
    (0x80, 0xFE5DEE046A99A2A811C461F1969C3053),
    (0x100, 0xFCBE86C7900A88AEDCFFC83B479AA3A4),
    (0x200, 0xF987A7253AC413176F2B074CF7815E54),
    (0x400, 0xF3392B0822B70005940C7A398E4B70F3),
    (0x800, 0xE7159475A2C29B7443B29C7FA6E889D9),
    (0x1000, 0xD097F3BDFD2022B8845AD8F792AA5825),
    (0x2000, 0xA9F746462D870FDF8A65DC1F90E061E5),
    (0x4000, 0x70D869A156D2A1B890BB3DF62BAF32F7),
    (0x8000, 0x31BE135F97D08FD981231505542FCFA6),
    (0x10000, 0x9AA508B5B7A84E1C677DE54F3E99BC9),
    (0x20000, 0x5D6AF8DEDB81196699C329225EE604),
    (0x40000, 0x2216E584F5FA1EA926041BEDFE98),
    (0x80000, 0x48A170391F7DC42444E8FA2),
]


def sqrt_price_at_tick(tick):
    """TickMath.getSqrtPriceAtTick."""
    abs_tick = abs(tick)
    price = 0xFFFCB933BD6FAD37AA2D162D1A594001 if abs_tick & 1 else 1 << 128
    for bit, ratio in _TICK_RATIOS:
        if abs_tick & bit:
            price = (price * ratio) >> 128
    if tick > 0:
        price = MAX_UINT256 // price
    return (price + (1 << 32) - 1) >> 32


def cdiv(a, b):
    return -(-a // b)


def amount0_delta(sa, sb, liquidity, round_up):
    """SqrtPriceMath.getAmount0Delta."""
    if sa > sb:
        sa, sb = sb, sa
    n = (liquidity << 96) * (sb - sa)
    return cdiv(cdiv(n, sb), sa) if round_up else n // sb // sa


def amount1_delta(sa, sb, liquidity, round_up):
    """SqrtPriceMath.getAmount1Delta."""
    n = liquidity * abs(sb - sa)
    return cdiv(n, Q96) if round_up else n // Q96


def liquidity_for_amounts(sp, sa, sb, a0, a1):
    """LiquidityAmounts.getLiquidityForAmounts."""

    def l0(x, y, amount):
        return amount * (x * y // Q96) // (y - x)

    def l1(x, y, amount):
        return amount * Q96 // (y - x)

    if sp <= sa:
        return l0(sa, sb, a0)
    if sp < sb:
        return min(l0(sp, sb, a0), l1(sa, sp, a1))
    return l1(sa, sb, a1)


def position_amounts(sp, sa, sb, liquidity, round_up):
    if liquidity == 0:
        return 0, 0
    if sp <= sa:
        return amount0_delta(sa, sb, liquidity, round_up), 0
    if sp < sb:
        return amount0_delta(sp, sb, liquidity, round_up), amount1_delta(sa, sp, liquidity, round_up)
    return 0, amount1_delta(sa, sb, liquidity, round_up)


def quote(a0, a1, sp):
    """Valuation.quote: a0 * price + a1 in token1 units, rounded down."""
    assert sp < 1 << 128  # the branch Valuation takes for every price in this data
    return a1 + a0 * sp * sp // Q192


def to_amount0(value1, sp):
    return value1 * Q192 // (sp * sp)


# ---------------------------------------------------------------- vault model


class Vault:
    def __init__(self, name, half_width, policy, a0, a1):
        self.name, self.half_width, self.policy = name, half_width, policy
        self.idle0, self.idle1 = a0, a1
        self.liquidity, self.tick_lower, self.tick_upper = 0, 0, 0
        self.sqrt_lower = self.sqrt_upper = 0
        # Fees accrued to the position and not yet collected, in X128 like v4's fee growth, so a small
        # share of a small swap is not floored away swap by swap.
        self.owed0_x128 = self.owed1_x128 = 0
        self.reset_epoch()

    def reset_epoch(self):
        self.fees0 = self.fees1 = 0
        self.recentres = 0
        self.swap_fee0 = self.swap_fee1 = 0
        self.in_range_swaps = 0

    def holdings_at(self, sp):
        p0, p1 = position_amounts(sp, self.sqrt_lower, self.sqrt_upper, self.liquidity, False)
        return self.idle0 + p0, self.idle1 + p1

    def collect(self):
        """Move whole owed units to idle; they count as this epoch's fees, as Charter counts collected fees."""
        owed0, owed1 = self.owed0_x128 >> 128, self.owed1_x128 >> 128
        self.owed0_x128 -= owed0 << 128
        self.owed1_x128 -= owed1 << 128
        self.idle0 += owed0
        self.idle1 += owed1
        self.fees0 += owed0
        self.fees1 += owed1

    def accrue(self, pre, post, in0, fee_amount, pool_liquidity):
        """Credit this swap's fee share. The swap moved the price pre -> post; liquidity is the pool's
        active liquidity after the swap (the event field), taken as constant along the path."""
        if self.liquidity == 0 or fee_amount == 0:
            return
        sl, su, lv = self.sqrt_lower, self.sqrt_upper, self.liquidity
        if pre == post:
            if not (sl <= pre < su):
                return
            num, den = 1, 1
        elif in0:
            # Price falls. Token0 in per unit of 1/sqrtP moved, so weight the overlap in 1/sqrtP.
            hi, lo = min(pre, su), max(post, sl)
            if hi <= lo:
                return
            num, den = (hi - lo) * pre * post, (pre - post) * hi * lo
        else:
            # Price rises. Token1 in per unit of sqrtP moved.
            lo, hi = max(pre, sl), min(post, su)
            if hi <= lo:
                return
            num, den = hi - lo, post - pre
        earned_x128 = (fee_amount * num * lv << 128) // (den * (pool_liquidity + lv))
        if in0:
            self.owed0_x128 += earned_x128
        else:
            self.owed1_x128 += earned_x128
        self.in_range_swaps += 1

    def recentre(self, sp, tick, fee_pips):
        """Pull everything, swap to the new range's ratio at the pool price paying the pool fee on the
        input (no price impact), and re-add the most liquidity the balances allow."""
        p0, p1 = position_amounts(sp, self.sqrt_lower, self.sqrt_upper, self.liquidity, False)
        self.collect()
        a0, a1 = self.idle0 + p0, self.idle1 + p1

        centre = (tick + TICK_SPACING // 2) // TICK_SPACING * TICK_SPACING
        tl, tu = centre - self.half_width, centre + self.half_width
        sl, su = sqrt_price_at_tick(tl), sqrt_price_at_tick(tu)

        # Value fraction the range wants in token1 at sp, from a reference liquidity.
        ref = 1 << 64
        n0, n1 = position_amounts(sp, sl, su, ref, False)
        price = Fraction(sp * sp, Q192)
        r1 = Fraction(n1) / (n0 * price + n1)
        f = Fraction(fee_pips, PIPS)
        value = a0 * price + a1
        if a1 > r1 * value:
            x1 = int((a1 - r1 * value) / (1 - r1 * f))
            fee = cdiv(x1 * fee_pips, PIPS)
            a1 -= x1
            a0 += to_amount0(x1 - fee, sp)
            self.swap_fee1 += fee
        else:
            r0 = 1 - r1
            x0 = int((a0 * price - r0 * value) / (price * (1 - r0 * f)))
            fee = cdiv(x0 * fee_pips, PIPS)
            a0 -= x0
            a1 += (x0 - fee) * sp * sp // Q192
            self.swap_fee0 += fee

        liquidity = liquidity_for_amounts(sp, sl, su, a0, a1)
        while True:
            u0, u1 = position_amounts(sp, sl, su, liquidity, True)
            if u0 <= a0 and u1 <= a1:
                break
            liquidity -= 1
        self.liquidity, self.tick_lower, self.tick_upper = liquidity, tl, tu
        self.sqrt_lower, self.sqrt_upper = sl, su
        self.idle0, self.idle1 = a0 - u0, a1 - u1

    def wants_recentre(self, tick):
        if self.liquidity == 0:
            return True  # the first deploy, whatever the policy
        if self.tick_lower <= tick < self.tick_upper or self.policy == "never":
            return False
        return self.policy == "on_exit" or self.recentres == 0


# ---------------------------------------------------------------- replay


def fmt_units(raw, decimals):
    sign = "-" if raw < 0 else ""
    q, r = divmod(abs(raw), 10**decimals)
    return f"{sign}{q}.{r:0{decimals}d}"


def price_str(sp):
    """USDC per ETH, 2 decimals, from integer math only."""
    cents = sp * sp * 10**12 * 100 // Q192
    return fmt_units(cents, 2)


def read_swaps(data_path):
    with open(data_path, newline="") as f:
        for row in csv.DictReader(f):
            yield (
                int(row["block_timestamp"]),
                int(row["amount0"]),
                int(row["amount1"]),
                int(row["sqrt_price_x96"]),
                int(row["liquidity"]),
                int(row["tick"]),
                int(row["fee"]),
            )


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", default=DATA, help="path to swap CSV (paired with .meta.json)")
    ap.add_argument("--capital", type=int, default=DEFAULT_CAPITAL_USDC, help="starting capital in whole USDC")
    ap.add_argument("--out", default=DEFAULT_OUT)
    args = ap.parse_args()
    capital = args.capital
    data_path = args.data
    meta_path = data_path[:-len(".csv")] + ".meta.json"

    with open(meta_path) as f:
        meta = json.load(f)
    with open(data_path, "rb") as f:
        sha = hashlib.sha256(f.read()).hexdigest()
    assert sha == meta["csvSha256"], "CSV does not match its .meta.json"
    t0 = meta["fromTimestamp"]

    swaps = read_swaps(data_path)
    first = next(swaps)
    sp, tick = first[3], first[5]
    open1 = capital * USDC // 2
    open0 = to_amount0(open1, sp)
    vaults = [Vault(n, w, p, open0, open1) for n, w, p in STRATEGIES]

    epochs = {v.name: [] for v in vaults}
    baskets = {v.name: (open0, open1) for v in vaults}
    epoch, epoch_open_sp = 0, sp
    pool = {"fee0": 0, "fee1": 0, "swaps": 0}

    for v in vaults:
        v.recentre(sp, tick, first[6])

    def close_epoch(close_sp):
        pool_value = quote(pool["fee0"], pool["fee1"], close_sp)
        for v in vaults:
            v.collect()  # Charter collects the position's fees when it settles
            b0, b1 = baskets[v.name]
            h0, h1 = v.holdings_at(close_sp)
            fees_value = quote(v.fees0, v.fees1, close_sp)
            epochs[v.name].append(
                {
                    "epoch": epoch,
                    "startTs": t0 + epoch * EPOCH_SECONDS,
                    "endTs": t0 + (epoch + 1) * EPOCH_SECONDS,
                    "openSqrtPriceX96": str(epoch_open_sp),
                    "closeSqrtPriceX96": str(close_sp),
                    "openPrice": price_str(epoch_open_sp),
                    "closePrice": price_str(close_sp),
                    "hodl0": str(b0),
                    "hodl1": str(b1),
                    "idle0": str(v.idle0),
                    "idle1": str(v.idle1),
                    "liquidity": str(v.liquidity),
                    "tickLower": v.tick_lower,
                    "tickUpper": v.tick_upper,
                    "fees0": str(v.fees0),
                    "fees1": str(v.fees1),
                    "nav": str(quote(h0, h1, close_sp)),
                    "hodlValue": str(quote(b0, b1, close_sp)),
                    "feesValue": str(fees_value),
                    "recentres": v.recentres,
                    "recentreSwapFeesValue": str(quote(v.swap_fee0, v.swap_fee1, close_sp)),
                    "inRangeSwaps": v.in_range_swaps,
                    "poolFeesValue": str(pool_value),
                    "poolSwaps": pool["swaps"],
                    "feeCaptureBps": fees_value * 10_000 // pool_value,
                }
            )
            baskets[v.name] = (h0, h1)  # the next epoch opens on these holdings at the same price
            v.reset_epoch()
        pool.update(fee0=0, fee1=0, swaps=0)

    for ts, amount0, amount1, post, liquidity, post_tick, fee_pips in swaps:
        e = min((ts - t0) // EPOCH_SECONDS, EPOCHS - 1)
        while epoch < e:
            close_epoch(sp)
            epoch += 1
            epoch_open_sp = sp
        in0 = amount0 < 0
        fee_amount = (-amount0 if in0 else -amount1) * fee_pips // PIPS
        pool["fee0" if in0 else "fee1"] += fee_amount
        pool["swaps"] += 1
        for v in vaults:
            v.accrue(sp, post, in0, fee_amount, liquidity)
            if v.wants_recentre(post_tick):
                v.recentre(post, post_tick, fee_pips)
                v.recentres += 1
        sp = post
    close_epoch(sp)

    result = {
        "source": {
            "csv": os.path.basename(data_path),
            "csvSha256": sha,
            "poolId": meta["poolId"],
            "fromTimestamp": t0,
            "toTimestamp": meta["toTimestamp"],
            "openSqrtPriceX96": str(first[3]),
            "openPrice": price_str(first[3]),
            "closePrice": price_str(sp),
        },
        "params": {
            "capitalUsdc": capital,
            "epochSeconds": EPOCH_SECONDS,
            "tickSpacing": TICK_SPACING,
            "token0Decimals": 18,
            "token1Decimals": 6,
        },
        "strategyCount": len(vaults),
        "epochCount": EPOCHS,
        "open0": str(open0),
        "open1": str(open1),
        "strategies": [
            {"name": v.name, "label": LABELS[v.name], "halfWidthTicks": v.half_width, "policy": v.policy, "epochs": epochs[v.name]}
            for v in vaults
        ],
    }
    os.makedirs(args.out, exist_ok=True)
    with open(os.path.join(args.out, "epochs.json"), "w") as f:
        json.dump(result, f, indent=2)
        f.write("\n")

    cols = ["strategy", "epoch", "openPrice", "closePrice", "navUsdc", "hodlUsdc", "navMinusHodlUsdc", "feesUsdc", "recentres", "recentreSwapFeesUsdc", "poolFeesUsdc", "feeCaptureBps"]
    with open(os.path.join(args.out, "epochs.csv"), "w", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(cols)
        for s in result["strategies"]:
            for r in s["epochs"]:
                nav, hodl = int(r["nav"]), int(r["hodlValue"])
                w.writerow([s["name"], r["epoch"], r["openPrice"], r["closePrice"], fmt_units(nav, 6), fmt_units(hodl, 6), fmt_units(nav - hodl, 6), fmt_units(int(r["feesValue"]), 6), r["recentres"], fmt_units(int(r["recentreSwapFeesValue"]), 6), fmt_units(int(r["poolFeesValue"]), 6), r["feeCaptureBps"]])

    print(f"price {price_str(first[3])} -> {price_str(sp)} USDC/ETH over {EPOCHS} daily epochs")
    for s in result["strategies"]:
        e = s["epochs"]
        fees = sum(int(r["feesValue"]) for r in e)
        rec = sum(r["recentres"] for r in e)
        hodl0 = quote(open0, open1, sp)
        nav = int(e[-1]["nav"])
        print(f"{s['name']:9s} nav {fmt_units(nav, 6):>14s}  hodl(week) {fmt_units(hodl0, 6):>14s}  nav-hodl {fmt_units(nav - hodl0, 6):>12s}  fees {fmt_units(fees, 6):>11s}  recentres {rec}")


if __name__ == "__main__":
    main()
