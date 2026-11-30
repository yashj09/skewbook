#!/usr/bin/env python3
"""Replay 160,472 real Unichain ETH/USDC v4 swaps across SkewBook tiers vs Passive v3 benchmarks.

Usage:
  python3 -I replay/backtest.py
  python3 -I replay/backtest.py --data replay/data/3258f413-64494400-65099200.csv --out replay/out/rising

Zero external dependencies (stdlib only). All ASMath and v4 arithmetic uses exact integer
floor/ceil formulas matching Solidity (`src/libraries/ASMath.sol` and `test/replay/SkewBookReplay.t.sol`).
"""
import argparse
import csv
import hashlib
import json
import math
import os
from fractions import Fraction

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_DATA = os.path.join(HERE, "data", "3258f413-63592198-64196998.csv")
DEFAULT_OUT = os.path.join(HERE, "out")

Q96 = 1 << 96
Q128 = 1 << 128
Q192 = 1 << 192
MAX_UINT128 = (1 << 128) - 1
MAX_UINT256 = (1 << 256) - 1

BPS = 10_000
WAD = 10**18
PIPS = 1_000_000
TICK_SPACING = 10
EPOCH_SECONDS = 86_400
EPOCHS = 7
USDC = 10**6
DEFAULT_CAPITAL_USDC = 1_000

# Exact ASMath.sol constants
MIN_VOL_BPS = 50
BASE_VOL_BPS = 180
MAX_VOL_BPS = 2_500
MIN_VAR_WAD = 25 * 10**16
MAX_VAR_WAD = 100 * WAD
RESERVATION_SCALE = 50
VOL_EWMA_ALPHA_BPS = 1_500
VOL_STEP_SCALE_BPS = 180

# Exact TickMath constants from Uniswap v4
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

PASSIVE_STRATEGIES = [
    ("passive_wide", 4_000, "never"),
    ("passive_moderate", 490, "once_per_epoch"),
    ("passive_narrow", 100, "on_exit"),
]

# Competitive ETH/USDC SkewBook tiers competing directly against the 5 bps Unichain v4 pool
SKEWBOOK_TIERS = [
    ("skewbook_safe", {"gammaBps": 2_500, "baseSpreadBps": 6, "kappaBps": 4, "targetSkewBps": 0, "maxShiftBps": 120, "maxSwapFractionBps": 2_000}),
    ("skewbook_balanced", {"gammaBps": 5_000, "baseSpreadBps": 5, "kappaBps": 3, "targetSkewBps": 0, "maxShiftBps": 150, "maxSwapFractionBps": 2_000}),
    ("skewbook_aggressive", {"gammaBps": 9_000, "baseSpreadBps": 4, "kappaBps": 2, "targetSkewBps": 0, "maxShiftBps": 250, "maxSwapFractionBps": 2_000}),
]

LABELS = {
    "passive_wide": "Passive v3 Wide (-33%/+49%, no rebalance)",
    "passive_moderate": "Passive v3 Moderate (+/-5%, 1x/day)",
    "passive_narrow": "Passive v3 Narrow (+/-1%, exit churn)",
    "skewbook_safe": "SkewBook Safe (gamma=0.25, base=6 bps)",
    "skewbook_balanced": "SkewBook Balanced (gamma=0.50, base=5 bps)",
    "skewbook_aggressive": "SkewBook Aggressive (gamma=0.90, base=4 bps)",
}

STRATEGY_ORDER = [
    "skewbook_balanced",
    "skewbook_safe",
    "skewbook_aggressive",
    "passive_wide",
    "passive_moderate",
    "passive_narrow",
]


# ---------------------------------------------------------------- exact integer helpers


