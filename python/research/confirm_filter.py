"""Honest version of the Overfit module: a confirmation filter learned on the past trades of the two
SafeScalperPro 4.2 engines on XAUUSD M5, as close to overfitting as possible without overfitting.
Fixed before the first run:

- Trades: US-Open Range (14:00 GMT range of 15 min, break within 4 h, EMA 50/200, SL 2 ATR, TP 3 ATR,
  96 bars, 25 points per trade) and Scalp Engine (rules of SSPScalp.mqh 4.2, spread of the entry bar
  + 7 points), 2004-2026.
- Features: the 15 market features of OfComputeFeatures (hour, weekday, minute, candle shapes, momentum,
  SMA 20/50 distances, RSI 14, ATR 14, seconds in bar = 0 at a bar open), plus direction and engine.
- Model: regression tree on the trade result in R; a trade is allowed when the tree predicts R > 0.
- Capacity ladder: depth 1, 2, 3, 4, 5, 6, 8, 10, 12, unlimited (at least 10 trades per leaf).
- Yearly walk-forward: each year is filtered by a tree trained on the trades that closed before it.
- Choice of the depth on 2009-2018 (validation); final test 2019-2026, never used for the choice.
- Overfitting gauge: the tree trained on everything before 2019, scored on 2009-2018 (in-sample).
"""

import datetime as dt

import meta
import numpy as np
import pandas as pd
import rlib
import scalp
from sklearn.tree import DecisionTreeRegressor

EXPORT = "/mnt/user-data/uploads/Common/Files/ASQ_Learn/export"
DEPTHS = [1, 2, 3, 4, 5, 6, 8, 10, 12, None]
MIN_LEAF = 10
VALID, TEST = (2009, 2018), (2019, 2026)
FEATURES = [
    "hour",
    "dow",
    "minute",
    "body1",
    "range1",
    "upper_wick1",
    "lower_wick1",
    "ret2",
    "ret3",
    "mom5",
    "dist_sma20",
    "dist_sma50",
    "rsi14",
    "atr14",
    "sec_in_bar",
    "dir",
    "eng",
]


def features(b, j):
    """OfComputeFeatures at the open of bar j (r[0] = bar j, r[1] = last closed bar)."""
    t, o, h, lw, c, pt = b["time"], b["open"], b["high"], b["low"], b["close"], b["point"]
    d = dt.datetime.fromtimestamp(int(t[j]), dt.timezone.utc)
    x = [
        d.hour,
        (d.weekday() + 1) % 7,
        d.minute,
        (c[j - 1] - o[j - 1]) / pt,
        (h[j - 1] - lw[j - 1]) / pt,
        (h[j - 1] - max(o[j - 1], c[j - 1])) / pt,
        (min(o[j - 1], c[j - 1]) - lw[j - 1]) / pt,
        (c[j - 2] - o[j - 2]) / pt,
        (c[j - 3] - o[j - 3]) / pt,
        (c[j - 1] - c[j - 6]) / pt,
        (c[j - 1] - c[j - 20 : j].mean()) / pt,
        (c[j - 1] - c[j - 50 : j].mean()) / pt,
    ]
    dd = c[j - 14 : j] - c[j - 15 : j - 1]
    g, lo = dd[dd > 0].sum(), -dd[dd < 0].sum()
    x.append(100.0 if lo <= 0 else 100.0 - 100.0 / (1.0 + g / lo))
    tr = np.maximum(
        h[j - 14 : j] - lw[j - 14 : j],
        np.maximum(np.abs(h[j - 14 : j] - c[j - 15 : j - 1]), np.abs(lw[j - 14 : j] - c[j - 15 : j - 1])),
    )
    x.append(tr.mean() / pt)
    x.append(0.0)
    return x


