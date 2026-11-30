"""Check of gbm.py with a per-bar cost: max(table cost, recorded spread of the bar + 7 points)."""

import sys

import gbm
import numpy as np
import pandas as pd
import rlib
from numba import njit


@njit(cache=True)
def trade_bar(pred, ok, o, atr, costv, H, s, e):
    R = 0.0
    n = 0
    i = s
    while i < e:
        c = costv[i]
        if ok[i] and atr[i] > 0.0 and abs(pred[i - s]) * atr[i] > c:
            d = 1.0 if pred[i - s] > 0 else -1.0
            R += (d * (o[i + 1 + H] - o[i + 1]) - c) / atr[i]
            n += 1
            i += H
        else:
            i += 1
    return R, n


H = 12
syms = sys.argv[1:]
data = [gbm.build(s, H) for s in syms]
P = np.load(f"gbm_pred_H{H}_{len(syms)}m.npz")
cal, _ = gbm.calibrated(data, [P[s] for s in syms], H)
rows = []
for d, p in zip(data, cal, strict=True):
    b = rlib.load_bin(f"{gbm.EXPORT}/{d['sym']}_M5.bin")
    keep = b["time"] >= d["t"][0]
    sp = b["spread"][keep].astype(float) * d["point"]
    costv = np.maximum(d["cost"], sp + 7 * d["point"])
    if d["sym"] in ("NZDUSD", "USDCAD", "EURUSD"):
        med = pd.Series(sp / d["point"]).groupby(d["years"]).median()
        print(d["sym"], "median spread:", " ".join(f"{y}:{v:.0f}" for y, v in med.items() if y <= 2012))
    for Y in np.unique(d["years"]):
        sel = np.nonzero((d["years"] == Y) & np.isfinite(p))[0]
        if len(sel) == 0:
            continue
        s, e = int(sel[0]), int(min(sel[-1] + 1, len(d["o"]) - H - 2))
        R, n = trade_bar(np.nan_to_num(p[s:e]), d["ok"], d["o"], d["atr"], costv, H, s, e)
        rows.append((int(Y), d["sym"], R, n))
df = pd.DataFrame(rows, columns=["year", "sym", "R", "n"])
py = df.groupby("year").R.sum()
t = py.mean() / py.std(ddof=1) * np.sqrt(len(py))
print(
    f"COST = max(table, bar spread + 7): {py.sum():+.0f} R, {df.n.sum()} trades, "
    f"pos yrs {(py > 0).sum()}/{len(py)}, t {t:+.2f}"
)
print(" ".join(f"{s}:{g.R.sum():+.0f}" for s, g in df.groupby("sym", sort=False)))
print("CUM", [int(x) for x in np.cumsum(py.values)])
print(df.pivot_table(index="sym", columns="year", values="R", aggfunc="sum").round(0).to_string())
r = df[df.year >= 2013].groupby("year").R.sum()
print(f"2013-2026 (spreads recorded for every market): {r.sum():+.0f} R, pos yrs {(r > 0).sum()}/{len(r)}")
