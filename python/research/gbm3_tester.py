"""Backtest simulation of the ASQ_Learn3 1.01 EA, as the MT5 tester runs it, one 10 000 USD account per
market: delivered model, open prices, spread of each bar, risk 0.5 % of the balance at the 5-ATR stop."""

import sys

import gbm
import gbm3
import numpy as np
import onnxruntime as ort
import pandas as pd
import rlib
from numba import njit

H, SLOPE, SL_ATR, RISK = 12, 0.679, 5.0, 0.005
CONTRACT = {"XAUUSD": 100.0, "XAGUSD": 5000.0}


@njit(cache=True)
def trades(move, o, h, lw, sp, atr, hour, floor, comm, s, e, out, margin=1.0):
    n = 0
    i = s
    while i < e:
        m = move[i - s]
        if hour[i] != 23 and hour[i] != 0 and hour[i] != 1 and atr[i] > 0.0:
            if abs(m) * atr[i] > margin * max(floor, sp[i + 1] + comm):
                d = 1 if m > 0 else -1
                ent = o[i + 1] + (sp[i + 1] if d > 0 else 0.0)
                stop = SL_ATR * atr[i]
                slp = ent - d * stop
                ex = 0.0
                for k in range(i + 1, i + 1 + H):
                    if d > 0 and lw[k] <= slp:
                        ex = slp
                        break
                    if d < 0 and h[k] + sp[k] >= slp:
                        ex = slp
                        break
                if ex == 0.0:
                    ex = o[i + 1 + H] + (sp[i + 1 + H] if d < 0 else 0.0)
                out[n, 0] = i
                out[n, 1] = d
                out[n, 2] = ent
                out[n, 3] = ex
                out[n, 4] = stop
                n += 1
                i += H
                continue
        i += 1
    return n


def backtest(sym, sess, y0, y1, start=10000.0, slope=SLOPE, margin=1.0, move_fn=None):
    d = gbm3.build3(sym, H)
    b = rlib.load_bin(f"{gbm.EXPORT}/{sym}_M5.bin")
    keep = b["time"] >= d["t"][0]
    h, lw = b["high"][keep], b["low"][keep]
    hour = ((d["t"] % 86400) // 3600).astype(np.int64)
    sel = np.nonzero((d["years"] >= y0) & (d["years"] <= y1))[0]
    s, e = int(sel[0]), int(min(sel[-1] + 1, len(d["o"]) - H - 2))
    if move_fn is None:
        move = slope * sess.run(None, {"input": d["X"][s:e]})[0].ravel().astype(np.float64)
    else:
        move = np.nan_to_num(move_fn(d, s, e)).astype(np.float64)
    out = np.zeros((e - s, 5))
    n = trades(
        move,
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
        margin,
    )
    contract = CONTRACT.get(sym, 100000.0)
    bal, rows = start, []
    for i, dr, ent, ex, stop in out[:n]:
        usd_per_unit = contract / ex if sym.startswith("USD") else contract  # USD per 1.0 price move, 1 lot
        lots = max(0.01, min(100.0, np.floor(bal * RISK / (stop * usd_per_unit) / 0.01) * 0.01))
        pnl = lots * usd_per_unit * dr * (ex - ent)
        bal += pnl
        rows.append((pd.Timestamp(int(d["t"][int(i)]), unit="s"), lots, pnl, bal))
    return pd.DataFrame(rows, columns=["time", "lots", "pnl", "balance"])


def stats(df, start=10000.0):
    eq = np.r_[start, df.balance.values]
    dd = np.max(1 - eq / np.maximum.accumulate(eq)) * 100
    gp, gl = df.pnl[df.pnl > 0].sum(), -df.pnl[df.pnl < 0].sum()
    return dict(
        final=eq[-1],
        net=(eq[-1] / start - 1) * 100,
        dd=dd,
        n=len(df),
        win=(df.pnl > 0).mean() * 100,
        pf=gp / gl if gl > 0 else np.inf,
    )


if __name__ == "__main__":
    y0, y1 = (int(sys.argv[1]), int(sys.argv[2])) if len(sys.argv) > 2 else (2010, 2026)
    sess = ort.InferenceSession("ASQ_Learn3_H12.onnx")
    curves = {}
    for sym in gbm3.MARKETS:
        df = backtest(sym, sess, y0, y1)
        st = stats(df)
        curves[sym] = df.set_index("time").balance.resample("YE").last().ffill()
        print(
            f"{sym}: final {st['final']:9.0f} USD | net {st['net']:+7.1f} % | max DD {st['dd']:5.1f} % | "
            f"{st['n']:6d} trades | win {st['win']:4.1f} % | PF {st['pf']:.2f}"
        )
    c = pd.DataFrame(curves).ffill().fillna(10000.0)
    c.index = c.index.year
    print(c.round(0).astype(int).to_string())
