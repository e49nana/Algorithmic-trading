"""Re-optimisation of the two SafeScalperPro 4.2 engines on XAUUSD M5, as close to overfitting as possible
without overfitting. Fixed before the first run:

- US-Open Range grid (24): range 15 or 30 min, window 120 or 240 min, SL 1.5 or 2 ATR, TP 2, 3 or 4 ATR;
  EMA 50/200 filter on, exit after 96 bars, 25 points per trade.
- Scalp Engine grid (48): RSI(2) 5/95, 10/90 or 20/80; Bollinger 2.0 or 2.5; SL 1.5/2 or 2/3 ATR (EU/US);
  time stop 12/24 or 24/48 bars; sessions EU+US (Pro) or US only (Prime); spread of the entry bar + 7 points.
- Each year, every engine trades the setting with the best result over all the previous years (walk-forward).
- Reported: walk-forward 2009-2018 and 2019-2026, the Pro 4.2 setting, and the pure overfit (the setting
  that is best over 2004-2026, chosen after seeing every year).
"""

import datetime as dt
import itertools

import meta
import numpy as np
import pandas as pd
import rlib
import scalp
from numba import njit

EXPORT = "/mnt/user-data/uploads/Common/Files/ASQ_Learn/export"
OR_GRID = list(itertools.product((15, 30), (120, 240), (1.5, 2.0), (2.0, 3.0, 4.0)))
SC_GRID = list(
    itertools.product(
        ((5, 95), (10, 90), (20, 80)),
        (2.0, 2.5),
        ((1.5, 2.0), (2.0, 3.0)),
        ((12, 24), (24, 48)),
        (True, False),
    )
)
PRO_OR, PRO_SC = (15, 240, 2.0, 3.0), ((10, 90), 2.0, (1.5, 2.0), (12, 24), True)


@njit(cache=True)
def scalp_replay(
    o,
    h,
    lw,
    c,
    sp,
    gmt,
    atr,
    mid,
    up,
    dn,
    rsi,
    ef,
    es,
    cost,
    min_dist,
    lo_rsi,
    hi_rsi,
    sl_eu,
    sl_us,
    ts_eu,
    ts_us,
    eu_on,
):
    n = len(c)
    res = []
    j = 210
    while j < n - 1:
        g = gmt[j]
        in_eu = eu_on and 420 <= g < 780
        in_us = 780 <= g < 1200
        a = atr[j - 1]
        if not (in_eu or in_us) or a <= 0 or sp[j] > 0.12 * a:
            j += 1
            continue
        d = 0
        if c[j - 1] < dn[j - 1] and rsi[j - 1] < lo_rsi:
            d = 1
        elif c[j - 1] > up[j - 1] and rsi[j - 1] > hi_rsi:
            d = -1
        if d != 0 and in_us and ((d > 0 and ef[j - 1] <= es[j - 1]) or (d < 0 and ef[j - 1] >= es[j - 1])):
            d = 0
        if d == 0:
            j += 1
            continue
        sl_d = max(a * (sl_eu if in_eu else sl_us), min_dist)
        entry = o[j]
        sl = entry - d * sl_d
        tp = mid[j - 1]
        if d * (tp - entry) < min_dist:
            tp = entry + d * min_dist
        end = min(j + (ts_eu if in_eu else ts_us), n - 1)
        px = o[end]
        k_exit = end
        for k in range(j, end):
            if k > j and (
                (d == 1 and (o[k] <= sl or o[k] >= tp)) or (d == -1 and (o[k] >= sl or o[k] <= tp))
            ):
                px = o[k]
                k_exit = k
                break
            if (d == 1 and lw[k] <= sl) or (d == -1 and h[k] >= sl):
                px = sl
                k_exit = k
                break
            if (d == 1 and h[k] >= tp) or (d == -1 and lw[k] <= tp):
                px = tp
                k_exit = k
                break
        res.append((j, (d * (px - entry) - (sp[j] + cost)) / sl_d))
        j = max(k_exit, j) + 1
    return res


def yearly(times, rows):
    out = {}
    for j, R in rows:
        y = dt.datetime.fromtimestamp(int(times[j]), dt.timezone.utc).year
        out[y] = out.get(y, 0.0) + R
    return out


def walk(table, years):
    """Each year: the setting with the best sum over the previous years."""
    res = {}
    for Y in years:
        past = [k for k in table if any(y < Y for y in table[k])]
        if not past or Y - min(years) < 3:
            continue
        best = max(table, key=lambda k: sum(v for y, v in table[k].items() if y < Y))
        res[Y] = (best, table[best].get(Y, 0.0))
    return res


def summary(name, table, years):
    wf = walk(table, years)
    s = pd.Series({y: r for y, (_, r) in wf.items()})
    v, t = s[(s.index >= 2009) & (s.index <= 2018)], s[s.index >= 2019]
    print(
        f"{name}: walk-forward 2009-2018 {v.sum():+.1f} R ({(v > 0).sum()}/10) | 2019-2026 {t.sum():+.1f} R "
        f"({(t > 0).sum()}/8) | last choice {wf[max(wf)][0]}"
    )
    return wf


if __name__ == "__main__":
    b = rlib.load_bin(f"{EXPORT}/XAUUSD_M5.bin")
    t, o, h, lw, c = b["time"], b["open"], b["high"], b["low"], b["close"]
    pt = b["point"]
    years = sorted({dt.datetime.fromtimestamp(int(x), dt.timezone.utc).year for x in t[:: 288 * 20]})
    or_tab = {}
    for rl, win, sl, tp in OR_GRID:
        ev = meta.events(b, 25.0, trend_filter=True, len_min=rl, window_min=win, sl_atr=sl, tp_atr=tp)
        or_tab[(rl, win, sl, tp)] = yearly(t, [(e[1], e[3]) for e in ev])
    _, _, atr14 = rlib.features(o, h, lw, c, t, False)
    ef, es = meta.ema(c, 50), meta.ema(c, 200)
    rsi = scalp.wilder_rsi(c, 2)
    gmt = np.array([(int(x) - meta.server_offset_h(int(x) - 2 * 3600) * 3600) % 86400 // 60 for x in t])
    sp = b["spread"].astype(np.float64) * pt
    bands = {k: scalp.bands(c, 20, k) for k in (2.0, 2.5)}
    sc_tab = {}
    for (lo, hi), bd, (se, su), (te, tu), eu in SC_GRID:
        mid, up, dn = bands[bd]
        rows = scalp_replay(
            o, h, lw, c, sp, gmt, atr14, mid, up, dn, rsi, ef, es, 7 * pt, 5 * pt, lo, hi, se, su, te, tu, eu
        )
        sc_tab[((lo, hi), bd, (se, su), (te, tu), eu)] = yearly(t, rows)
    for name, tab, pro in (("US-Open", or_tab, PRO_OR), ("Scalp", sc_tab, PRO_SC)):
        p = pd.Series(tab[pro])
        print(
            f"{name} Pro 4.2 setting {pro}: "
            f"2009-2018 {p[(p.index >= 2009) & (p.index <= 2018)].sum():+.1f} R | "
            f"2019-2026 {p[p.index >= 2019].sum():+.1f} R"
        )
        best = max(tab, key=lambda k: sum(tab[k].values()))
        q = pd.Series(tab[best])
        print(
            f"{name} pure overfit (best over 2004-2026, chosen after the fact) {best}: 2009-2018 "
            f"{q[(q.index >= 2009) & (q.index <= 2018)].sum():+.1f} R | "
            f"2019-2026 {q[q.index >= 2019].sum():+.1f} R"
        )
        summary(name, tab, years)
