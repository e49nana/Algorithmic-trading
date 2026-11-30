"""Where the trades of gbm.py make or lose money, by server hour, with the table and the bar cost."""

import gbm
import numpy as np
import pandas as pd
import rlib

H = 12
syms = ["XAUUSD", "XAGUSD", "EURUSD", "GBPUSD", "USDJPY", "USDCHF", "USDCAD", "NZDUSD"]
data = [gbm.build(s, H) for s in syms]
P = np.load("gbm_pred_H12_8m.npz")
cal, _ = gbm.calibrated(data, [P[s] for s in syms], H)
recs = []
for d, p in zip(data, cal, strict=False):
    b = rlib.load_bin(f"{gbm.EXPORT}/{d['sym']}_M5.bin")
    keep = b["time"] >= d["t"][0]
    sp = b["spread"][keep].astype(float) * d["point"]
    o, atr, ok, t = d["o"], d["atr"], d["ok"], d["t"]
    n = len(o)
    i = int(np.argmax(np.isfinite(p)))
    end = n - H - 2
    while i < end:
        if np.isfinite(p[i]) and ok[i] and atr[i] > 0 and abs(p[i]) * atr[i] > d["cost"]:
            dd = 1.0 if p[i] > 0 else -1.0
            mv = dd * (o[i + 1 + H] - o[i + 1])
            recs.append(
                (
                    d["sym"],
                    int(d["years"][i]),
                    int((t[i] % 86400) // 3600),
                    (mv - d["cost"]) / atr[i],
                    (mv - max(d["cost"], sp[i] + 7 * d["point"])) / atr[i],
                    sp[i] / d["point"],
                )
            )
            i += H
        else:
            i += 1
df = pd.DataFrame(recs, columns=["sym", "year", "srv_hour", "R_table", "R_bar", "spread"])
g = df.groupby("srv_hour").agg(
    trades=("R_table", "size"),
    R_table=("R_table", "sum"),
    R_bar=("R_bar", "sum"),
    med_spread=("spread", "median"),
)
print(g.round(0).to_string())
quiet = df.srv_hour.isin([23, 0, 1])
print(
    f"\nserver hours 23-01: {quiet.sum()} trades, R_table {df.R_table[quiet].sum():+.0f}, "
    f"R_bar {df.R_bar[quiet].sum():+.0f}"
)
print(
    f"other hours:        {(~quiet).sum()} trades, R_table {df.R_table[~quiet].sum():+.0f}, "
    f"R_bar {df.R_bar[~quiet].sum():+.0f}"
)
x = df[~quiet].groupby("year")[["R_table", "R_bar"]].sum()
print("other hours by year R_bar:", " ".join(f"{y}:{v:+.0f}" for y, v in x.R_bar.items()))
print(
    "other hours by market R_bar:",
    " ".join(f"{s}:{v:+.0f}" for s, v in df[~quiet].groupby("sym").R_bar.sum().items()),
)
