"""ASQ Learn v6 research: what makes the backtest curve of the v5 ML engine smoother, without overfitting.
Every variant is decided on 2009-2018 or walk-forward, and scored on 2019-2026 and 2015-2026 (the
window customers test). One 10 000 USD account trading the markets together, tester costs (spread
only) and real costs (spread + 7 points), trades of gbm5.py (extend exit, per-market margins).

Variants, fixed before the run:
- base: 0.5 % risk per trade at the 5-ATR stop, all 8 markets.
- conf: risk x clip(edge, 1, 2) / 1.5, edge = expected move / entry threshold (bigger bets on stronger
  signals, same average risk).
- brake: risk halved while the account is more than 6 % below its peak.
- wfsel: each year, only the markets whose walk-forward result (real costs) of all previous years is
  positive (no hindsight).
- hind: EURUSD, USDJPY, GBPUSD, USDCHF, XAUUSD only, chosen after seeing 2019-2026 (hindsight: this
  is the one variant that uses the test years, shown for comparison).

Usage: python3 gbm6_compromise.py
"""

import gbm5
import numpy as np
import pandas as pd

RISK, START = 0.005, 10000.0
HIND = {"EURUSD", "USDJPY", "GBPUSD", "USDCHF", "XAUUSD"}


def trades(data, chosen, real):
    rows = []
    for d in data:
        t = gbm5.run(d, chosen[d["sym"]], True, 2009, 2026, real)
        b = t.bar.astype(int).values
        thr = d["cost_dec"][b] * chosen[d["sym"]]
        t["edge"] = np.abs(d["move"][b]) * d["atr"][b] / thr
        t["time"] = d["t"][b]
        t["sym"] = d["sym"]
        upu = gbm5.CONTRACT.get(d["sym"], 100000.0)
        t["upu"] = upu / t.ex if d["sym"].startswith("USD") else upu
        rows.append(t)
    return pd.concat(rows).sort_values("time").reset_index(drop=True)


def account(t, y0, y1, conf=False, brake=False, allowed=None):
    t = t[(t.year >= y0) & (t.year <= y1)]
    bal = peak = START
    eq, months = [START], {}
    for r in t.itertuples(index=False):
        if allowed is not None and r.sym not in allowed.get(int(r.year), set()):
            continue
        risk = RISK
        if conf:
            risk *= min(2.0, max(1.0, r.edge)) / 1.5
        if brake and bal < peak * 0.94:
            risk *= 0.5
        lots = max(0.01, np.floor(bal * risk / (gbm5.SL_ATR * r.atr * r.upu) / 0.01) * 0.01)
        pnl = lots * r.upu * (r.dir * (r.ex - r.ent) - r.cost)
        bal += pnl
        peak = max(peak, bal)
        eq.append(bal)
        m = pd.Timestamp(int(r.time), unit="s").strftime("%Y-%m")
        months[m] = months.get(m, 0.0) + pnl
    eq = np.array(eq)
    dd = float(np.max(1 - eq / np.maximum.accumulate(eq)) * 100)
    x = np.arange(len(eq))
    r2 = float(np.corrcoef(x, np.log(eq))[0, 1] ** 2) if len(eq) > 2 else 0.0
    mv = np.array(list(months.values()))
    return dict(
        net=(eq[-1] / START - 1) * 100,
        dd=dd,
        trades=len(eq) - 1,
        pos_months=float((mv > 0).mean() * 100) if len(mv) else 0.0,
        smooth_r2=r2,
    )


def wf_allowed(t_real):
    """Each year: markets whose real-cost R over all previous years (from 2009) is positive."""
    out = {}
    for Y in range(2010, 2027):
        past = t_real[t_real.year < Y].groupby("sym").R.sum()
        out[Y] = set(past[past > 0].index)
    out[2009] = set(t_real.sym.unique())
    return out


def main():
    data, _ = gbm5.load()
    import json

    chosen = json.load(open("gbm5_choice.json"))["margins"]
    t_tester, t_real = trades(data, chosen, False), trades(data, chosen, True)
    allowed = wf_allowed(t_real)
    hind = {Y: HIND for Y in range(2009, 2027)}
    variants = {
        "base": {},
        "conf": dict(conf=True),
        "brake": dict(brake=True),
        "conf+brake": dict(conf=True, brake=True),
        "wfsel": dict(allowed=allowed),
        "wfsel+conf+brake": dict(allowed=allowed, conf=True, brake=True),
        "hind (hindsight)": dict(allowed=hind),
        "hind+conf+brake (hindsight)": dict(allowed=hind, conf=True, brake=True),
    }
    rows = []
    for name, kw in variants.items():
        for cost, t in (("tester", t_tester), ("real", t_real)):
            v = account(t, 2009, 2018, **kw)
            c = account(t, 2015, 2026, **kw)
            s = account(t, 2019, 2026, **kw)
            rows.append(
                (
                    name,
                    cost,
                    v["net"],
                    s["net"],
                    c["net"],
                    c["dd"],
                    c["pos_months"],
                    c["smooth_r2"],
                    c["trades"],
                )
            )
    df = pd.DataFrame(
        rows,
        columns=[
            "variant",
            "costs",
            "valid_09_18_%",
            "test_19_26_%",
            "cust_15_26_%",
            "cust_maxDD_%",
            "cust_pos_months_%",
            "cust_smooth_R2",
            "cust_trades",
        ],
    )
    print(df.round(2).to_string(index=False))
    df.to_csv("gbm6_report.csv", index=False)
    print("\nwalk-forward market set by year:", {Y: sorted(s) for Y, s in allowed.items() if Y >= 2015})


if __name__ == "__main__":
    main()