def trades(b):
    rows = []
    for _tm, j, d, R, k, _pts, _ in meta.events(b, 25.0, trend_filter=True, sl_atr=2.0, tp_atr=3.0):
        rows.append((int(j), int(j + k), d, 0, R))
    t, o, h, lw, c = b["time"], b["open"], b["high"], b["low"], b["close"]
    point = b["point"]
    _, _, atr14 = rlib.features(o, h, lw, c, t, False)
    mid, up, dn = scalp.bands(c, 20, 2.0)
    rsi = scalp.wilder_rsi(c, 2)
    ef, es = meta.ema(c, 50), meta.ema(c, 200)
    gmt = np.array([(int(x) - meta.server_offset_h(int(x) - 2 * 3600) * 3600) % 86400 // 60 for x in t])
    sp = b["spread"].astype(np.float64) * point
    tr = scalp.replay(
        o,
        h,
        lw,
        c,
        sp,
        gmt,
        atr14,
        mid,
        up,
        dn,
        rsi,
        ef,
        es,
        7 * point,
        5 * point,
        True,
        0.12,
        np.zeros(len(t), np.int64),
        False,
    )
    for j, d, _, R, k in tr:
        rows.append((int(j), int(k), int(d), 1, float(R)))
    df = (
        pd.DataFrame(rows, columns=["j", "j_exit", "dir", "eng", "R"]).sort_values("j").reset_index(drop=True)
    )
    X = np.array([features(b, j) + [d, e] for j, d, e in zip(df.j, df.dir, df.eng, strict=True)])
    df["year"] = [dt.datetime.fromtimestamp(int(t[j]), dt.timezone.utc).year for j in df.j]
    df["t_exit"] = t[np.minimum(df.j_exit.values, len(t) - 1)]
    return df, X


def walk_forward(df, X, depth):
    allow = np.ones(len(df), bool)
    for Y in sorted(df.year.unique()):
        ystart = int(dt.datetime(Y, 1, 1, tzinfo=dt.timezone.utc).timestamp())
        tr = (df.t_exit < ystart).values
        te = (df.year == Y).values
        if tr.sum() < 200:
            continue
        m = DecisionTreeRegressor(max_depth=depth, min_samples_leaf=MIN_LEAF, random_state=0).fit(
            X[tr], df.R[tr]
        )
        allow[te] = m.predict(X[te]) > 0
    return allow


def tot(df, mask, years):
    m = mask & df.year.between(*years).values
    by = df[m].groupby("year").R.sum().reindex(range(years[0], years[1] + 1), fill_value=0.0)
    return by.sum(), int((by > 0).sum()), int(m.sum())


if __name__ == "__main__":
    b = rlib.load_bin(f"{EXPORT}/XAUUSD_M5.bin")
    df, X = trades(b)
    print(f"{len(df)} trades: US-Open {int((df.eng == 0).sum())}, Scalp {int((df.eng == 1).sum())}")
    every = np.ones(len(df), bool)
    v, vp, vn = tot(df, every, VALID)
    t_, tp, tn = tot(df, every, TEST)
    print(
        f"{'no filter':>10s} | in-sample      - | valid {v:+7.1f} R ({vp}/10, {vn} trades) | "
        f"test {t_:+7.1f} R ({tp}/8, {tn} trades)"
    )
    rows = []
    cut = int(dt.datetime(TEST[0], 1, 1, tzinfo=dt.timezone.utc).timestamp())
    trn = (df.t_exit < cut).values
    for depth in DEPTHS:
        allow = walk_forward(df, X, depth)
        full = DecisionTreeRegressor(max_depth=depth, min_samples_leaf=MIN_LEAF, random_state=0).fit(
            X[trn], df.R[trn]
        )
        ins = full.predict(X) > 0
        i, _, _ = tot(df, ins, VALID)
        v, vp, vn = tot(df, allow, VALID)
        t_, tp, tn = tot(df, allow, TEST)
        rows.append((str(depth), i, v, vp, vn, t_, tp, tn))
        print(
            f"{str(depth):>10s} | in-sample {i:+7.1f} | valid {v:+7.1f} R ({vp}/10, {vn} trades) | "
            f"test {t_:+7.1f} R ({tp}/8, {tn} trades)",
            flush=True,
        )
    res = pd.DataFrame(
        rows, columns=["depth", "in_sample", "valid", "valid_pos", "valid_n", "test", "test_pos", "test_n"]
    )
    res.to_csv("confirm_filter_report.csv", index=False)
    best = res.loc[res.valid.idxmax()]
    print(
        f"\nCHOICE on 2009-2018: depth {best.depth} -> test 2019-2026 {best.test:+.1f} R "
        f"({int(best.test_pos)}/8 years, {int(best.test_n)} trades)"
    )
