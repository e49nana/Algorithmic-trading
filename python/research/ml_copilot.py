"""ASQ Learn as a co-pilot of the classic engines: can the ML forecast veto the bad entries of the
SafeScalperPro 4.2 engines (US-Open Range and Scalp, XAUUSD M5) instead of only trading on its own?
Fixed before the first run:

- Classic trades: the replicas of confirm_filter.py (US-Open Range and Scalp Engine, 2004-2026).
- Forecast: the walk-forward predictions of rung D used by the EAs (gbm5.load), known at the close of
  the bar before the classic entry. Edge = expected move x ATR / entry threshold of the ML engine
  (spread + 7 points, margin 1.0 on gold): edge >= 1 means the ML engine would trade itself.
- Rules, no parameter fitted:
  none        every classic trade
  veto_strong skip a classic trade when the forecast points the other way with edge >= 1
  veto_any    skip a classic trade when the forecast points the other way, whatever its size
  confirm     keep a classic trade only when the forecast points the same way with edge >= 0.5
- Choice on 2009-2018 (validation), test 2019-2026 never used for the choice.
- Also counted: trades per year of the ML engine itself on XAUUSD (real costs), to see who trades.

Usage: python3 ml_copilot.py
"""

import confirm_filter as cf
import gbm5
import numpy as np
import pandas as pd
import rlib

VALID, TEST = (2009, 2018), (2019, 2026)
RULES = ("none", "veto_strong", "veto_any", "confirm")


def forecast(df, b, d):
    """Signed edge of the forecast known at the open of each classic entry bar (NaN when absent)."""
    tj = b["time"][np.maximum(df.j.values - 1, 0)]
    k = np.searchsorted(d["t"], tj)
    ok = (k < len(d["t"])) & (d["t"][np.minimum(k, len(d["t"]) - 1)] == tj)
    k = np.minimum(k, len(d["t"]) - 1)
    thr = d["cost_dec"][k] * 1.0
    edge = d["move"][k] * d["atr"][k] / thr
    edge[~ok] = np.nan
    return edge


def keep(rule, side):
    """side = direction x signed edge (> 0: the forecast agrees with the trade)."""
    s = np.nan_to_num(side, nan=0.0)
    if rule == "veto_strong":
        return s > -1.0
    if rule == "veto_any":
        return s >= 0.0
    if rule == "confirm":
        return s >= 0.5
    return np.ones(len(s), bool)


def score(df, m, years):
    sel = m & df.year.between(*years).values
    by = df[sel].groupby("year").R.sum().reindex(range(years[0], years[1] + 1), fill_value=0.0)
    return by.sum(), int((by > 0).sum()), int(sel.sum())


def main():
    b = rlib.load_bin(f"{cf.EXPORT}/XAUUSD_M5.bin")
    df, _ = cf.trades(b)
    data, _ = gbm5.load()
    d = next(x for x in data if x["sym"] == "XAUUSD")
    df["side"] = df.dir.values * forecast(df, b, d)
    df = df[df.year >= VALID[0]].reset_index(drop=True)
    rows = []
    for rule in RULES:
        m = keep(rule, df.side.values)
        for eng, name in ((0, "US-Open"), (1, "Scalp"), (None, "both")):
            e = np.ones(len(df), bool) if eng is None else (df.eng == eng).values
            v = score(df, m & e, VALID)
            t = score(df, m & e, TEST)
            rows.append((rule, name, *v, *t))
            print(
                f"{rule:>11s} {name:>7s} | valid {v[0]:+7.1f} R ({v[1]}/10 years, {v[2]} trades) | "
                f"test {t[0]:+7.1f} R ({t[1]}/8 years, {t[2]} trades)",
                flush=True,
            )
    res = pd.DataFrame(
        rows, columns=["rule", "engine", "valid", "valid_pos", "valid_n", "test", "test_pos", "test_n"]
    )
    res.to_csv("ml_copilot_report.csv", index=False)
    both = res[res.engine == "both"].set_index("rule")
    best = both.valid.idxmax()
    print(f"\nCHOICE on 2009-2018: {best} -> test 2019-2026 {both.loc[best, 'test']:+.1f} R")
    ml = gbm5.run(d, 1.0, True, VALID[0], TEST[1], True)
    per = pd.DataFrame(
        {
            "ML": ml.groupby("year").size(),
            "US-Open": df[df.eng == 0].groupby("year").size(),
            "Scalp": df[df.eng == 1].groupby("year").size(),
        }
    ).fillna(0)
    per.astype(int).to_csv("ml_copilot_counts.csv")
    print("\nTrades per year on XAUUSD (no filter):")
    print(per.astype(int).to_string())


if __name__ == "__main__":
    main()
