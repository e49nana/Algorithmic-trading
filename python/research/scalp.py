"""Scalp Engine of SafeScalperPro 4.2 (SSPScalp.mqh) replayed on exported M5 bars.

Rules: 07:00-20:00 GMT, one position at a time, skip when spread > 12% of ATR(14).
Buy when the M5 close is under the lower Bollinger band (20, 2) and RSI(2) < 10; sell on the
mirror. 13:00-20:00 GMT (US part): only with the EMA 50/200 trend. Stop 1.5 ATR (EU part) or
2 ATR (US part), target the Bollinger middle line, time stop 12 bars (EU) or 24 bars (US)."""

import datetime as dt

import meta
import numpy as np
import rlib
from numba import njit


@njit(cache=True)
def wilder_rsi(c, p):
    n = len(c)
    out = np.full(n, 50.0)
    if n <= p:
        return out
    g = 0.0
    lo = 0.0
    for i in range(1, p + 1):
        d = c[i] - c[i - 1]
        g += d if d > 0 else 0.0
        lo += -d if d < 0 else 0.0
    g /= p
    lo /= p
    out[p] = 100.0 if lo == 0 else 100.0 - 100.0 / (1.0 + g / lo)
    for i in range(p + 1, n):
        d = c[i] - c[i - 1]
        g = (g * (p - 1) + (d if d > 0 else 0.0)) / p
        lo = (lo * (p - 1) + (-d if d < 0 else 0.0)) / p
        out[i] = 100.0 if lo == 0 else 100.0 - 100.0 / (1.0 + g / lo)
    return out


@njit(cache=True)
def bands(c, p, k):
    n = len(c)
    mid = np.zeros(n)
    up = np.zeros(n)
    dn = np.zeros(n)
    for i in range(p - 1, n):
        s = 0.0
        for j in range(i - p + 1, i + 1):
            s += c[j]
        m = s / p
        v = 0.0
        for j in range(i - p + 1, i + 1):
            v += (c[j] - m) * (c[j] - m)
        sd = (v / p) ** 0.5
        mid[i] = m
        up[i] = m + k * sd
        dn[i] = m - k * sd
    return mid, up, dn


@njit(cache=True)
def replay(
    o,
    h,
    lw,
    c,
    spread_px,
    gmt_min,
    atr,
    mid,
    up,
    dn,
    rsi,
    ef,
    es,
    cost,
    min_dist,
    bar_spread,
    spread_frac,
    d1_trend,
    use_d1,
):
    n = len(c)
    res = []
    j = 210
    while j < n - 1:
        g = gmt_min[j]
        in_eu = 420 <= g < 780
        in_us = 780 <= g < 1200
        if not (in_eu or in_us):
            j += 1
            continue
        a = atr[j - 1]
        if a <= 0 or spread_px[j] > spread_frac * a:
            j += 1
            continue
        d = 0
        if c[j - 1] < dn[j - 1] and rsi[j - 1] < 10:
            d = 1
        elif c[j - 1] > up[j - 1] and rsi[j - 1] > 90:
            d = -1
        if d != 0 and in_us:
            bull = ef[j - 1] > es[j - 1]
            if (d > 0 and not bull) or (d < 0 and bull):
                d = 0
        if d != 0 and use_d1 and d != d1_trend[j]:
            d = 0
        if d == 0:
            j += 1
            continue
        sl_d = max(a * (1.5 if in_eu else 2.0), min_dist)
        tstop = 12 if in_eu else 24
        entry = o[j]
        sl = entry - d * sl_d
        tp = mid[j - 1]
        if d * (tp - entry) < min_dist:
            tp = entry + d * min_dist
        end = min(j + tstop, n - 1)
        px = o[end]
        k_exit = end
        for k in range(j, end):
            if k > j:
                if d == 1 and (o[k] <= sl or o[k] >= tp):
                    px = o[k]
                    k_exit = k
                    break
                if d == -1 and (o[k] >= sl or o[k] <= tp):
                    px = o[k]
                    k_exit = k
                    break
            if d == 1:
                if lw[k] <= sl:
                    px = sl
                    k_exit = k
                    break
                if h[k] >= tp:
                    px = tp
                    k_exit = k
                    break
            else:
                if h[k] >= sl:
                    px = sl
                    k_exit = k
                    break
                if lw[k] <= tp:
                    px = tp
                    k_exit = k
                    break
        pnl = d * (px - entry) - (spread_px[j] + cost if bar_spread else cost)
        res.append((j, d, pnl, pnl / sl_d, k_exit))
        j = max(k_exit, j) + 1  # one position at a time: next entry after the exit bar
    return res


