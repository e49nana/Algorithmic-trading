"""ASQ AI v7 research: can the AI engine of the EAs (v5: LightGBM rung D, 43 features, 1-hour horizon)
earn more after real costs? Everything below is fixed before the first run and is not changed after
seeing a test year.

Ladder of models. The 43 features stay exactly as they are, so the EAs keep computing the same inputs:
- H12: the v5 model (gbm4_pred_D.npz), the baseline.
- H24, H48: the same model learned on a 2-hour and a 4-hour horizon. A longer hold pays the same cost
  for a bigger move, so the cost weighs less, if the edge holds.
- DZ: the best horizon of the three on 2009-2018, learned on a net target: the move beyond the cost of a
  trade, in ATR units (a move smaller than the cost counts as 0). The model learns where moves big
  enough to pay the cost happen, instead of spending its capacity on small moves that cannot be traded.

Same for every model:
- walk-forward in 2-year blocks from 2005, each block predicted by a model trained only on labels that
  ended before it (as gbm4.py);
- past-only calibration of the predictions on the raw move (as gbm.py), so the entry rule reads the
  same for every model: enter when the expected move is above the cost times the margin;
- exit rule "extend" with the model's horizon (as v5), safety stop at 5 x sqrt(H / 12) ATR: 5 ATR at
  one hour as in v5, wider for longer holds in line with the typical move over the hold;
- entry margin of each market chosen on 2009-2018 among 1.0, 1.25, 1.5, 2.0 and 3.0 (as v5);
- results in risk units (R divided by the stop in ATR): one unit is the money at risk on one trade, so
  horizons with different stops compare fairly. Account figures: 10 000 USD, 0.5 % risk per trade,
  compounding, all 8 markets in one account.

Choice: the model with the best portfolio result with real costs (spread + 7 points of commission) on
2009-2018. Test: 2019-2026, real and tester costs, never used for a choice. A model replaces v5 only if
it wins on 2009-2018, and its test result is reported whatever it is.

Usage: python3 ai7.py learn H24|H48|DZ   then   python3 ai7.py report
"""

import json
import sys
import time

import gbm
import gbm3
import gbm4
import lightgbm as lgb
import numpy as np
import pandas as pd
import rlib
from numba import njit

HORIZON = {"H12": 12, "H24": 24, "H48": 48}
MARGINS = (1.0, 1.25, 1.5, 2.0, 3.0)
VALID, TEST, CUSTOMER = (2009, 2018), (2019, 2026), (2015, 2026)
RISK, START = 0.005, 10000.0


def pred_file(name):
    return "gbm4_pred_D.npz" if name == "H12" else f"ai7_pred_{name}.npz"


def stop_atr(H):
    return 5.0 * np.sqrt(H / 12.0)


def dz_horizon():
    return json.load(open("ai7_choice.json"))["dz_horizon"]


def learn(name):
    t0 = time.time()
    H = HORIZON[name] if name != "DZ" else dz_horizon()
    data = [gbm3.build3(s, H) for s in gbm3.MARKETS]
    if name == "DZ":
        for d in data:
            c = np.where(d["atr"] > 0, d["cost_dec"] / np.where(d["atr"] > 0, d["atr"], 1.0), 0.0)
            d["y"] = np.sign(d["y"]) * np.maximum(np.abs(d["y"]) - c, 0.0)
    wf = [np.full(len(d["o"]), np.nan, np.float32) for d in data]
    for y0, y1 in gbm4.BLOCKS:
        model = gbm4.train(data, gbm4.ts(y0), "D")
        for d, p in zip(data, wf, strict=True):
            sel = np.nonzero((d["years"] >= y0) & (d["years"] <= y1))[0]
            if len(sel):
                p[sel] = model.predict(d["X"][sel])
        print(f"  {name} (H={H}) block {y0}-{y1} done, {time.time() - t0:.0f}s", flush=True)
    np.savez_compressed(pred_file(name), **{f"wf_{d['sym']}": p for d, p in zip(data, wf, strict=True)})
    print(f"{name} saved, {time.time() - t0:.0f}s", flush=True)


assert lgb  # the model itself is built in gbm4.train


@njit(cache=True)
def sim(move, tradable, o, h, lw, sp, atr, thr, floor, comm, H, sl_atr, s, e, out):
    """gbm5.sim with the horizon and the stop as arguments. Exit "extend": a new signal in the same
    direction pushes the exit H bars further, a signal in the other direction closes the trade.
    out rows: entry bar, direction, entry, exit, ATR, cost."""
    n = 0
    pos = 0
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
                out[n, 3] = slp - (sp[i] if pos < 0 else 0.0)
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
            if sig == pos:
                texit = i + 1 + H
            elif sig == -pos:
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
            slp = ent + (sp[i + 1] if sig > 0 else 0.0) - sig * sl_atr * atr[i]
            texit = i + 1 + H
    return n


