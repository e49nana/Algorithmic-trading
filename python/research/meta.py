"""Meta-labeling on the US-Open range breakout of SafeScalperPro 4.2 (XAUUSD M5).

Primary model (Pro 4.2 defaults): 15-min range from 14:00 GMT, entry on an M5 close that crosses the
range within 240 min, EMA50/EMA200 trend filter, SL 2 ATR(14), TP 3 ATR(14), time exit 96 bars,
one long and one short per session. Server time = US-DST aware GMT+2/+3 (checked on the data).
Secondary model: ridge on 25 direction-adjusted features, trained only on trades closed before the
year it filters; yearly walk-forward with nested choice among take-all and 16 filters."""

import datetime as dt

import numpy as np
import rlib
from numba import njit


def nth_sunday(y, m, nth):
    d = dt.date(y, m, 1)
    d += dt.timedelta(days=(6 - d.weekday()) % 7)
    return d + dt.timedelta(days=7 * (nth - 1))


def last_sunday(y, m):
    d = dt.date(y + (m == 12), (m % 12) + 1, 1) - dt.timedelta(days=1)
    return d - dt.timedelta(days=(d.weekday() + 1) % 7)


_dst_cache = {}


def us_dst_bounds(y):
    if y not in _dst_cache:
        if y >= 2007:
            a, b = nth_sunday(y, 3, 2), nth_sunday(y, 11, 1)
        else:
            a, b = nth_sunday(y, 4, 1), last_sunday(y, 10)
        start = int(dt.datetime(a.year, a.month, a.day, 7, tzinfo=dt.timezone.utc).timestamp())
        end = int(dt.datetime(b.year, b.month, b.day, 6, tzinfo=dt.timezone.utc).timestamp())
        _dst_cache[y] = (start, end)
    return _dst_cache[y]


def server_offset_h(utc_ts):
    y = dt.datetime.fromtimestamp(int(utc_ts), dt.timezone.utc).year
    a, b = us_dst_bounds(y)
    return 3 if a <= utc_ts < b else 2


def ema(x, p):
    out = np.empty(len(x))
    k = 2.0 / (p + 1.0)
    out[0] = x[0]
    for i in range(1, len(x)):
        out[i] = x[i] * k + out[i - 1] * (1.0 - k)
    return out


@njit(cache=True)
def _exit(o, h, lw, j, d, sl, tp, maxbars):
    n = len(o)
    end = min(j + maxbars, n - 1)
    for k in range(j, end):
        if k > j:
            if d == 1 and (o[k] <= sl or o[k] >= tp):
                return o[k], k
            if d == -1 and (o[k] >= sl or o[k] <= tp):
                return o[k], k
        if d == 1:
            if lw[k] <= sl:
                return sl, k
            if h[k] >= tp:
                return tp, k
        else:
            if h[k] >= sl:
                return sl, k
            if lw[k] <= tp:
                return tp, k
    return o[end], end


