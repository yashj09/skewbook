#!/usr/bin/env python3
"""Render replay/out/fees.svg from replay/out/fees.json and epochs.json. Stdlib only, deterministic.

Usage: python3 -I replay/chart.py   (after backtest.py and the Foundry replay test)
"""
import argparse
import json
import math
import os
from datetime import datetime, timezone
from xml.sax.saxutils import escape

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "out")

W, H = 1600, 900
FONT = "Inter, -apple-system, 'Segoe UI', Helvetica, Arial, sans-serif"
SURFACE = "#fcfcfb"
INK = "#0b0b0b"
INK_2 = "#52514e"
INK_3 = "#8a8983"
GRID = "#e6e5e1"
AXIS = "#bdbcb6"

# Fee schemes take the first four categorical slots in order; the set passes the adjacent CVD and
# normal-vision gates on this surface. Slot 4 (yellow) is below 3:1 contrast, and Charter before clawback
# coincides with Charter net of clawback until the first clawback, so it is also dashed and every line
# carries a direct end label. LP minus HODL is the benchmark every fee is read against, so it is drawn in
# neutral ink, not a hue.
SERIES = [
    ("lp", "LP minus HODL", INK_2, None),
    ("gross5pct", "5% of gross fees", "#eb6834", None),
    ("shareHwm", "Share-price HWM fee", "#1baf7a", None),
    ("charter", "Charter, net of clawback", "#2a78d6", None),
    ("charterGross", "Charter before clawback", "#eda100", "7 5"),
]

PANEL_W, Y_AXIS_W, PLOT_W, LABEL_W, GAP = 490, 52, 300, 138, 25
LEFT = (W - 3 * PANEL_W - 2 * GAP) // 2
PLOT_TOP, PLOT_BOTTOM = 250, 760


def usdc(raw):
    return raw / 1e6


def fmt(v):
    s = f"{abs(v):,.2f}"
    return ("−" + s) if v < 0 and s != "0.00" else s


def nice_ticks(lo, hi, target=6):
    span = hi - lo
    raw = span / target
    mag = 10 ** math.floor(math.log10(raw))
    step = next(m * mag for m in (1, 2, 2.5, 5, 10) if m * mag >= raw)
    start = math.floor(lo / step) * step
    end = math.ceil(hi / step) * step
    n = int(round((end - start) / step))
    return [start + i * step for i in range(n + 1)], step


def dash_attr(dash):
    return f' stroke-dasharray="{dash}"' if dash else ""


def text(x, y, s, size=14, fill=INK, anchor="start", weight=400, extra=""):
    return (
        f'<text x="{x:.1f}" y="{y:.1f}" font-size="{size}" fill="{fill}" text-anchor="{anchor}" '
        f'font-weight="{weight}"{extra}>{escape(s)}</text>'
    )


def panel(x0, name, strategy):
    epochs = len(strategy["nav"])
    data = {
        "lp": [0.0] + [usdc(v) for v in strategy["lpMinusHodl"]],
        "gross5pct": [0.0] + [usdc(v) for v in strategy["gross5pct"]["cumulative"]],
        "shareHwm": [0.0] + [usdc(v) for v in strategy["shareHwm"]["cumulative"]],
        "charter": [0.0] + [usdc(v) for v in strategy["charter"]["cumulative"]],
        "charterGross": [0.0] + [usdc(v) for v in strategy["charterGross"]["cumulative"]],
    }
    values = [v for series in data.values() for v in series]
    ticks, _ = nice_ticks(min(values), max(values))
    lo, hi = ticks[0], ticks[-1]
    px0 = x0 + Y_AXIS_W
    px1 = px0 + PLOT_W

    def sx(i):
        return px0 + PLOT_W * i / epochs

    def sy(v):
        return PLOT_BOTTOM - (PLOT_BOTTOM - PLOT_TOP) * (v - lo) / (hi - lo)

    out = []
    label, _, rest = strategy["label"].partition(" (")
    out.append(text(x0, PLOT_TOP - 62, label, size=20, weight=600))
    out.append(text(x0, PLOT_TOP - 38, rest.rstrip(")"), size=14, fill=INK_2))

    for t in ticks:
        y = sy(t)
        colour = AXIS if t == 0 else GRID
        out.append(f'<line x1="{px0:.1f}" y1="{y:.1f}" x2="{px1:.1f}" y2="{y:.1f}" stroke="{colour}" stroke-width="1"/>')
        out.append(text(px0 - 8, y + 5, fmt(t).replace(".00", ""), size=13, fill=INK_2, anchor="end", extra=' style="font-variant-numeric: tabular-nums"'))
    for i in range(epochs + 1):
        out.append(text(sx(i), PLOT_BOTTOM + 22, str(i), size=13, fill=INK_2, anchor="middle"))
    out.append(text((px0 + px1) / 2, PLOT_BOTTOM + 46, "day (epoch close)", size=13, fill=INK_2, anchor="middle"))

    ends = []
    for key, title, colour, dash in SERIES:
        ys = data[key]
        pts = " ".join(f"{sx(i):.1f},{sy(v):.1f}" for i, v in enumerate(ys))
        out.append(f'<polyline points="{pts}" fill="none" stroke="{colour}" stroke-width="2.5" stroke-linejoin="round" stroke-linecap="round"{dash_attr(dash)}/>')
        for i, v in enumerate(ys):
            out.append(
                f'<circle cx="{sx(i):.1f}" cy="{sy(v):.1f}" r="4" fill="{colour}" stroke="{SURFACE}" stroke-width="2">'
                f"<title>{escape(title)}, day {i}: {fmt(v)} USDC</title></circle>"
            )
        ends.append([sy(ys[-1]), sy(ys[-1]), key, title, colour, ys[-1]])

    # End labels: keep them in value order and push them apart, with a leader line back to the point.
    ends.sort(key=lambda e: e[0])
    min_gap = 34
    for j in range(1, len(ends)):
        ends[j][1] = max(ends[j][1], ends[j - 1][1] + min_gap)
    overflow = ends[-1][1] - (PLOT_BOTTOM + 8)
    if overflow > 0:
        for e in ends:
            e[1] -= overflow
        for j in range(len(ends) - 2, -1, -1):
            ends[j][1] = min(ends[j][1], ends[j + 1][1] - min_gap)
    lx = px1 + 22
    for y_point, y_label, key, title, colour, value in ends:
        out.append(
            f'<polyline points="{px1 + 6:.1f},{y_point:.1f} {lx - 6:.1f},{y_label:.1f}" fill="none" stroke="{INK_3}" stroke-width="1"/>'
        )
        out.append(text(lx, y_label - 3, title, size=13, fill=INK_2))
        out.append(text(lx, y_label + 14, fmt(value), size=15, fill=INK, weight=600, extra=' style="font-variant-numeric: tabular-nums"'))
    return out


