"""ASQ Learn v5 research: tune the trading rules of the v4 model (rung D) on past data, without touching
the model. Fixed before the first run:

- Predictions: the walk-forward predictions of rung D (gbm4_pred_D.npz, each 2-year block predicted by a
  model trained on labels that ended before it), calibrated with past-only slopes.
- Exit rule: "fixed" (exit after 12 bars, as v4) or "extend" (a new signal in the same direction pushes
  the exit 12 bars further, a signal in the other direction closes and reverses).
- Entry margin per market over the cost (spread + 7 points of commission, never below the floor of the
  market): 1.0, 1.25, 1.5, 2.0 or 3.0.
- Choice on 2009-2018 (validation): first the exit rule (best portfolio with one margin for all markets),
  then the margin of each market. Test: 2019-2026, never used for the choice.
- Costs: "real" = max(floor, spread paid + 7 points); "tester" = the spread only, as the MT5 Strategy
  Tester charges it on accounts without commission.
- Safety stop at 5 x ATR checked on the high and low of each bar, as in the EA.

Usage: python3 gbm5.py
"""

import json

import gbm
import gbm3
import numpy as np
import pandas as pd
import rlib
from numba import njit

H, SL_ATR, RISK = 12, 5.0, 0.005
MARGINS = (1.0, 1.25, 1.5, 2.0, 3.0)
VALID, TEST = (2009, 2018), (2019, 2026)
CONTRACT = {"XAUUSD": 100.0, "XAGUSD": 5000.0}


@njit(cache=True)
def sim(move, tradable, o, h, lw, sp, atr, thr, floor, comm, extend, s, e, out):
    """Trades of one market on bars s..e-1. move: calibrated expected move (ATR) known at the close of
    each bar; thr: entry threshold in price. out rows: entry bar, direction, entry, exit, ATR, cost."""
    n = 0
    pos = 0
    ent = 0.0
    slp = 0.0
    texit = 0
    j = 0
    for i in range(s, e):
        if pos != 0 and i > j:
            hit = (pos > 0 and lw[i] <= slp) or (pos < 0 and h[i] + sp[i] >= slp)
            if hit:
                c = max(floor, (sp[j + 1] if pos > 0 else sp[i]) + comm)
                out[n, 0] = j
                out[n, 1] = pos
                out[n, 2] = o[j + 1]
                out[n, 3] = slp - (sp[i] if pos < 0 else 0.0)  # bid price; a short stops on the ask
                out[n, 4] = atr[j]
                out[n, 5] = c
                n += 1
                pos = 0
        m = move[i - s]
        sig = 0
        if tradable[i] and atr[i] > 0.0 and m == m and abs(m) * atr[i] > thr[i]:
            sig = 1 if m > 0 else -1
        if pos != 0:
            close = False
            if extend and sig == pos:
                texit = i + 1 + H
            elif extend and sig == -pos:
                close = True
            elif i + 1 >= texit:
                close = True
            if close:
                c = max(floor, (sp[j + 1] if pos > 0 else sp[i + 1]) + comm)
                out[n, 0] = j
                out[n, 1] = pos
                out[n, 2] = o[j + 1]
                out[n, 3] = o[i + 1]
                out[n, 4] = atr[j]
                out[n, 5] = c
                n += 1
                pos = 0
        if pos == 0 and sig != 0 and i + 1 + H < len(o):
            pos = sig
            j = i
            ent = o[i + 1]
            slp = ent + (sp[i + 1] if sig > 0 else 0.0) - sig * SL_ATR * atr[i]
            texit = i + 1 + H
    return n


def load():
    data = [gbm3.build3(s, H) for s in gbm3.MARKETS]
    P = np.load("gbm4_pred_D.npz")
    for d in data:
        d["ok"] = d["tradable"]
    cal, slopes = gbm.calibrated(data, [P[f"wf_{d['sym']}"] for d in data], H)
    for d, p in zip(data, cal, strict=True):
        b = rlib.load_bin(f"{gbm.EXPORT}/{d['sym']}_M5.bin")
        keep = b["time"] >= d["t"][0]
        d["h"], d["lw"] = b["high"][keep], b["low"][keep]
        d["move"] = p.astype(np.float64)
        d.pop("X", None)
    return data, slopes