def events(
    bars,
    cost_pts,
    trend_filter=True,
    start_gmt_min=14 * 60,
    len_min=15,
    window_min=240,
    sl_atr=2.0,
    tp_atr=3.0,
    max_hold=96,
):
    t, o, h, lw, c = bars["time"], bars["open"], bars["high"], bars["low"], bars["close"]
    point = bars["point"]
    n = len(c)
    X, atr100, atr14 = rlib.features(o, h, lw, c, t, False)
    e50, e200 = ema(c, 50), ema(c, 200)
    cost = cost_pts * point
    day0 = int(t[0] // 86400)
    day1 = int(t[-1] // 86400)
    ev = []
    for day in range(day0, day1 + 1):
        s_gmt = day * 86400 + start_gmt_min * 60
        if dt.datetime.fromtimestamp(s_gmt, dt.timezone.utc).weekday() >= 5:
            continue
        s = s_gmt + server_offset_h(s_gmt) * 3600
        i0 = int(np.searchsorted(t, s))
        i1 = int(np.searchsorted(t, s + len_min * 60))
        if i1 <= i0:
            continue
        H = h[i0:i1].max()
        L = lw[i0:i1].min()
        i2 = int(np.searchsorted(t, s + (len_min + window_min) * 60))
        done_l = done_s = False
        for j in range(i1, min(i2, n - 1)):
            if j < 202:
                continue
            c1, c2 = c[j - 1], c[j - 2]
            a = atr14[j - 1]
            if a <= 0:
                continue
            up = c1 > H and c2 <= H
            dn = c1 < L and c2 >= L
            d = 0
            if up and not done_l and (not trend_filter or e50[j - 1] > e200[j - 1]):
                d = 1
                done_l = True
            elif dn and not done_s and (not trend_filter or e50[j - 1] < e200[j - 1]):
                d = -1
                done_s = True
            if d == 0:
                continue
            entry = o[j]
            sl = entry - d * sl_atr * a
            tp = entry + d * tp_atr * a
            px, k = _exit(o, h, lw, j, d, sl, tp, max_hold)
            pnl = d * (px - entry) - cost
            f = X[j - 1].astype(np.float64).copy()
            for q in list(range(0, 21)) + [22]:
                f[q] *= d
            f[23] = min(max((H - L) / a, 0.0), 10.0)
            f[24] = min(max(d * (c1 - (H if d == 1 else L)) / a, 0.0), 5.0)
            ev.append((t[j], j, d, pnl / (sl_atr * a), k + 1, pnl / point, f))
    return ev


def walk_forward(ev, min_train_years=3, min_folds=2):
    years = np.array([dt.datetime.fromtimestamp(int(e[0]), dt.timezone.utc).year for e in ev])
    R = np.array([e[3] for e in ev])
    pts = np.array([e[5] for e in ev])
    jj = np.array([e[1] for e in ev])
    avail = np.array([e[4] for e in ev])
    Fm = np.array([e[6] for e in ev])
    ys = sorted(set(years))
    first = ys[0]
    folds_y = [y for y in ys if y >= first + min_train_years]
    thetas = (-0.5, 0.0, 0.5, 1.0)
    NC = 1 + 4 * len(thetas)
    res = {}
    rows = []
    done = []
    for y in folds_y:
        idx = np.nonzero(years == y)[0]
        start_j = jj[idx[0]]
        tr = np.nonzero(avail <= start_j)[0]  # trades closed before the year starts
        st = rlib.Stats()
        st.add(Fm[tr].astype(np.float32), np.clip(R[tr], -1.5, 2.0))
        take = {0: np.ones(len(idx), bool)}
        if st.n >= 200:
            for li, lam in enumerate(rlib.LAMBDAS):
                w, b, sd = st.solve(lam)
                pred = Fm[idx] @ w + b
                for ti, th in enumerate(thetas):
                    take[1 + li * len(thetas) + ti] = pred > (st.sy / st.n) + th * sd
        for ci in range(NC):
            res[(ci, y)] = float(R[idx][take[ci]].sum()) if ci in take else np.nan
        # nested choice on past years
        pick = -1
        if len(done) >= min_folds:
            best = -1e300
            for ci in range(NC):
                v = [res[(ci, yy)] for yy in done]
                if any(np.isnan(v)):
                    continue
                cv = rlib.tstat(v)
                if cv > best:
                    best, pick = cv, ci
        if pick >= 0:
            m = take[pick]
            rows.append(
                dict(
                    year=y,
                    pick=pick,
                    n=int(m.sum()),
                    of=len(idx),
                    R=float(R[idx][m].sum()),
                    pts=float(pts[idx][m].sum()),
                    wins=int((R[idx][m] > 0).sum()),
                    allR=float(R[idx].sum()),
                    alln=len(idx),
                    allwins=int((R[idx] > 0).sum()),
                )
            )
        done.append(y)
    return rows


def cand_name(ci):
    if ci == 0:
        return "take all"
    li, ti = divmod(ci - 1, 4)
    return f"filter L{rlib.LAMBDAS[li]:g} T{(-0.5, 0.0, 0.5, 1.0)[ti]:+.1f}"
