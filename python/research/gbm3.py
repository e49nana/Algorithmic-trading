"""ASQ Learn v3 research: the v2 model, rebuilt around real costs. Fixed before the first run:

1. Cost of a trade = max(table cost of the market, recorded spread + 7 points of commission).
   The decision uses the spread of the last closed bar; the result uses the larger spread of the
   entry bar and of the exit bar.
2. No entry from 23:00 to 01:59 server time (rollover), and those bars are not used to learn.
3. Model, features, yearly walk-forward and past-only calibration as in gbm.py (v2).
4. Three horizons are learned: 12, 24 and 48 bars (1, 2 and 4 hours). Each year, the horizon is the
   one with the best portfolio result over the previous out-of-sample years only.
5. Each year, a market is traded only if its own out-of-sample result over the previous years, at the
   chosen horizon, is above zero (at least two past years; before that every market trades).
6. Main judgement on 2013-2026, the years where every market has its spread recorded; the full period
   is reported too.

Usage: python3 gbm3.py learn H [markets...]   then   python3 gbm3.py report [markets...]
"""

import datetime as dt
import sys
import time

import gbm
import lightgbm as lgb
import numpy as np
import pandas as pd
import rlib
from numba import njit

HORIZONS = (12, 24, 48)
COMMISSION_PTS = 7
BLOCK_HOURS = (23, 0, 1)
MAIN_FROM = 2013
MARKETS = ["XAUUSD", "XAGUSD", "EURUSD", "GBPUSD", "USDJPY", "USDCHF", "USDCAD", "NZDUSD"]


def build3(sym, H):
    d = gbm.build(sym, H)
    b = rlib.load_bin(f"{gbm.EXPORT}/{sym}_M5.bin")
    keep = b["time"] >= d["t"][0]
    d["spread"] = b["spread"][keep].astype(np.float64) * d["point"]
    hour = (d["t"] % 86400) // 3600
    d["tradable"] = d["ok"] & ~np.isin(hour, BLOCK_HOURS)
    d["cost_dec"] = np.maximum(d["cost"], d["spread"] + COMMISSION_PTS * d["point"])
    return d


def learn(H, syms):
    t0 = time.time()
    data = [build3(s, H) for s in syms]
    preds = [np.full(len(d["o"]), np.nan, np.float32) for d in data]
    last = max(int(d["years"].max()) for d in data)
    for Y in range(gbm.FIRST_TEST_YEAR, last + 1):
        ystart = int(dt.datetime(Y, 1, 1, tzinfo=dt.timezone.utc).timestamp())
        Xs, ys = [], []
        for d in data:
            m = d["tradable"] & np.isfinite(d["y"]) & (d["end_label"] < ystart)
            idx = np.nonzero(m)[0][:: gbm.STEP]
            Xs.append(d["X"][idx])
            ys.append(d["y"][idx])
        model = lgb.LGBMRegressor(**gbm.PARAMS).fit(np.concatenate(Xs), np.concatenate(ys))
        for d, p in zip(data, preds, strict=True):
            sel = np.nonzero(d["years"] == Y)[0]
            if len(sel):
                p[sel] = model.predict(d["X"][sel])
        print(f"  H={H} {Y} done, {time.time() - t0:.0f}s", flush=True)
    np.savez_compressed(f"gbm3_pred_H{H}.npz", **{d["sym"]: p for d, p in zip(data, preds, strict=True)})


@njit(cache=True)
def trade3(pred, tradable, o, atr, cost_dec, spread, floor, comm, H, s, e):
    """Enter at o[i+1] when |pred| x ATR > cost_dec[i], exit at o[i+1+H]; pay
    max(floor, max(spread at entry, spread at exit) + commission)."""
    R = 0.0
    n = 0
    w = 0
    i = s
    while i < e:
        p = pred[i - s]
        if tradable[i] and atr[i] > 0.0 and p == p and abs(p) * atr[i] > cost_dec[i]:
            d = 1.0 if p > 0 else -1.0
            c = max(floor, max(spread[i + 1], spread[i + 1 + H]) + comm)
            r = (d * (o[i + 1 + H] - o[i + 1]) - c) / atr[i]
            R += r
            n += 1
            if r > 0:
                w += 1
            i += H
        else:
            i += 1
    return R, n, w


