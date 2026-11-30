"""ASQ Learn v2 research: one gradient-boosting model pooled over several markets, M5 decisions,
anchored yearly walk-forward. Everything below is fixed before the first run (no tuning on test years):

- features: the 25 ASQ Learn features plus multi-timeframe returns, volatility ratios, position in the
  daily and weekly range, GMT hour and weekday, spread / ATR, candle shape (all scale-free, causal);
- target: move from the next open over H bars, in ATR(100) units;
- model: LightGBM regression, fixed and strongly regularised settings, pooled over all markets;
- trade rule: enter at the next open when |prediction| > all-in cost / ATR(100), hold H bars, one
  position at a time per market, skip windows that cross a market close;
- every test year is predicted by a model trained only on bars whose label ended before that year.

Usage: python3 gbm.py H [markets...]   (export folder in ASQ_EXPORT, default the staged folder)
"""

import datetime as dt
import os
import sys
import time

import lightgbm as lgb
import meta
import numpy as np
import pandas as pd
import rlib
from numba import njit

EXPORT = os.environ.get("ASQ_EXPORT", "/mnt/user-data/uploads/Common/Files/ASQ_Learn/export")
COST_PTS = {
    "XAUUSD": 25,
    "XAGUSD": 30,
    "EURUSD": 10,
    "GBPUSD": 13,
    "USDJPY": 12,
    "USDCHF": 13,
    "USDCAD": 15,
    "NZDUSD": 15,
    "AUDUSD": 11,
}
FIRST_TEST_YEAR = 2005
STEP = 5  # training subsample: every 5th bar
WARM = 1500
PARAMS = dict(
    objective="regression",
    learning_rate=0.05,
    n_estimators=200,
    num_leaves=31,
    min_child_samples=5000,
    subsample=0.7,
    subsample_freq=1,
    colsample_bytree=0.8,
    reg_lambda=10.0,
    max_bin=63,
    n_jobs=2,
    verbose=-1,
)


def roll_mean(x, p):
    cs = np.cumsum(np.r_[0.0, x])
    out = np.full(len(x), np.nan)
    out[p - 1 :] = (cs[p:] - cs[:-p]) / p
    return out


def build(sym, H):
    with np.errstate(divide="ignore", invalid="ignore"):
        return _build(sym, H)