def cdiv(a, b):
    return -(-a // b)


def mul_div(a, b, den):
    return (a * b) // den


def mul_div_up(a, b, den):
    return cdiv(a * b, den)


def sqrt_price_at_tick(tick):
    abs_tick = abs(tick)
    price = 0xFFFCB933BD6FAD37AA2D162D1A594001 if abs_tick & 1 else 1 << 128
    for bit, ratio in _TICK_RATIOS:
        if abs_tick & bit:
            price = (price * ratio) >> 128
    if tick > 0:
        price = MAX_UINT256 // price
    return (price + (1 << 32) - 1) >> 32


def amount0_delta(sa, sb, liquidity, round_up):
    if sa > sb:
        sa, sb = sb, sa
    n = (liquidity << 96) * (sb - sa)
    return cdiv(cdiv(n, sb), sa) if round_up else n // sb // sa


def amount1_delta(sa, sb, liquidity, round_up):
    n = liquidity * abs(sb - sa)
    return cdiv(n, Q96) if round_up else n // Q96


def liquidity_for_amounts(sp, sa, sb, a0, a1):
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
    assert sp <= MAX_UINT128
    return a1 + (a0 * (sp * sp) // Q192)


def to_amount0(value1, sp):
    return (value1 * Q192) // (sp * sp)


# ---------------------------------------------------------------- exact ASMath.sol integer port


def as_mul0_to_1(amount0, sp, round_up):
    if amount0 == 0:
        return 0
    if sp <= MAX_UINT128:
        return mul_div_up(amount0, sp * sp, Q192) if round_up else mul_div(amount0, sp * sp, Q192)
    px128 = mul_div(sp, sp, 1 << 64)
    return mul_div_up(amount0, px128, Q128) if round_up else mul_div(amount0, px128, Q128)


def as_mul1_to_0(amount1, sp, round_up):
    if amount1 == 0:
        return 0
    if sp <= MAX_UINT128:
        return mul_div_up(amount1, Q192, sp * sp) if round_up else mul_div(amount1, Q192, sp * sp)
    px128 = mul_div(sp, sp, 1 << 64) if round_up else mul_div_up(sp, sp, 1 << 64)
    return mul_div_up(amount1, Q128, px128) if round_up else mul_div(amount1, Q128, px128)


def as_inventory_skew_bps(r0, r1, sp, target_skew_bps):
    val0 = as_mul0_to_1(r0, sp, False)
    total = val0 + r1
    if total == 0:
        return 0
    if val0 >= r1:
        raw = mul_div(val0 - r1, BPS, total)
    else:
        raw = -mul_div(r1 - val0, BPS, total)
    shifted = raw - target_skew_bps
    return max(-BPS, min(BPS, shifted))


def as_variance_factor_wad(sigma_bps):
    clamped = max(MIN_VOL_BPS, min(MAX_VOL_BPS, sigma_bps))
    ratio_wad = mul_div(clamped, WAD, BASE_VOL_BPS)
    var_wad = mul_div(ratio_wad, ratio_wad, WAD)
    return max(MIN_VAR_WAD, min(MAX_VAR_WAD, var_wad))


def as_reservation_shift_bps(skew_bps, params, var_wad):
    abs_skew = abs(skew_bps)
    mag = mul_div(abs_skew * params["gammaBps"] * RESERVATION_SCALE, var_wad, BPS * BPS * WAD)
    if mag > params["maxShiftBps"]:
        mag = params["maxShiftBps"]
    return mag if skew_bps >= 0 else -mag


def as_half_spread_bps(params, var_wad):
    vol_add = mul_div(params["kappaBps"] * params["gammaBps"], var_wad, BPS * WAD)
    total = params["baseSpreadBps"] + vol_add
    return max(1, min(BPS - 1, total))


def as_effective_spread_bps(zero_for_one, q_pre, q_post, params, var_wad):
    shift_pre = as_reservation_shift_bps(q_pre, params, var_wad)
    shift_post = as_reservation_shift_bps(q_post, params, var_wad)
    avg_shift = int((shift_pre + shift_post) / 2)  # truncates toward zero like Solidity int256 division
    h_spread = as_half_spread_bps(params, var_wad)
    net = (h_spread + avg_shift) if zero_for_one else (h_spread - avg_shift)
    if net >= BPS:
        net = BPS - 1
    elif net <= -BPS:
        net = -BPS + 1
    return avg_shift, h_spread, net


def _apply_out(amt_in, zero_for_one, sp, spread_bps):
    fair_out = as_mul0_to_1(amt_in, sp, False) if zero_for_one else as_mul1_to_0(amt_in, sp, False)
    return mul_div(fair_out, BPS - spread_bps, BPS)


def as_quote_exact_in(r0, r1, sp, params, sigma_bps, zero_for_one, amt_in):
    if amt_in <= 0:
        return None
    out_reserve = r1 if zero_for_one else r0
    max_out = mul_div(out_reserve, params["maxSwapFractionBps"], BPS)
    if max_out == 0:
        return None
    var_wad = as_variance_factor_wad(sigma_bps)
    q_pre = as_inventory_skew_bps(r0, r1, sp, params["targetSkewBps"])

    _, _, init_spread = as_effective_spread_bps(zero_for_one, q_pre, q_pre, params, var_wad)
    approx_out = _apply_out(amt_in, zero_for_one, sp, init_spread)
    if approx_out > max_out:
        return None

    r0_mid = r0 + amt_in if zero_for_one else (r0 - approx_out if r0 > approx_out else 0)
    r1_mid = (r1 - approx_out if r1 > approx_out else 0) if zero_for_one else r1 + amt_in
    q_mid = as_inventory_skew_bps(r0_mid, r1_mid, sp, params["targetSkewBps"])

    avg_shift, h_spread, final_spread = as_effective_spread_bps(zero_for_one, q_pre, q_mid, params, var_wad)
    final_out = _apply_out(amt_in, zero_for_one, sp, final_spread)
    if final_out == 0 or final_out > max_out:
        return None

    r0_post = r0 + amt_in if zero_for_one else r0 - final_out
    r1_post = r1 - final_out if zero_for_one else r1 + amt_in
    q_post = as_inventory_skew_bps(r0_post, r1_post, sp, params["targetSkewBps"])
    return {
        "amountIn": amt_in,
        "amountOut": final_out,
        "reservationShiftBps": avg_shift,
        "halfSpreadBps": h_spread,
        "effectiveSpreadBps": final_spread,
        "preSkewBps": q_pre,
        "postSkewBps": q_post,
    }


def as_update_volatility(sigma_bps, last_clock, last_tick, current_tick, current_clock):
    if last_clock == 0:
        return (BASE_VOL_BPS if sigma_bps < MIN_VOL_BPS else sigma_bps), current_clock, current_tick
    d_tick = abs(current_tick - last_tick)
    if current_clock <= last_clock and d_tick == 0:
        return sigma_bps, last_clock, last_tick
    dt = (current_clock - last_clock) if current_clock > last_clock else 1
    sqrt_dt = math.isqrt(dt) or 1
    inst_vol = MIN_VOL_BPS + mul_div(d_tick * VOL_STEP_SCALE_BPS, 1, sqrt_dt)
    if inst_vol > MAX_VOL_BPS:
        inst_vol = MAX_VOL_BPS
    blended = (sigma_bps * (BPS - VOL_EWMA_ALPHA_BPS) + inst_vol * VOL_EWMA_ALPHA_BPS) // BPS
    blended = max(MIN_VOL_BPS, min(MAX_VOL_BPS, blended))
    next_clock = current_clock if current_clock > last_clock else last_clock
    return blended, next_clock, current_tick


# ---------------------------------------------------------------- Strategy Vault Models


class PassiveVault:
    def __init__(self, name, half_width, policy, a0, a1):
        self.name, self.half_width, self.policy = name, half_width, policy
        self.idle0, self.idle1 = a0, a1
        self.liquidity = self.tick_lower = self.tick_upper = 0
        self.sqrt_lower = self.sqrt_upper = 0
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
        owed0, owed1 = self.owed0_x128 >> 128, self.owed1_x128 >> 128
        self.owed0_x128 -= owed0 << 128
        self.owed1_x128 -= owed1 << 128
        self.idle0 += owed0
        self.idle1 += owed1
        self.fees0 += owed0
        self.fees1 += owed1

    def accrue(self, pre, post, in0, fee_amount, pool_liquidity):
        if self.liquidity == 0 or fee_amount == 0:
            return
        sl, su, lv = self.sqrt_lower, self.sqrt_upper, self.liquidity
        if pre == post:
            if not (sl <= pre < su):
                return
            num, den = 1, 1
        elif in0:
            hi, lo = min(pre, su), max(post, sl)
            if hi <= lo:
                return
            num, den = (hi - lo) * pre * post, (pre - post) * hi * lo
        else:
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
        p0, p1 = position_amounts(sp, self.sqrt_lower, self.sqrt_upper, self.liquidity, False)
        self.collect()
        a0, a1 = self.idle0 + p0, self.idle1 + p1

        centre = (tick + TICK_SPACING // 2) // TICK_SPACING * TICK_SPACING
        tl, tu = centre - self.half_width, centre + self.half_width
        sl, su = sqrt_price_at_tick(tl), sqrt_price_at_tick(tu)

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

        liq = liquidity_for_amounts(sp, sl, su, a0, a1)
        while True:
            u0, u1 = position_amounts(sp, sl, su, liq, True)
            if u0 <= a0 and u1 <= a1:
                break
            liq -= 1
        self.liquidity, self.tick_lower, self.tick_upper = liq, tl, tu
        self.sqrt_lower, self.sqrt_upper = sl, su
        self.idle0, self.idle1 = a0 - u0, a1 - u1

    def wants_recentre(self, tick):
        if self.liquidity == 0:
            return True
        if self.tick_lower <= tick < self.tick_upper or self.policy == "never":
            return False
        return self.policy == "on_exit" or self.recentres == 0


class SkewBookVault:
    """Faithful integer simulation of SkewBook hook driven by Unichain v4 swap flow."""

    def __init__(self, name, params, r0, r1, init_tick, init_block):
        self.name = name
        self.params = params
        self.r0 = r0
        self.r1 = r1
        self.sigma_bps = BASE_VOL_BPS
        self.last_clock = init_block
        self.last_tick = init_tick
        # Calibrate constant liquidity density matching initial moderate band (`+-490` ticks)
        sl = sqrt_price_at_tick(init_tick - 490)
        su = sqrt_price_at_tick(init_tick + 490)
        sp0 = sqrt_price_at_tick(init_tick)
        self.ref_liquidity = liquidity_for_amounts(sp0, sl, su, r0, r1)
        self.total_swaps = 0
        self.total_discounts = 0
        self.reset_epoch()

    def reset_epoch(self):
        self.spread_captured1 = 0
        self.epoch_swaps = 0
        self.discount_fills = 0
        self.max_abs_skew_bps = 0
        self.sigma_sum = 0
        self.sigma_samples = 0

    def step(self, pre_sp, post_tick, block_num, raw_in, zero_for_one, pool_liquidity, v3_cost_bps):
        if pool_liquidity <= 0 or raw_in <= 0:
            self.sigma_bps, self.last_clock, self.last_tick = as_update_volatility(
                self.sigma_bps, self.last_clock, self.last_tick, post_tick, block_num
            )
            return None

        # Route vault's proportional market share when SkewBook matches or beats competing v3 execution cost
        amt_in = (raw_in * self.ref_liquidity) // (pool_liquidity + self.ref_liquidity)
        executed = None
        if amt_in > (10**12 if zero_for_one else 10_000):
            q_res = as_quote_exact_in(self.r0, self.r1, pre_sp, self.params, self.sigma_bps, zero_for_one, amt_in)
            if q_res is not None and q_res["effectiveSpreadBps"] <= v3_cost_bps:
                executed = q_res
                if zero_for_one:
                    self.r0 += q_res["amountIn"]
                    self.r1 -= q_res["amountOut"]
                    in_val1 = as_mul0_to_1(q_res["amountIn"], pre_sp, False)
                    pnl1 = in_val1 - q_res["amountOut"]
                else:
                    self.r1 += q_res["amountIn"]
                    self.r0 -= q_res["amountOut"]
                    out_val1 = as_mul0_to_1(q_res["amountOut"], pre_sp, True)
                    pnl1 = q_res["amountIn"] - out_val1
                self.spread_captured1 += pnl1
                self.epoch_swaps += 1
                self.total_swaps += 1
                if q_res["effectiveSpreadBps"] < 0:
                    self.discount_fills += 1
                    self.total_discounts += 1
                abs_q = abs(q_res["postSkewBps"])
                if abs_q > self.max_abs_skew_bps:
                    self.max_abs_skew_bps = abs_q

        self.sigma_bps, self.last_clock, self.last_tick = as_update_volatility(
            self.sigma_bps, self.last_clock, self.last_tick, post_tick, block_num
        )
        self.sigma_sum += self.sigma_bps
        self.sigma_samples += 1
        return executed

    def holdings_at(self, _sp):
        return self.r0, self.r1


# ---------------------------------------------------------------- replay runner


def fmt_units(raw, decimals):
    sign = "-" if raw < 0 else ""
    q, r = divmod(abs(raw), 10**decimals)
    return f"{sign}{q}.{r:0{decimals}d}"


def price_str(sp):
    cents = sp * sp * 10**12 * 100 // Q192
    return fmt_units(cents, 2)


def read_swaps(data_path):
    with open(data_path, newline="") as f:
        for row in csv.DictReader(f):
            yield (
                int(row["block_number"]),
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
    ap.add_argument("--data", default=DEFAULT_DATA, help="path to swap CSV (paired with .meta.json)")
    ap.add_argument("--capital", type=int, default=DEFAULT_CAPITAL_USDC, help="starting capital in whole USDC")
    ap.add_argument("--out", default=DEFAULT_OUT)
    args = ap.parse_args()

    capital = args.capital
    data_path = args.data
    meta_path = data_path[: -len(".csv")] + ".meta.json"
    with open(meta_path) as f:
        meta = json.load(f)
    with open(data_path, "rb") as f:
        sha = hashlib.sha256(f.read()).hexdigest()
    assert sha == meta["csvSha256"], "CSV sha256 mismatch vs .meta.json"
    t0 = meta["fromTimestamp"]

    swaps = read_swaps(data_path)
    first = next(swaps)
    init_block, init_ts, _, _, sp, _, tick, init_fee = first
    open1 = capital * USDC // 2
    open0 = to_amount0(open1, sp)

    passives = [PassiveVault(n, w, p, open0, open1) for n, w, p in PASSIVE_STRATEGIES]
    for v in passives:
        v.recentre(sp, tick, init_fee)
        v.reset_epoch()

    skewbooks = [SkewBookVault(n, p, open0, open1, tick, init_block) for n, p in SKEWBOOK_TIERS]
    all_names = [s.name for s in skewbooks] + [p.name for p in passives]

    epochs = {name: [] for name in all_names}
    open_holdings = (open0, open1)
    epoch = 0
    epoch_open_sp = sp
    total_pool_swaps = 0
    pool = {"fee0": 0, "fee1": 0, "swaps": 0}

    def close_epoch(close_sp):
        pool_value = max(1, quote(pool["fee0"], pool["fee1"], close_sp))
        hodl_start_val = quote(open_holdings[0], open_holdings[1], close_sp)

        for pv in passives:
            pv.collect()
            h0, h1 = pv.holdings_at(close_sp)
            fees_val = quote(pv.fees0, pv.fees1, close_sp)
            nav_val = quote(h0, h1, close_sp)
            epochs[pv.name].append({
                "epoch": epoch,
                "startTs": t0 + epoch * EPOCH_SECONDS,
                "endTs": t0 + (epoch + 1) * EPOCH_SECONDS,
                "openPrice": price_str(epoch_open_sp),
                "closePrice": price_str(close_sp),
                "closeSqrtPriceX96": str(close_sp),
                "nav": str(nav_val),
                "hodlValue": str(hodl_start_val),
                "feesValue": str(fees_val),
                "recentres": pv.recentres,
                "inRangeSwaps": pv.in_range_swaps,
                "discountFills": 0,
                "avgSigmaBps": 0,
                "endSkewBps": 0,
                "reserve0": str(h0),
                "reserve1": str(h1),
                "poolSwaps": pool["swaps"],
            })
            pv.reset_epoch()

        for sb in skewbooks:
            h0, h1 = sb.holdings_at(close_sp)
            nav_val = quote(h0, h1, close_sp)
            avg_sigma = (sb.sigma_sum // sb.sigma_samples) if sb.sigma_samples > 0 else sb.sigma_bps
            end_skew = as_inventory_skew_bps(h0, h1, close_sp, sb.params["targetSkewBps"])
            epochs[sb.name].append({
                "epoch": epoch,
                "startTs": t0 + epoch * EPOCH_SECONDS,
                "endTs": t0 + (epoch + 1) * EPOCH_SECONDS,
                "openPrice": price_str(epoch_open_sp),
                "closePrice": price_str(close_sp),
                "closeSqrtPriceX96": str(close_sp),
                "nav": str(nav_val),
                "hodlValue": str(hodl_start_val),
                "feesValue": str(sb.spread_captured1),
                "recentres": 0,
                "inRangeSwaps": sb.epoch_swaps,
                "discountFills": sb.discount_fills,
                "avgSigmaBps": avg_sigma,
                "endSkewBps": end_skew,
                "reserve0": str(h0),
                "reserve1": str(h1),
                "poolSwaps": pool["swaps"],
            })
            sb.reset_epoch()

        pool.update(fee0=0, fee1=0, swaps=0)

    # Record clean Solidity-parity vectors on key swaps independently
    parity_vectors = []
    bal_sb = skewbooks[1]  # skewbook_balanced

    # Re-run exact stream with clean checkpointing BEFORE & AFTER
    first_blk, first_ts, first_a0, first_a1, first_post, first_liq, first_tick, first_fee = first
    in0 = first_a0 < 0
    in_amt = -first_a0 if in0 else -first_a1
    pool["fee0" if in0 else "fee1"] += cdiv(in_amt * first_fee, PIPS)
    pool["swaps"] += 1
    total_pool_swaps = 1
    for pv in passives:
        pv.accrue(sp, first_post, in0, cdiv(in_amt * first_fee, PIPS), first_liq)
    for sb in skewbooks:
        sb.step(sp, first_tick, first_blk, in_amt, in0, first_liq, first_fee // 100)
    sp, tick = first_post, first_tick

    next_parity_idx = 5_000
    for blk, ts, amount0, amount1, post, pool_liq, post_tick, fee_pips in swaps:
        e = min((ts - t0) // EPOCH_SECONDS, EPOCHS - 1)
        while epoch < e:
            close_epoch(sp)
            epoch += 1
            epoch_open_sp = sp

        in0 = amount0 < 0
        in_amt = -amount0 if in0 else -amount1
        fee_amount = cdiv(in_amt * fee_pips, PIPS)
        pool["fee0" if in0 else "fee1"] += fee_amount
        pool["swaps"] += 1
        total_pool_swaps += 1

        for pv in passives:
            pv.accrue(sp, post, in0, fee_amount, pool_liq)
            if pv.wants_recentre(post_tick):
                pv.recentre(post, post_tick, fee_pips)
                pv.recentres += 1

        v3_cost_bps = (fee_pips // 100) + abs(post_tick - tick) // 2
        for sb in skewbooks:
            if sb is bal_sb and total_pool_swaps >= next_parity_idx and pool_liq > 0:
                pre_r0, pre_r1, pre_sig, pre_clk, pre_tk = sb.r0, sb.r1, sb.sigma_bps, sb.last_clock, sb.last_tick
                q_out = sb.step(sp, post_tick, blk, in_amt, in0, pool_liq, v3_cost_bps)
                if q_out is not None:
                    parity_vectors.append({
                        "swapIndex": total_pool_swaps,
                        "preReserve0": str(pre_r0),
                        "preReserve1": str(pre_r1),
                        "preSqrtPriceX96": str(sp),
                        "preSigmaBps": pre_sig,
                        "preClock": pre_clk,
                        "preTick": pre_tk,
                        "postTick": post_tick,
                        "blockNumber": blk,
                        "zeroForOne": in0,
                        "amountIn": str(q_out["amountIn"]),
                        "amountOut": str(q_out["amountOut"]),
                        "effectiveSpreadBps": q_out["effectiveSpreadBps"],
                        "postSigmaBps": sb.sigma_bps,
                    })
                    next_parity_idx = total_pool_swaps + 8_000
            else:
                sb.step(sp, post_tick, blk, in_amt, in0, pool_liq, v3_cost_bps)

        sp, tick = post, post_tick

    while epoch < EPOCHS - 1:
        close_epoch(sp)
        epoch += 1
        epoch_open_sp = sp
    close_epoch(sp)

    os.makedirs(args.out, exist_ok=True)
    summary = {}
    for name in STRATEGY_ORDER:
        rows = epochs[name]
        last = rows[-1]
        nav = int(last["nav"])
        hodl = int(last["hodlValue"])
        init_val = capital * USDC
        pnl_vs_hodl_bps = (nav - hodl) * BPS // max(1, hodl)
        return_bps = (nav - init_val) * BPS // init_val
        summary[name] = {
            "label": LABELS[name],
            "finalNavUsdc": fmt_units(nav, 6),
            "finalHodlUsdc": fmt_units(hodl, 6),
            "vsHodlBps": pnl_vs_hodl_bps,
            "returnBps": return_bps,
            "totalFeesUsdc": fmt_units(sum(int(r["feesValue"]) for r in rows), 6),
            "totalRecentres": sum(r["recentres"] for r in rows),
            "totalSwaps": sum(r["inRangeSwaps"] for r in rows),
            "totalDiscountFills": sum(r["discountFills"] for r in rows),
        }

    payload = {
        "schemaVersion": 1,
        "dataset": {
            "poolId": meta["poolId"],
            "csv": meta["csv"],
            "csvSha256": meta["csvSha256"],
            "fromTimestamp": meta["fromTimestamp"],
            "toTimestamp": meta["toTimestamp"],
            "fromBlock": meta["fromBlock"],
            "toBlock": meta["toBlock"],
            "rows": total_pool_swaps,
            "capitalUsdc": capital,
        },
        "order": STRATEGY_ORDER,
        "labels": LABELS,
        "summary": summary,
        "strategies": epochs,
        "parityVectors": parity_vectors,
    }

    epochs_json = os.path.join(args.out, "epochs.json")
    with open(epochs_json, "w") as f:
        json.dump(payload, f, indent=2, sort_keys=True)
        f.write("\n")

    epochs_csv = os.path.join(args.out, "epochs.csv")
    with open(epochs_csv, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow([
            "strategy", "epoch", "openPrice", "closePrice", "navUsdc", "hodlUsdc",
            "vsHodlBps", "feesUsdc", "recentres", "swaps", "discountFills", "avgSigmaBps", "endSkewBps"
        ])
        for name in STRATEGY_ORDER:
            for r in epochs[name]:
                n_val, h_val = int(r["nav"]), int(r["hodlValue"])
                w.writerow([
                    name,
                    r["epoch"],
                    r["openPrice"],
                    r["closePrice"],
                    fmt_units(n_val, 6),
                    fmt_units(h_val, 6),
                    (n_val - h_val) * BPS // max(1, h_val),
                    fmt_units(int(r["feesValue"]), 6),
                    r["recentres"],
                    r["inRangeSwaps"],
                    r["discountFills"],
                    r["avgSigmaBps"],
                    r["endSkewBps"],
                ])

    print(f"Replayed {total_pool_swaps} swaps -> {args.out}")
    for name in STRATEGY_ORDER:
        s = summary[name]
        print(
            f"  {name:20s} | NAV=${s['finalNavUsdc']:>8s} | vsHODL={s['vsHodlBps']:>+5d} bps | "
            f"fees=${s['totalFeesUsdc']:>7s} | recentres={s['totalRecentres']:>3d} | fills={s['totalSwaps']}"
        )


if __name__ == "__main__":
    main()