def run(d, margin, extend, y0, y1, real):
    sel = np.nonzero((d["years"] >= y0) & (d["years"] <= y1))[0]
    s, e = int(sel[0]), int(min(sel[-1] + 1, len(d["o"]) - H - 2))
    out = np.zeros((e - s, 6))
    floor = d["cost"] if real else 0.0
    comm = gbm3.COMMISSION_PTS * d["point"] if real else 0.0
    n = sim(
        d["move"][s:e],
        d["tradable"],
        d["o"],
        d["h"],
        d["lw"],
        d["spread"],
        d["atr"],
        d["cost_dec"] * margin,
        floor,
        comm,
        extend,
        s,
        e,
        out,
    )
    t = pd.DataFrame(out[:n], columns=["bar", "dir", "ent", "ex", "atr", "cost"])
    t["R"] = (t.dir * (t.ex - t.ent) - t.cost) / t.atr
    t["year"] = d["years"][t.bar.astype(int)]
    return t


def equity(d, t, start=10000.0):
    """Balance of a 10 000 USD account at 0.5 % risk at the 5-ATR stop (tester view)."""
    contract = CONTRACT.get(d["sym"], 100000.0)
    bal, eq = start, [start]
    for dr, ent, ex, a, c in t[["dir", "ent", "ex", "atr", "cost"]].itertuples(index=False):
        upu = contract / ex if d["sym"].startswith("USD") else contract
        lots = max(0.01, min(100.0, np.floor(bal * RISK / (SL_ATR * a * upu) / 0.01) * 0.01))
        bal += lots * upu * (dr * (ex - ent) - c)
        eq.append(bal)
    eq = np.array(eq)
    return eq[-1], float(np.max(1 - eq / np.maximum.accumulate(eq)) * 100)


def main():
    data, slopes = load()
    rows = []
    for ext in (False, True):
        for mg in MARGINS:
            v = sum(run(d, mg, ext, *VALID, True).R.sum() for d in data)
            rows.append(("extend" if ext else "fixed", mg, v))
    g = pd.DataFrame(rows, columns=["exit", "margin", "valid_real_R"])
    print(g.round(1).to_string(index=False))
    best = g.loc[g.valid_real_R.idxmax()]
    ext = best.exit == "extend"
    print(f"\nexit rule chosen on 2009-2018: {best.exit}\n")
    chosen, rep = {}, []
    for d in data:
        vals = {mg: run(d, mg, ext, *VALID, True).R.sum() for mg in MARGINS}
        mg = max(vals, key=vals.get)
        chosen[d["sym"]] = mg
        tr, tt = run(d, mg, ext, *TEST, True), run(d, mg, ext, *TEST, False)
        old = run(d, 1.25, False, *TEST, True)
        cur = run(d, mg, ext, 2015, 2026, False)
        fin, dd = equity(d, cur)
        rep.append(
            (
                d["sym"],
                mg,
                vals[mg],
                old.R.sum(),
                tr.R.sum(),
                tt.R.sum(),
                len(tt),
                (tt.R > 0).mean() * 100,
                (fin / 10000 - 1) * 100,
                dd,
            )
        )
    r = pd.DataFrame(
        rep,
        columns=[
            "market",
            "margin",
            "valid_real",
            "test_v4_real",
            "test_real",
            "test_tester",
            "test_trades",
            "test_win%",
            "tester_2015_26_net%",
            "tester_2015_26_maxDD%",
        ],
    )
    print(r.round(1).to_string(index=False))
    print(
        f"\nportfolio test 2019-2026: v4 {r.test_v4_real.sum():+.0f} R real | "
        f"v5 {r.test_real.sum():+.0f} R real, {r.test_tester.sum():+.0f} R tester"
    )
    r.to_csv("gbm5_report.csv", index=False)
    json.dump(
        dict(exit=best.exit, margins=chosen, slopes={str(k): v for k, v in slopes.items()}),
        open("gbm5_choice.json", "w"),
        indent=1,
    )


if __name__ == "__main__":
    main()