def _build(sym, H):
    b = rlib.load_bin(f"{EXPORT}/{sym}_M5.bin")
    t, o, h, lw, c = b["time"], b["open"], b["high"], b["low"], b["close"]
    point = b["point"]
    keep = t >= int(dt.datetime(2001, 1, 1, tzinfo=dt.timezone.utc).timestamp())
    t, o, h, lw, c = t[keep], o[keep], h[keep], lw[keep], c[keep]
    spread = b["spread"][keep].astype(np.float64) * point
    n = len(c)
    X25, atr, atr14 = rlib.features(o, h, lw, c, t, False)
    c1 = np.r_[c[0], c[:-1]]
    tr = np.maximum(h - lw, np.maximum(np.abs(h - c1), np.abs(lw - c1)))
    a12, a288 = roll_mean(tr, 12), roll_mean(tr, 288)
    ex = []
    for k in (1, 3, 12, 48, 288, 1440):
        ck = np.r_[np.full(k, np.nan), c[:-k]]
        ex.append(np.clip((c - ck) / atr, -30, 30))
    ex.append(np.clip(a12 / atr - 1.0, -1, 4))
    ex.append(np.clip(atr / a288 - 1.0, -1, 4))
    for p in (288, 1440):
        hh = pd.Series(h).rolling(p).max().to_numpy()
        ll = pd.Series(lw).rolling(p).min().to_numpy()
        rng = hh - ll
        ex.append(np.where(rng > 0, 2 * (c - ll) / np.where(rng > 0, rng, 1) - 1, 0))
        ex.append(np.clip((hh - c) / atr, 0, 60))
        ex.append(np.clip((c - ll) / atr, 0, 60))
    off = np.array([meta.server_offset_h(int(x) - 2 * 3600) for x in t[::288]])
    off = np.repeat(off, 288)[:n]
    g = t - off * 3600
    hr = (g % 86400) / 3600.0
    ex.append(np.sin(2 * np.pi * hr / 24))
    ex.append(np.cos(2 * np.pi * hr / 24))
    ex.append(((g // 86400 + 4) % 7).astype(np.float64))  # 0 = Sunday
    ex.append(np.clip(spread / atr, 0, 3))
    rngb = np.where(h - lw > 0, h - lw, np.nan)
    ex.append(np.nan_to_num((h - np.maximum(o, c)) / rngb))
    ex.append(np.nan_to_num((np.minimum(o, c) - lw) / rngb))
    X = np.column_stack([X25[:, :23]] + ex).astype(np.float32)
    # label: move from the next open over H bars, in ATR units
    y = np.full(n, np.nan)
    y[: n - H - 1] = (o[1 + H :] - o[1 : n - H]) / atr[: n - H - 1]
    y = np.clip(y, -30, 30)
    # a window that crosses a market close (gap > 2x its normal length) is not traded or learned
    span = np.full(n, np.inf)
    span[: n - H - 1] = t[1 + H :] - t[1 : n - H]
    ok = (np.arange(n) >= WARM) & (atr > 0) & np.isfinite(X).all(1) & (span <= 2 * H * 300)
    years = pd.to_datetime(t, unit="s").year.to_numpy()
    end_label = np.r_[t[1 + H :], np.full(H + 1, t[-1])]  # time the label is known
    return dict(
        sym=sym,
        t=t,
        o=o,
        atr=atr,
        X=X,
        y=y,
        ok=ok,
        years=years,
        end_label=end_label,
        cost=COST_PTS[sym] * point,
        point=point,
    )


@njit(cache=True)
def trade(pred, ok, o, atr, cost, H, s, e):
    """Non-overlapping trades: enter at o[i+1] when |pred| > cost/atr, exit at o[i+1+H]."""
    R = 0.0
    G = 0.0
    n_tr = 0
    wins = 0
    i = s
    while i < e:
        if ok[i] and atr[i] > 0.0 and abs(pred[i - s]) * atr[i] > cost:
            d = 1.0 if pred[i - s] > 0 else -1.0
            mv = d * (o[i + 1 + H] - o[i + 1])
            G += mv / atr[i]
            r = (mv - cost) / atr[i]
            R += r
            n_tr += 1
            if r > 0:
                wins += 1
            i += H
        else:
            i += 1
    return R, G, n_tr, wins


def walk_forward(H, syms):
    """Return the data and, per market, the out-of-sample prediction of every bar (NaN before the
    first test year). Each year is predicted by a model trained on labels that ended before it."""
    t0 = time.time()
    data = [build(s, H) for s in syms]
    print(
        f"H={H} bars, markets {syms}, features {data[0]['X'].shape[1]}, built in {time.time() - t0:.0f}s",
        flush=True,
    )
    preds = [np.full(len(d["o"]), np.nan, np.float32) for d in data]
    last = max(int(d["years"].max()) for d in data)
    for Y in range(FIRST_TEST_YEAR, last + 1):
        ystart = int(dt.datetime(Y, 1, 1, tzinfo=dt.timezone.utc).timestamp())
        Xs, ys = [], []
        for d in data:
            m = d["ok"] & np.isfinite(d["y"]) & (d["end_label"] < ystart)
            idx = np.nonzero(m)[0][::STEP]
            Xs.append(d["X"][idx])
            ys.append(d["y"][idx])
        model = lgb.LGBMRegressor(**PARAMS).fit(np.concatenate(Xs), np.concatenate(ys))
        for d, p in zip(data, preds, strict=True):
            sel = np.nonzero(d["years"] == Y)[0]
            if len(sel):
                p[sel] = model.predict(d["X"][sel])
        print(f"  {Y} done, {time.time() - t0:.0f}s", flush=True)
    return data, preds


def calibrated(data, preds, H):
    """Shrink factor per year from the OUT-OF-SAMPLE predictions of the previous years only
    (pooled over markets): slope of realised move on prediction, through the origin."""
    years = sorted(set(int(y) for d in data for y in np.unique(d["years"])))
    out = [np.full_like(p, np.nan) for p in preds]
    num = den = 0.0
    slopes = {}
    for Y in years:
        b = num / den if den > 0 else np.nan
        slopes[Y] = b
        for d, p, q in zip(data, preds, out, strict=True):
            sel = (d["years"] == Y) & np.isfinite(p)
            if np.isfinite(b):
                q[sel] = b * p[sel]
            m = sel & d["ok"] & np.isfinite(d["y"])
            num += float(np.sum(p[m].astype(np.float64) * d["y"][m]))
            den += float(np.sum(p[m].astype(np.float64) ** 2))
    return out, slopes


def evaluate(data, preds, H, label):
    rows = []
    for d, p in zip(data, preds, strict=True):
        for Y in np.unique(d["years"]):
            sel = np.nonzero((d["years"] == Y) & np.isfinite(p))[0]
            if len(sel) == 0:
                continue
            s, e = int(sel[0]), int(min(sel[-1] + 1, len(d["o"]) - H - 2))
            R, G, n_tr, w = trade(np.nan_to_num(p[s:e]), d["ok"], d["o"], d["atr"], d["cost"], H, s, e)
            rows.append((int(Y), d["sym"], R, G, n_tr, w))
    df = pd.DataFrame(rows, columns=["year", "sym", "R", "gross_R", "trades", "wins"])
    py = df.groupby("year").R.sum()
    tt = py.mean() / py.std(ddof=1) * np.sqrt(len(py)) if len(py) > 1 else 0.0
    print(
        f"[{label}] portfolio {py.sum():+.0f} R, gross {df.gross_R.sum():+.0f} R, "
        f"trades {df.trades.sum():,}, "
        f"positive years {(py > 0).sum()}/{len(py)}, t {tt:+.2f}"
    )
    for sym, g in df.groupby("sym", sort=False):
        print(
            f"    {sym}: {g.R.sum():+7.0f} R, {g.trades.sum():6d} trades, "
            f"positive years {(g.R > 0).sum()}/{len(g)}"
        )
    return df


def main():
    H = int(sys.argv[1]) if len(sys.argv) > 1 else 12
    syms = sys.argv[2:] or ["XAUUSD", "EURUSD", "GBPUSD", "USDJPY", "USDCHF"]
    data, preds = walk_forward(H, syms)
    tag = f"H{H}_{len(syms)}m"
    np.savez_compressed(f"gbm_pred_{tag}.npz", **{d["sym"]: p for d, p in zip(data, preds, strict=True)})
    raw = evaluate(data, preds, H, f"{tag} raw, break-even rule")
    cal, slopes = calibrated(data, preds, H)
    print("    calibration slopes:", {k: round(v, 3) for k, v in slopes.items() if np.isfinite(v)})
    calr = evaluate(data, cal, H, f"{tag} calibrated, break-even rule")
    raw.to_csv(f"gbm_{tag}_raw.csv", index=False)
    calr.to_csv(f"gbm_{tag}_cal.csv", index=False)


if __name__ == "__main__":
    main()