def yearly(H, syms):
    """R per (market, year) for horizon H with the calibrated predictions."""
    data = [build3(s, H) for s in syms]
    P = np.load(f"gbm3_pred_H{H}.npz")
    preds = [P[s] for s in syms]
    # past-only calibration on tradable bars
    for d in data:
        d["ok_cal"] = d["ok"]
        d["ok"] = d["tradable"]
    cal, slopes = gbm.calibrated(data, preds, H)
    rows = []
    for d, p in zip(data, cal, strict=True):
        for Y in np.unique(d["years"]):
            sel = np.nonzero((d["years"] == Y) & np.isfinite(p))[0]
            if len(sel) == 0:
                continue
            s, e = int(sel[0]), int(min(sel[-1] + 1, len(d["o"]) - H - 2))
            R, n, w = trade3(
                p[s:e].astype(np.float64),
                d["tradable"],
                d["o"],
                d["atr"],
                d["cost_dec"],
                d["spread"],
                d["cost"],
                COMMISSION_PTS * d["point"],
                H,
                s,
                e,
            )
            rows.append((H, int(Y), d["sym"], R, n, w))
    return pd.DataFrame(rows, columns=["H", "year", "sym", "R", "trades", "wins"]), slopes


def tstat(v):
    v = np.asarray(v, dtype=float)
    return v.mean() / v.std(ddof=1) * np.sqrt(len(v)) if len(v) > 1 and v.std(ddof=1) > 0 else 0.0


def report(syms):
    df = pd.concat([yearly(H, syms)[0] for H in HORIZONS], ignore_index=True)
    df.to_csv("gbm3_yearly.csv", index=False)
    years = sorted(df.year.unique())
    for H in HORIZONS:
        py = df[df.H == H].groupby("year").R.sum()
        m = py[py.index >= MAIN_FROM]
        print(
            f"H={H:2d}, all markets: full {py.sum():+7.0f} R "
            f"({(py > 0).sum()}/{len(py)} yrs, t {tstat(py):+.2f}) | "
            f"{MAIN_FROM}-2026 {m.sum():+6.0f} R ({(m > 0).sum()}/{len(m)} yrs, t {tstat(m):+.2f})"
        )
    # walk-forward choice of horizon and markets, from past out-of-sample years only
    chosen = []
    for Y in years:
        past = df[df.year < Y]
        if past.year.nunique() >= 2:
            score = past.groupby("H").R.sum()
            H = int(score.idxmax())
            mk = past[past.H == H].groupby("sym").agg(R=("R", "sum"), n=("year", "nunique"))
            live = [s for s in syms if s not in mk.index or mk.loc[s, "n"] < 2 or mk.loc[s, "R"] > 0]
        else:
            H, live = HORIZONS[0], list(syms)
        cur = df[(df.year == Y) & (df.H == H) & df.sym.isin(live)]
        chosen.append(
            (Y, H, ",".join(s for s in syms if s in live), cur.R.sum(), cur.trades.sum(), cur.wins.sum())
        )
    ch = pd.DataFrame(chosen, columns=["year", "H", "markets", "R", "trades", "wins"]).set_index("year")
    ch.to_csv("gbm3_chosen.csv")
    m = ch[ch.index >= MAIN_FROM]
    print(
        f"\nWALK-FORWARD CHOICE: full {ch.R.sum():+.0f} R "
        f"({(ch.R > 0).sum()}/{len(ch)} yrs, t {tstat(ch.R):+.2f}) | "
        f"{MAIN_FROM}-2026 {m.R.sum():+.0f} R ({(m.R > 0).sum()}/{len(m)} yrs, t {tstat(m.R):+.2f}), "
        f"{m.trades.sum()} trades, win {100 * m.wins.sum() / max(m.trades.sum(), 1):.1f}%"
    )
    print(ch.to_string())
    print("CUM", [int(x) for x in np.cumsum(ch.R.values)])


if __name__ == "__main__":
    if sys.argv[1] == "learn":
        learn(int(sys.argv[2]), sys.argv[3:] or MARKETS)
    else:
        report(sys.argv[2:] or MARKETS)