def date_span(t0, t1):
    d0 = datetime.fromtimestamp(t0, timezone.utc)
    d1 = datetime.fromtimestamp(t1, timezone.utc)
    if d0.month == d1.month:
        return f"{d0.strftime('%b')} {d0.day}–{d1.day} {d1.year}"
    return f"{d0.strftime('%b')} {d0.day}–{d1.strftime('%b')} {d1.day} {d1.year}"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=OUT, help="directory containing epochs.json and fees.json")
    ap.add_argument("--svg", default="fees.svg", help="output SVG filename inside --out")
    args = ap.parse_args()
    out_dir = args.out

    with open(os.path.join(out_dir, "fees.json")) as f:
        fees = json.load(f)
    with open(os.path.join(out_dir, "epochs.json")) as f:
        epochs = json.load(f)
    src = epochs["source"]
    capital = fees["capitalUsdc"]
    span = date_span(src["fromTimestamp"], src["toTimestamp"])

    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="{FONT}" role="img" aria-labelledby="t d">',
        '<title id="t">Curator pay under four fee schemes against LP minus HODL, real Unichain ETH/USDC week</title>',
        f'<desc id="d">Per strategy, cumulative USDC paid to the curator under 5% of gross fees, a share-price high-water-mark fee, and Charter\'s relative high-water mark with and without its escrow and clawback, beside the vault NAV minus holding the opening basket, per {capital:,} USDC deposited. Numbers in replay/out/fees.json.</desc>',
        f'<rect width="{W}" height="{H}" fill="{SURFACE}"/>',
        text(LEFT, 52, "What the curator is paid, and what the LPs made over simply holding", size=28, weight=650),
        text(
            LEFT,
            82,
            f"Real ETH/USDC 0.05% Uniswap v4 swaps on Unichain, {span}: ETH {float(src['openPrice']):,.2f} → {float(src['closePrice']):,.2f} USDC. "
            f"Cumulative USDC per {capital:,} USDC deposited, at each daily epoch close.",
            size=16,
            fill=INK_2,
        ),
    ]
    lx = LEFT
    for _, title, colour, dash in SERIES:
        parts.append(f'<line x1="{lx}" y1="122" x2="{lx + 26}" y2="122" stroke="{colour}" stroke-width="2.5" stroke-linecap="round"{dash_attr(dash)}/>')
        parts.append(f'<circle cx="{lx + 13}" cy="122" r="4" fill="{colour}" stroke="{SURFACE}" stroke-width="2"/>')
        parts.append(text(lx + 34, 127, title, size=15, fill=INK))
        lx += 34 + 9 * len(title) + 40

    for n, name in enumerate(fees["order"]):
        parts += panel(LEFT + n * (PANEL_W + GAP), name, fees[name])

    footer = [
        f"Model: a {capital:,} USDC vault added to the recorded pool, fees pro rata to its share of active liquidity; no price impact, gas or MEV. "
        f"Fees are paid as shares at each close.",
        f"Charter = ParLite.settle: a high-water mark on NAV over the week's opening basket, each fee escrowed {fees['vestEpochs']} epochs and burned as its gain is given back. "
        f"Before clawback: the same mark, paid at once. Fees at {fees['perfFeeBps'] // 100}%.",
        "LP minus HODL = vault NAV minus the opening 50/50 basket at the same price, before curator fees. Method, assumptions and biases: replay/BACKTEST.md.",
    ]
    for n, line in enumerate(footer):
        parts.append(text(LEFT, H - 66 + 20 * n, line, size=13, fill=INK_2))
    parts.append("</svg>")
    with open(os.path.join(out_dir, args.svg), "w") as f:
        f.write("\n".join(parts) + "\n")


if __name__ == "__main__":
    main()
