"""Trade count against curve quality on gold: the ML engine alone, the classic engines of SafeScalperPro
4.2 alone, and the ML ROLE settings that mix them (XAUUSD M5, real costs, 2009-2026).
Fixed before the first run:

- Risk: 0.5 % per classic trade at its own stop; ML trades at 0.5 % x 0.5 (risk factor of the gold-only
  EAs) at the 5-ATR safety stop. Returns are added without compounding (one 10 000 USD account).
- Settings:
  classic      US-Open Range + Scalp, every trade
  ml           the ML engine alone
  engine       both, nothing filtered (what the EAs do today)
  both_any     ML + classic trades the forecast does not contradict (veto_any of ml_copilot.py)
  both_conf    ML + classic trades the forecast confirms (edge >= 0.5)
  copilot      classic trades the forecast confirms, no ML trade of its own
- Costs: "real" = what live trading pays (US-Open 25 points a trade, Scalp and ML spread + 7 points of
  commission); "tester" = what the MT5 Strategy Tester charges on an account without commission (the
  spread only: median spread of the export for US-Open, the bar spread for Scalp and ML).
- Windows: 2009-2018 (validation), 2019-2026 (test), 2015-2026 (what customers usually backtest).
- Reported: trades per year, return, worst peak-to-valley drawdown of the summed curve, positive years.

Usage: python3 ml_balance.py
"""

import datetime as dt

import confirm_filter as cf
import gbm5
import meta
import ml_copilot as mc
import numpy as np
import pandas as pd
import rlib
import scalp

RISK, ML_FACTOR, SL_ATR = 0.005, 0.5, 5.0
WINDOWS = {"2009-2018": (2009, 2018), "2019-2026": (2019, 2026), "2015-2026": (2015, 2026)}
SETTINGS = ("classic", "ml", "engine", "both_any", "both_conf", "copilot")


def classic_trades(b, tester):
    """confirm_filter.trades with the cost of the chosen mode."""
    usopen_cost = float(np.median(b["spread"])) if tester else 25.0
    rows = []
    for _tm, j, d, R, k, _pts, _ in meta.events(b, usopen_cost, trend_filter=True, sl_atr=2.0, tp_atr=3.0):
        rows.append((int(j), int(j + k), d, 0, R))
    t, o, h, lw, c = b["time"], b["open"], b["high"], b["low"], b["close"]
    point = b["point"]
    _, _, atr14 = rlib.features(o, h, lw, c, t, False)
    mid, up, dn = scalp.bands(c, 20, 2.0)
    rsi = scalp.wilder_rsi(c, 2)
    ef, es = meta.ema(c, 50), meta.ema(c, 200)
    gmt = np.array([(int(x) - meta.server_offset_h(int(x) - 2 * 3600) * 3600) % 86400 // 60 for x in t])
    sp = b["spread"].astype(np.float64) * point
    comm = 0.0 if tester else 7 * point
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
        comm,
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
    df["year"] = [dt.datetime.fromtimestamp(int(t[j]), dt.timezone.utc).year for j in df.j]
    return df


def legs(tester):
    b = rlib.load_bin(f"{cf.EXPORT}/XAUUSD_M5.bin")
    df = classic_trades(b, tester)
    data, _ = gbm5.load()
    d = next(x for x in data if x["sym"] == "XAUUSD")
    df["side"] = df.dir.values * mc.forecast(df, b, d)
    classic = pd.DataFrame(
        {
            "time": b["time"][df.j.values],
            "year": df.year.values,
            "pnl": RISK * df.R.values,
            "any": mc.keep("veto_any", df.side.values),
            "conf": mc.keep("confirm", df.side.values),
            "src": "classic",
        }
    )
    t = gbm5.run(d, 1.0, True, 2009, 2026, not tester)
    ml = pd.DataFrame(
        {
            "time": d["t"][t.bar.astype(int).values],
            "year": t.year.values,
            "pnl": RISK * ML_FACTOR * t.R.values / SL_ATR,
            "any": True,
            "conf": True,
            "src": "ml",
        }
    )
    return classic, ml


def pick(classic, ml, setting):
    if setting == "classic":
        parts = [classic]
    elif setting == "ml":
        parts = [ml]
    elif setting == "engine":
        parts = [classic, ml]
    elif setting == "both_any":
        parts = [classic[classic["any"]], ml]
    elif setting == "both_conf":
        parts = [classic[classic["conf"]], ml]
    else:
        parts = [classic[classic["conf"]]]
    return pd.concat(parts).sort_values("time")


def stats(t, y0, y1):
    t = t[(t.year >= y0) & (t.year <= y1)]
    years = y1 - y0 + 1
    eq = np.concatenate([[0.0], np.cumsum(t.pnl.values)])
    dd = float((np.maximum.accumulate(eq) - eq).max())
    by = t.groupby("year").pnl.sum().reindex(range(y0, y1 + 1), fill_value=0.0)
    return {
        "trades_per_year": len(t) / years,
        "return_pct": 100 * float(t.pnl.sum()),
        "max_dd_pct": 100 * dd,
        "positive_years": f"{int((by > 0).sum())}/{years}",
        "ml_share_pct": 100 * float((t.src == "ml").mean()) if len(t) else 0.0,
    }


def main():
    rows = []
    for mode in ("real", "tester"):
        classic, ml = legs(mode == "tester")
        for s in SETTINGS:
            t = pick(classic, ml, s)
            for w, (y0, y1) in WINDOWS.items():
                rows.append({"costs": mode, "setting": s, "window": w, **stats(t, y0, y1)})
    res = pd.DataFrame(rows)
    res.to_csv("ml_balance_report.csv", index=False)
    pd.set_option("display.width", 160)
    print(res.round(1).to_string(index=False))


if __name__ == "__main__":
    main()
