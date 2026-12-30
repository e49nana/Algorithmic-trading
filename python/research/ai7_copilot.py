"""The 4-hour AI model as co-pilot of the gold engines of Pro and Prime (US-Open Range and Scalp, XAUUSD M5):
does the CO-PILOT role still work when the forecast changes from 1 hour (v5) to 4 hours (v6)? A check made
after the model choice, with the rules of ml_copilot.py unchanged:

- Classic trades: the replicas of confirm_filter.py (US-Open Range and Scalp Engine).
- Forecast: walk-forward predictions of each model, calibrated past-only, known at the close of the bar
  before the classic entry. Edge = expected move x ATR / entry threshold of the AI engine on gold, as the EA
  computes it: (spread + 7 points) x margin of the model on gold (1.0 for v5, 1.5 for v6).
- Rules: none, veto_strong, veto_any, confirm (the EA's CO-PILOT: keep a classic trade only when the
  forecast agrees with edge >= 0.5). Valid 2009-2018, test 2019-2026, R of the classic trades.

Usage: python3 ai7_copilot.py
"""

import ai7
import confirm_filter as cf
import ml_copilot as mc
import numpy as np
import pandas as pd
import rlib

GOLD_MARGIN = {"H12": 1.0, "H48": 1.5}


def main():
    b = rlib.load_bin(f"{cf.EXPORT}/XAUUSD_M5.bin")
    base, _ = cf.trades(b)
    base = base.copy()
    rows = []
    for name, mg in GOLD_MARGIN.items():
        data, _ = ai7.load(name)
        d = next(x for x in data if x["sym"] == "XAUUSD")
        del data
        df = base.copy()
        tj = b["time"][np.maximum(df.j.values - 1, 0)]
        k = np.searchsorted(d["t"], tj)
        k = np.minimum(k, len(d["t"]) - 1)
        ok = d["t"][k] == tj
        edge = d["move"][k] * d["atr"][k] / (d["cost_dec"][k] * mg)
        edge[~ok] = np.nan
        df["side"] = df.dir.values * edge
        df = df[df.year >= mc.VALID[0]].reset_index(drop=True)
        for rule in mc.RULES:
            m = mc.keep(rule, df.side.values)
            for eng, label in ((0, "US-Open"), (1, "Scalp"), (None, "both")):
                e = np.ones(len(df), bool) if eng is None else (df.eng == eng).values
                v = mc.score(df, m & e, mc.VALID)
                t = mc.score(df, m & e, mc.TEST)
                rows.append((name, rule, label, *v, *t))
    res = pd.DataFrame(
        rows,
        columns=["model", "rule", "engine", "valid", "valid_pos", "valid_n", "test", "test_pos", "test_n"],
    )
    res.to_csv("ai7_copilot.csv", index=False)
    print(res.round(1).to_string(index=False))


if __name__ == "__main__":
    main()
