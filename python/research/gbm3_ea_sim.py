"""Simulation of the ASQ_Learn3 EA as the MT5 tester runs it (open prices, bid bars, spread of the bar):
decision on the last closed bar, cost = max(floor, spread now + 7 points), no entry 23:00-01:59 server,
hold 12 bars, safety stop 5 ATR, buy pays the spread at entry, sell at exit, no commission charged."""

import gbm
import gbm3
import numpy as np
import onnxruntime as ort
import pandas as pd
import rlib
from numba import njit

H, SLOPE, SL_ATR = 12, 0.679, 5.0


@njit(cache=True)
def sim(move, o, h, lw, sp, atr, hour, floor, comm, s, e, out):
    n_tr = 0
    i = s
    while i < e:
        if move[i - s] == move[i - s] and hour[i] != 23 and hour[i] != 0 and hour[i] != 1 and atr[i] > 0.0:
            cost = max(floor, sp[i + 1] + comm)
            if abs(move[i - s]) * atr[i] > cost:
                d = 1 if move[i - s] > 0 else -1
                ent = o[i + 1] + (sp[i + 1] if d > 0 else 0.0)  # buy at ask
                slp = ent - d * SL_ATR * atr[i]
                ex = 0.0
                for k in range(i + 1, i + 1 + H):  # bars held
                    if d > 0 and lw[k] <= slp:
                        ex = slp
                        break
                    if d < 0 and h[k] + sp[k] >= slp:
                        ex = slp
                        break
                if ex == 0.0:
                    ex = o[i + 1 + H] + (sp[i + 1 + H] if d < 0 else 0.0)  # sell back at ask
                out[n_tr, 0] = i
                out[n_tr, 1] = d * (ex - ent)
                out[n_tr, 2] = atr[i]
                out[n_tr, 3] = o[i + 1 + H]
                n_tr += 1
                i += H
                continue
        i += 1
    return n_tr


def usd(sym, pts_price, px):
    units = {"XAGUSD": 50.0, "XAUUSD": 1.0}.get(sym, 1000.0)  # 0.01 lot
    v = units * pts_price
    return v / px if sym.startswith("USD") else v


def run(sym, move_by_bar, y0, y1):
    d = gbm3.build3(sym, H)
    b = rlib.load_bin(f"{gbm.EXPORT}/{sym}_M5.bin")
    keep = b["time"] >= d["t"][0]
    h, lw = b["high"][keep], b["low"][keep]
    hour = ((d["t"] % 86400) // 3600).astype(np.int64)
    rows = []
    for Y in range(y0, y1 + 1):
        sel = np.nonzero(d["years"] == Y)[0]
        if len(sel) == 0:
            continue
        s, e = int(sel[0]), int(min(sel[-1] + 1, len(d["o"]) - H - 2))
        mv = move_by_bar(d, s, e)
        out = np.zeros((e - s, 4))
        n = sim(
            mv,
            d["o"],
            h,
            lw,
            d["spread"],
            d["atr"],
            hour,
            d["cost"],
            gbm3.COMMISSION_PTS * d["point"],
            s,
            e,
            out,
        )
        for i, pnl, a, px in out[:n]:
            rows.append((sym, Y, pd.Timestamp(int(d["t"][int(i)]), unit="s"), pnl / a, usd(sym, pnl, px)))
    return pd.DataFrame(rows, columns=["sym", "year", "time", "R", "usd"])


if __name__ == "__main__":
    sess = ort.InferenceSession("ASQ_Learn3_H12.onnx")

    def final_model(d, s, e):  # the model delivered in the EA (learned until 30 Nov 2026)
        return SLOPE * sess.run(None, {"input": d["X"][s:e]})[0].ravel().astype(np.float64)

    P = np.load("gbm3_pred_H12.npz")
    cal = {}
    data = [gbm3.build3(s, H) for s in gbm3.MARKETS]
    for dd in data:
        dd["ok"] = dd["tradable"]
    preds, _ = gbm.calibrated(data, [P[s] for s in gbm3.MARKETS], H)
    for dd, p in zip(data, preds, strict=True):
        cal[dd["sym"]] = p

    def walk_forward(d, s, e):  # each year predicted by a model that never saw it
        return cal[d["sym"]][s:e].astype(np.float64)

    print(f"{'market':8s} | {'2026, delivered model (in-sample)':38s} | walk-forward 2013-2026, EA rules")
    tot26 = tot_wf = 0.0
    for sym in gbm3.MARKETS:
        a = run(sym, final_model, 2026, 2026)
        w = run(sym, walk_forward, 2013, 2026)
        tot26 += a.usd.sum()
        tot_wf += w.usd.sum()
        wy = w.groupby("year").usd.sum()
        print(
            f"{sym:8s} | {len(a):4d} trades, {a.R.sum():+7.1f} R, {a.usd.sum():+8.2f} USD | "
            f"{len(w):5d} trades, {w.R.sum():+7.1f} R, {w.usd.sum():+8.2f} USD, "
            f"positive years {(wy > 0).sum()}/{len(wy)}, "
            f"last trade {w.time.max() if len(w) else '-'}"
        )
    print(f"TOTAL 0.01 lot: 2026 in-sample {tot26:+.2f} USD | walk-forward 2013-2026 {tot_wf:+.2f} USD")
    print("first trades 2026 EURUSD:", run("EURUSD", final_model, 2026, 2026).head(5).to_string(index=False))
