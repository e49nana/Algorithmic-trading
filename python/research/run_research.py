"""Runs the three ASQ Learn research tracks of 30.11.2026 on bars exported by ASQ_ExportRates.mq5.

    python research/run_research.py <export folder>

1. engine v1 from 2001 (same results as ASQ_LearnLab in MetaTrader, checked year by year)
2. engine v2: each candidate also has a trading window (server hours), chosen by the walk-forward
3. meta-labeling: a learned filter on the US-Open range breakout of SafeScalperPro 4.2 (XAUUSD)
"""

import datetime as dt
import sys
import time
from pathlib import Path

import meta
import numpy as np
import rlib

COSTS = {"EURUSD": 10, "GBPUSD": 13, "USDJPY": 12, "USDCHF": 13, "AUDUSD": 11, "XAUUSD": 25}


def fmt(s):
    return (
        f"{s['years']:2d} years  {s['sumR']:+9.1f} R  {s['pos']:2d} positive  "
        f"t {s['t']:+5.2f}  {s['trades']:4.0f} trades/yr"
    )


def main(folder):
    folder = Path(folder)
    print("== engines v1 (all day) and v2 (trading windows), M5, nested walk-forward years")
    for sym, cost in COSTS.items():
        path = folder / f"{sym}_M5.bin"
        if not path.exists():
            continue
        t0 = time.time()
        bars = rlib.load_bin(str(path))
        v1 = rlib.summary(rlib.run(bars, cost, windows=[rlib.WINDOWS[0]]), 2004)
        v2 = rlib.summary(rlib.run(bars, cost, windows=rlib.WINDOWS), 2004)
        print(f"{sym}  v1 {fmt(v1)} | v2 {fmt(v2)}  ({time.time() - t0:.0f} s)")
    path = folder / "XAUUSD_M5.bin"
    if path.exists():
        bars = rlib.load_bin(str(path))
        print("== US-Open XAUUSD M5 (Pro 4.2 rules), take all vs learned filter, walk-forward years < 2026")
        for trend in (True, False):
            rows = [
                r
                for r in meta.walk_forward(meta.events(bars, COSTS["XAUUSD"], trend_filter=trend))
                if r["year"] < 2026
            ]
            a = [r["allR"] for r in rows]
            e = [r["R"] for r in rows]
            print(
                f"trend filter {'on ' if trend else 'off'}: "
                f"take all {sum(a):+7.1f} R t {rlib.tstat(a):+5.2f} | "
                f"filtered {sum(e):+7.1f} R t {rlib.tstat(e):+5.2f} ({len(rows)} years)"
            )
        for cost in (0, 14, 25):
            ev = meta.events(bars, cost, trend_filter=True)
            r = np.array([x[3] for x in ev])
            y = np.array([dt.datetime.fromtimestamp(int(x[0]), dt.timezone.utc).year for x in ev])
            print(
                f"US-Open take all, cost {cost:2d} pts: "
                f"2004-2021 {r[(y >= 2004) & (y <= 2021)].sum():+7.1f} R | "
                f"2022-2025 {r[(y >= 2022) & (y <= 2025)].sum():+6.1f} R"
            )


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else ".")
