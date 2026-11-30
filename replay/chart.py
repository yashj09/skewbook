#!/usr/bin/env python3
"""Render clean SVG NAV vs HODL comparison charts from replay/out/epochs.json (stdlib only)."""
import argparse
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_OUT = os.path.join(HERE, "out")

COLORS = {
    "skewbook_balanced": "#22c55e",
    "skewbook_safe": "#38bdf8",
    "skewbook_aggressive": "#f59e0b",
    "passive_wide": "#94a3b8",
    "passive_moderate": "#a855f7",
    "passive_narrow": "#ef4444",
}

SHORT_LABELS = {
    "skewbook_balanced": "SkewBook Balanced",
    "skewbook_safe": "SkewBook Safe",
    "skewbook_aggressive": "SkewBook Aggressive",
    "passive_wide": "Passive v3 Wide",
    "passive_moderate": "Passive v3 Moderate",
    "passive_narrow": "Passive v3 Narrow",
}


def render_svg(data, out_path):
    width, height = 860, 440
    pad_l, pad_r, pad_t, pad_b = 72, 210, 56, 52
    pw, ph = width - pad_l - pad_r, height - pad_t - pad_b

    order = data["order"]
    strategies = data["strategies"]

    series = {}
    all_bps = [0.0]
    for name in order:
        pts = [0.0]
        for row in strategies[name]:
            nav = int(row["nav"])
            hodl = max(1, int(row["hodlValue"]))
            pts.append((nav - hodl) * 10_000.0 / hodl)
        series[name] = pts
        all_bps.extend(pts)

    y_min = min(all_bps)
    y_max = max(all_bps)
    margin = max(25.0, (y_max - y_min) * 0.12)
    lo, hi = y_min - margin, y_max + margin

    def x_pos(idx):
        return pad_l + (pw * idx / 7.0)

    def y_pos(val):
        return pad_t + ph - ((val - lo) / (hi - lo)) * ph

    rows_n = data["dataset"]["rows"]
    csv_name = data["dataset"]["csv"]

    lines = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">',
        '<rect width="100%" height="100%" fill="#0b0f17" rx="10"/>',
        f'<text x="{pad_l}" y="28" fill="#f8fafc" font-family="ui-monospace,SFMono-Regular,Menlo,monospace" font-size="15" font-weight="700">SkewBook vs Passive v3 — Relative NAV vs HODL (bps)</text>',
        f'<text x="{pad_l}" y="46" fill="#94a3b8" font-family="ui-monospace,SFMono-Regular,Menlo,monospace" font-size="11">Dataset: {csv_name} ({rows_n:,} real Unichain v4 swaps)</text>',
    ]

    # Grid and 0-line (HODL parity)
    for step in range(5):
        val = lo + (hi - lo) * step / 4.0
        y = y_pos(val)
        lines.append(f'<line x1="{pad_l}" y1="{y:.1f}" x2="{width - pad_r}" y2="{y:.1f}" stroke="#1e293b" stroke-width="1"/>')
        lines.append(f'<text x="{pad_l - 8}" y="{y + 4:.1f}" fill="#64748b" text-anchor="end" font-family="ui-monospace,monospace" font-size="10">{val:+.0f}</text>')

    zero_y = y_pos(0.0)
    lines.append(f'<line x1="{pad_l}" y1="{zero_y:.1f}" x2="{width - pad_r}" y2="{zero_y:.1f}" stroke="#475569" stroke-dasharray="4 4" stroke-width="1.2"/>')
    lines.append(f'<text x="{width - pad_r + 6}" y="{zero_y + 4:.1f}" fill="#94a3b8" font-family="ui-monospace,monospace" font-size="10">HODL (0)</text>')

    for d in range(8):
        x = x_pos(d)
        lines.append(f'<text x="{x:.1f}" y="{height - 24}" fill="#64748b" text-anchor="middle" font-family="ui-monospace,monospace" font-size="10">Day {d}</text>')

    # Plot lines + legend
    for idx, name in enumerate(order):
        pts = series[name]
        color = COLORS[name]
        sw = "2.6" if name.startswith("skewbook_") else "1.8"
        dash = "" if name.startswith("skewbook_") else ' stroke-dasharray="5 3"'
        poly = " ".join(f"{x_pos(i):.1f},{y_pos(v):.1f}" for i, v in enumerate(pts))
        lines.append(f'<polyline fill="none" stroke="{color}" stroke-width="{sw}"{dash} points="{poly}"/>')

        ly = pad_t + 16 + idx * 24
        lx = width - pad_r + 16
        final_bps = data["summary"][name]["vsHodlBps"]
        lines.append(f'<line x1="{lx}" y1="{ly - 4}" x2="{lx + 18}" y2="{ly - 4}" stroke="{color}" stroke-width="{sw}"{dash}/>')
        lines.append(
            f'<text x="{lx + 24}" y="{ly}" fill="#e2e8f0" font-family="ui-monospace,monospace" font-size="11">'
            f'{SHORT_LABELS[name]} ({final_bps:+d})</text>'
        )

    lines.append("</svg>")
    with open(out_path, "w") as f:
        f.write("\n".join(lines) + "\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=DEFAULT_OUT)
    args = ap.parse_args()
    with open(os.path.join(args.out, "epochs.json")) as f:
        data = json.load(f)
    svg_path = os.path.join(args.out, "comparison.svg")
    render_svg(data, svg_path)
    print(f"Wrote {svg_path}")


if __name__ == "__main__":
    main()