def daily_trend(t, c, p):
    """+1 / -1 when yesterday's daily close is above / below its p-day average (server days), else 0."""
    day = t // 86400
    starts = np.r_[0, np.nonzero(np.diff(day))[0] + 1]
    ends = np.r_[starts[1:], len(t)]
    dclose = c[ends - 1]
    sma = np.full(len(dclose), np.nan)
    cs = np.cumsum(np.r_[0.0, dclose])
    sma[p - 1 :] = (cs[p:] - cs[:-p]) / p
    sig = np.where(dclose > sma, 1, np.where(dclose < sma, -1, 0))
    sig[np.isnan(sma)] = 0
    out = np.zeros(len(t), np.int64)
    for k in range(1, len(starts)):
        out[starts[k] : ends[k]] = sig[k - 1]
    return out


def run(bars, cost_pts, bar_spread=False, spread_frac=0.12, use_d1=False):
    t, o, h, lw, c = bars["time"], bars["open"], bars["high"], bars["low"], bars["close"]
    point = bars["point"]
    _, _, atr14 = rlib.features(o, h, lw, c, t, False)
    mid, up, dn = bands(c, 20, 2.0)
    rsi = wilder_rsi(c, 2)
    ef, es = meta.ema(c, 50), meta.ema(c, 200)
    gmt = np.array([(int(x) - meta.server_offset_h(int(x) - 2 * 3600) * 3600) % 86400 // 60 for x in t])
    spread_px = bars["spread"].astype(np.float64) * point
    d1 = daily_trend(t, c, 100)
    cost = cost_pts * point
    tr = replay(
        o,
        h,
        lw,
        c,
        spread_px,
        gmt,
        atr14,
        mid,
        up,
        dn,
        rsi,
        ef,
        es,
        cost,
        5 * point,
        bar_spread,
        spread_frac,
        d1,
        use_d1,
    )
    years = np.array([dt.datetime.fromtimestamp(int(t[x[0]]), dt.timezone.utc).year for x in tr])
    pnl_pts = np.array([x[2] for x in tr]) / point
    r = np.array([x[3] for x in tr])
    t_in = np.array([t[x[0]] for x in tr])
    t_out = np.array([t[x[4]] for x in tr])
    return years, pnl_pts, r, t_in, t_out


def own_r_filter(t_in, t_out, r, days, min_trades=20):
    """Take a trade only if the engine's own closed trades of the last `days` days sum to more than 0 R."""
    take = np.zeros(len(r), bool)
    for i in range(len(r)):
        m = (t_out < t_in[i]) & (t_in >= t_in[i] - days * 86400)
        take[i] = m.sum() >= min_trades and r[m].sum() > 0
    return take


if __name__ == "__main__":
    import sys

    folder = sys.argv[1] if len(sys.argv) > 1 else "."
    for sym in ["XAUUSD", "EURUSD", "GBPUSD", "USDJPY", "USDCHF", "AUDUSD"]:
        b = rlib.load_bin(f"{folder}/{sym}_M5.bin")
        for extra in (0, 7):
            y, pts, r, _, _ = run(b, extra, bar_spread=True)
            pf = pts[pts > 0].sum() / -pts[pts < 0].sum()
            print(
                f"{sym} spread+{extra}: {len(r)} trades, {r.mean():+.3f} R/trade, PF {pf:.2f}, "
                f"<=2021 {r[y <= 2021].sum():+.0f} R, 2022-25 {r[(y >= 2022) & (y <= 2025)].sum():+.0f} R, "
                f"2026 {r[y == 2026].sum():+.0f} R"
            )
