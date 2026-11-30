"""Checks on the saved out-of-sample predictions of gbm.py: costs, one-bar latency, shuffled predictions."""

import sys

import gbm
import numpy as np
import pandas as pd
from numba import njit


@njit(cache=True)
def trade2(pred, ok, o, atr, cost_rule, cost_pay, H, s, e, delay):
    R = 0.0
    n = 0
    i = s
    while i < e - delay:
        if ok[i] and atr[i] > 0.0 and abs(pred[i - s]) * atr[i] > cost_rule:
            d = 1.0 if pred[i - s] > 0 else -1.0
            mv = d * (o[i + delay + H] - o[i + delay])
            R += (mv - cost_pay) / atr[i]
            n += 1
            i += H + delay - 1
        else:
            i += 1
    return R, n


H = 12
syms = sys.argv[1:] or ["XAUUSD", "EURUSD", "GBPUSD", "USDJPY", "USDCHF"]
data = [gbm.build(s, H) for s in syms]
P = np.load(f"gbm_pred_H{H}_{len(syms)}m.npz")
preds = [P[s] for s in syms]
cal, _ = gbm.calibrated(data, preds, H)


def run(mult, delay=1, pay_mult=None):
    pay_mult = mult if pay_mult is None else pay_mult
    rows = []
    for d, p in zip(data, cal, strict=True):
        for Y in np.unique(d["years"]):
            sel = np.nonzero((d["years"] == Y) & np.isfinite(p))[0]
            if len(sel) == 0:
                continue
            s, e = int(sel[0]), int(min(sel[-1] + 1, len(d["o"]) - H - 4))
            R, n = trade2(
                np.nan_to_num(p[s:e]),
                d["ok"],
                d["o"],
                d["atr"],
                d["cost"] * mult,
                d["cost"] * pay_mult,
                H,
                s,
                e,
                delay,
            )
            rows.append((int(Y), d["sym"], R, n))
    df = pd.DataFrame(rows, columns=["year", "sym", "R", "n"])
    py = df.groupby("year").R.sum()
    t = py.mean() / py.std(ddof=1) * np.sqrt(len(py))
    return df, py, t


for label, kw in [
    ("base (cost x1, entry next open)", dict(mult=1)),
    ("rule at x1, pay cost x1.5", dict(mult=1, pay_mult=1.5)),
    ("cost x1.5 (rule and paid)", dict(mult=1.5)),
    ("cost x2 (rule and paid)", dict(mult=2)),
    ("entry one bar late (latency)", dict(mult=1, delay=2)),
]:
    df, py, t = run(**kw)
    per = " ".join(f"{s}:{g.R.sum():+.0f}" for s, g in df.groupby("sym", sort=False))
    print(
        f"{label:34s} portfolio {py.sum():+6.0f} R, {df.n.sum():6d} trades, "
        f"pos yrs {(py > 0).sum()}/{len(py)}, t {t:+.2f} | 2006-15 {py[py.index <= 2015].sum():+.0f} | "
        f"2016-26 {py[py.index >= 2016].sum():+.0f} | {per}"
    )
df, py, t = run(1)
print("\nyearly portfolio R (base):", " ".join(f"{y}:{v:+.0f}" for y, v in py.items()))

# sanity: shuffled predictions inside each market-year must lose roughly the costs
rng = np.random.default_rng(1)
sh = []
for p in cal:
    q = p.copy()
    f = np.isfinite(q)
    idx = np.nonzero(f)[0]
    q[idx] = q[rng.permutation(idx)]
    sh.append(q)
rows = []
for d, p in zip(data, sh, strict=True):
    for Y in np.unique(d["years"]):
        sel = np.nonzero((d["years"] == Y) & np.isfinite(p))[0]
        if len(sel) == 0:
            continue
        s, e = int(sel[0]), int(min(sel[-1] + 1, len(d["o"]) - H - 4))
        R, n = trade2(np.nan_to_num(p[s:e]), d["ok"], d["o"], d["atr"], d["cost"], d["cost"], H, s, e, 1)
        rows.append((R, n))
a = np.array(rows)
print(
    f"SHUFFLED predictions: {a[:, 0].sum():+.0f} R over {int(a[:, 1].sum())} trades "
    f"({a[:, 0].sum() / a[:, 1].sum():+.3f} R/trade)"
)
c1 = np.cumsum(run(1)[1].values)
c15 = np.cumsum(run(1.5)[1].values)
cl = np.cumsum(run(1, delay=2)[1].values)
print("CUM base", [int(x) for x in c1])
print("CUM x1.5", [int(x) for x in c15])
print("CUM late", [int(x) for x in cl])

dfb, pyb, _ = run(1)
print("BY MARKET-YEAR (base):")
print(dfb.pivot_table(index="sym", columns="year", values="R", aggfunc="sum").round(0).to_string())