def load(name):
    """Data of the 8 markets with the calibrated walk-forward predictions of one model."""
    H = HORIZON.get(name) or dz_horizon()
    data = [gbm3.build3(s, H) for s in gbm3.MARKETS]
    P = np.load(pred_file(name))
    for d in data:
        d["ok"] = d["tradable"]
        d.pop("X", None)
    cal, slopes = gbm.calibrated(data, [P[f"wf_{d['sym']}"] for d in data], H)
    for d, p in zip(data, cal, strict=True):
        b = rlib.load_bin(f"{gbm.EXPORT}/{d['sym']}_M5.bin")
        keep = b["time"] >= d["t"][0]
        d["h"], d["lw"] = b["high"][keep], b["low"][keep]
        d["move"] = p.astype(np.float64)
        d["H"] = H
    return data, slopes


def run(d, margin, y0, y1, real):
    H = d["H"]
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
        H,
        stop_atr(H),
        s,
        e,
        out,
    )
    t = pd.DataFrame(out[:n], columns=["bar", "dir", "ent", "ex", "atr", "cost"])
    t["R"] = (t.dir * (t.ex - t.ent) - t.cost) / t.atr / stop_atr(H)  # risk units
    t["year"] = d["years"][t.bar.astype(int)]
    t["time"] = d["t"][t.bar.astype(int)]
    t["sym"] = d["sym"]
    return t


def account(t):
    """10 000 USD, 0.5 % risk per trade, compounding, trades of all markets in time order."""
    t = t.sort_values("time")
    eq = START * np.cumprod(1.0 + RISK * t.R.values)
    eq = np.r_[START, eq]
    dd = float(np.max(1 - eq / np.maximum.accumulate(eq)) * 100)
    yrs = t.groupby("year").R.sum()
    return (eq[-1] / START - 1) * 100, dd, int((yrs > 0).sum()), len(yrs)


def evaluate(name):
    data, slopes = load(name)
    margins, rows, test_real, test_tester, cust_real, cust_tester = {}, [], [], [], [], []
    for d in data:
        vals = {mg: run(d, mg, *VALID, True).R.sum() for mg in MARGINS}
        mg = max(vals, key=vals.get)
        margins[d["sym"]] = mg
        tr, tt = run(d, mg, *TEST, True), run(d, mg, *TEST, False)
        cr, ct = run(d, mg, *CUSTOMER, True), run(d, mg, *CUSTOMER, False)
        test_real.append(tr)
        test_tester.append(tt)
        cust_real.append(cr)
        cust_tester.append(ct)
        rows.append((name, d["sym"], mg, vals[mg], tr.R.sum(), tt.R.sum(), len(tr), (tr.R > 0).mean() * 100))
    cols = ["model", "market", "margin", "valid_real", "test_real", "test_tester", "trades", "win%"]
    per = pd.DataFrame(rows, columns=cols)
    acc = {}
    for label, parts in (
        ("test_real", test_real),
        ("test_tester", test_tester),
        ("cust_real", cust_real),
        ("cust_tester", cust_tester),
    ):
        acc[label] = account(pd.concat(parts))
    yearly = pd.concat(test_real).groupby("year").R.sum()
    return per, acc, yearly, margins, slopes


def report():
    names = ["H12", "H24", "H48"]
    res = {n: evaluate(n) for n in names}
    valid = {n: res[n][0].valid_real.sum() for n in names}
    best_h = max(valid, key=valid.get)
    choice = dict(dz_horizon=HORIZON[best_h])
    try:
        open("ai7_pred_DZ.npz").close()
        names.append("DZ")
        res["DZ"] = evaluate("DZ")
        valid["DZ"] = res["DZ"][0].valid_real.sum()
    except FileNotFoundError:
        pass
    winner = max(valid, key=valid.get)
    choice.update(
        winner=winner,
        valid_real={n: round(float(v), 1) for n, v in valid.items()},
        margins=res[winner][3],
        slopes={str(k): v for k, v in res[winner][4].items()},
        horizon=HORIZON.get(winner) or choice["dz_horizon"],
    )
    json.dump(choice, open("ai7_choice.json", "w"), indent=1)
    summary = []
    for n in names:
        per, acc, yearly, _, _ = res[n]
        summary.append(
            (
                n,
                per.valid_real.sum(),
                per.test_real.sum(),
                per.test_tester.sum(),
                int(per.trades.sum()),
                *acc["test_real"][:2],
                *acc["cust_real"][:2],
                f"{acc['cust_real'][2]}/{acc['cust_real'][3]}",
                *acc["cust_tester"][:2],
            )
        )
    s = pd.DataFrame(
        summary,
        columns=[
            "model",
            "valid_real_u",
            "test_real_u",
            "test_tester_u",
            "test_trades",
            "test_real_%",
            "test_real_dd%",
            "cust_real_%",
            "cust_real_dd%",
            "cust_real_pos_yrs",
            "cust_tester_%",
            "cust_tester_dd%",
        ],
    )
    print(s.round(1).to_string(index=False))
    print(f"\nchosen on 2009-2018 (real costs): {winner}; DZ horizon: {choice['dz_horizon']}")
    per_all = pd.concat([res[n][0] for n in names])
    print("\n" + per_all.round(1).to_string(index=False))
    print("\ntest years, real costs, risk units:")
    print(pd.DataFrame({n: res[n][2] for n in names}).round(1).to_string())
    s.to_csv("ai7_report.csv", index=False)
    per_all.to_csv("ai7_markets.csv", index=False)


if __name__ == "__main__":
    if sys.argv[1] == "learn":
        learn(sys.argv[2])
    else:
        report()
