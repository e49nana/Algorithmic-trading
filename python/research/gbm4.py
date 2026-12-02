"""ASQ Learn v4 research: tune the v3 system on past data, as close to overfitting as possible without
overfitting. Fixed before the first run:

- Capacity ladder of the model, from simple to complex (leaves, minimum samples per leaf, trees):
  A (7, 20000, 100), B (15, 10000, 200), C (31, 5000, 200, = v3), D (63, 2000, 400), E (127, 1000, 600).
- Entry margin over the cost: 1.0, 1.25, 1.5 or 2.0 times the cost.
- Everything else as v3 (gbm3.py): 8 markets, 43 features, horizon 1 hour, real costs with commission,
  no entry 23:00-01:59 server, past-only calibration.
- Walk-forward in 2-year blocks: each block is predicted by a model trained on labels that ended before it.
- Choice of the rung and of the margin: best portfolio result on 2009-2018 (validation). The rung where the
  validation result peaks is the most complex model that still generalises: past it, the model learns noise.
- Final test: 2019-2026, never used for the choice.
- Overfitting gauge: each rung is also trained on everything before 2019 and scored on 2009-2018, the
  years it learned (in-sample), next to its walk-forward score on the same years.

Usage: python3 gbm4.py learn RUNG | python3 gbm4.py report
"""

import datetime as dt
import sys
import time

import gbm
import gbm3
import lightgbm as lgb
import numpy as np
import pandas as pd

H = 12
STEP = 10
RUNGS = {
    "A": (7, 20000, 100),
    "B": (15, 10000, 200),
    "C": (31, 5000, 200),
    "D": (63, 2000, 400),
    "E": (127, 1000, 600),
}
MARGINS = (1.0, 1.25, 1.5, 2.0)
BLOCKS = [(y, y + 1) for y in range(2005, 2027, 2)]
VALID, TEST = (2009, 2018), (2019, 2026)


def params(rung):
    leaves, min_leaf, trees = RUNGS[rung]
    p = dict(gbm.PARAMS)
    p.update(num_leaves=leaves, min_child_samples=min_leaf, n_estimators=trees)
    return p


def train(data, before, rung):
    Xs, ys = [], []
    for d in data:
        m = d["tradable"] & np.isfinite(d["y"]) & (d["end_label"] < before)
        idx = np.nonzero(m)[0][::STEP]
        Xs.append(d["X"][idx])
        ys.append(d["y"][idx])
    return lgb.LGBMRegressor(**params(rung)).fit(np.concatenate(Xs), np.concatenate(ys))


def ts(y):
    return int(dt.datetime(y, 1, 1, tzinfo=dt.timezone.utc).timestamp())


def learn(rung):
    t0 = time.time()
    data = [gbm3.build3(s, H) for s in gbm3.MARKETS]
    wf = [np.full(len(d["o"]), np.nan, np.float32) for d in data]
    for y0, y1 in BLOCKS:
        model = train(data, ts(y0), rung)
        for d, p in zip(data, wf, strict=True):
            sel = np.nonzero((d["years"] >= y0) & (d["years"] <= y1))[0]
            if len(sel):
                p[sel] = model.predict(d["X"][sel])
        print(f"  {rung} block {y0}-{y1} done, {time.time() - t0:.0f}s", flush=True)
    # in-sample gauge: trained on everything before 2019, scored on 2009-2018
    model = train(data, ts(TEST[0]), rung)
    ins = [np.full(len(d["o"]), np.nan, np.float32) for d in data]
    for d, p in zip(data, ins, strict=True):
        sel = np.nonzero((d["years"] >= VALID[0]) & (d["years"] <= VALID[1]))[0]
        p[sel] = model.predict(d["X"][sel])
    np.savez_compressed(
        f"gbm4_pred_{rung}.npz",
        **{f"wf_{d['sym']}": p for d, p in zip(data, wf, strict=True)},
        **{f"in_{d['sym']}": p for d, p in zip(data, ins, strict=True)},
    )
    print(f"{rung} saved, {time.time() - t0:.0f}s", flush=True)


def score(data, preds, margin, years):
    """Portfolio R per year with real costs, for calibrated predictions and an entry margin."""
    out = {}
    for d, p in zip(data, preds, strict=True):
        for Y in range(years[0], years[1] + 1):
            sel = np.nonzero((d["years"] == Y) & np.isfinite(p))[0]
            if len(sel) == 0:
                continue
            s, e = int(sel[0]), int(min(sel[-1] + 1, len(d["o"]) - H - 2))
            R, n, w = gbm3.trade3(
                p[s:e].astype(np.float64),
                d["tradable"],
                d["o"],
                d["atr"],
                d["cost_dec"] * margin,
                d["spread"],
                d["cost"],
                gbm3.COMMISSION_PTS * d["point"],
                H,
                s,
                e,
            )
            out.setdefault(Y, [0.0, 0, 0])
            out[Y][0] += R
            out[Y][1] += n
            out[Y][2] += w
    return pd.DataFrame(out, index=["R", "trades", "wins"]).T


def report():
    data = [gbm3.build3(s, H) for s in gbm3.MARKETS]
    for d in data:
        d["ok"] = d["tradable"]
    rows, cache = [], {}
    for rung in RUNGS:
        try:
            P = np.load(f"gbm4_pred_{rung}.npz")
        except FileNotFoundError:
            continue
        wf, _ = gbm.calibrated(data, [P[f"wf_{d['sym']}"] for d in data], H)
        # in-sample predictions calibrated with the slope the walk-forward had at 2019 (same scale)
        num = den = 0.0
        for d in data:
            p = P[f"wf_{d['sym']}"].astype(np.float64)
            m = d["tradable"] & np.isfinite(p) & np.isfinite(d["y"]) & (d["years"] < TEST[0])
            num += float(np.sum(p[m] * d["y"][m]))
            den += float(np.sum(p[m] ** 2))
        ins = [P[f"in_{d['sym']}"] * (num / den) for d in data]
        cache[rung] = wf
        for mg in MARGINS:
            v, t, i = score(data, wf, mg, VALID), score(data, wf, mg, TEST), score(data, ins, mg, VALID)
            rows.append(
                (
                    rung,
                    mg,
                    i.R.sum(),
                    v.R.sum(),
                    (v.R > 0).sum(),
                    v.trades.sum(),
                    t.R.sum(),
                    (t.R > 0).sum(),
                    t.trades.sum(),
                )
            )
    df = pd.DataFrame(
        rows,
        columns=[
            "rung",
            "margin",
            "in_sample_09_18",
            "valid_09_18",
            "valid_pos_yrs",
            "valid_trades",
            "test_19_26",
            "test_pos_yrs",
            "test_trades",
        ],
    )
    df.to_csv("gbm4_report.csv", index=False)
    print(df.round(1).to_string(index=False))
    best = df.loc[df.valid_09_18.idxmax()]
    print(
        f"\nCHOICE on 2009-2018: rung {best.rung}, margin {best.margin} -> "
        f"validation {best.valid_09_18:+.0f} R | "
        f"TEST 2019-2026 (never used): {best.test_19_26:+.0f} R, {int(best.test_pos_yrs)}/8 positive years, "
        f"{int(best.test_trades)} trades"
    )


if __name__ == "__main__":
    if sys.argv[1] == "learn":
        learn(sys.argv[2])
    else:
        report()
