"""Research version of ASQ Learn on real exported bars (numba, same operations as the MQL5 code),
extended with trading windows (scalping v2). Window W0 = all day reproduces engine v1."""

import datetime as dt
import math
import struct

import numpy as np
from numba import njit

F = 25
RULES = 12
WARM = 201
LAMBDAS = (0.001, 0.01, 0.1, 1.0)
SWING_K = (3.0, 6.0, 12.0)
CONFIGS = [
    (li, th, md)
    for li in range(4)
    for (th, md) in ((0.0, 1), (0.25, 1), (0.25, 0), (0.5, 1), (0.5, 0), (1.0, 1), (1.0, 0))
]
RULE_NAMES = [
    "MA 10/50",
    "MA 20/100",
    "MA 50/200",
    "MA 20/200",
    "Breakout 20",
    "Breakout 55",
    "Breakout 100",
    "Momentum 10",
    "Momentum 20",
    "Momentum 50",
    "Momentum 100",
    "Momentum 200",
]
# trading windows in SERVER hours [a, b)
WINDOWS = [("all", 0, 24), ("asia", 2, 9), ("london", 9, 15), ("newyork", 15, 21), ("ldn+ny", 9, 21)]


def load_bin(path):
    raw = open(path, "rb").read()
    magic, ver, rec, cnt = struct.unpack_from("<iiii", raw, 0)
    (point,) = struct.unpack_from("<d", raw, 16)
    (digits,) = struct.unpack_from("<i", raw, 24)
    assert magic == 0x52515341 and ver == 1, (magic, ver)
    if rec == 60:
        dtp = np.dtype(
            [
                ("time", "<i8"),
                ("open", "<f8"),
                ("high", "<f8"),
                ("low", "<f8"),
                ("close", "<f8"),
                ("tick_volume", "<i8"),
                ("spread", "<i4"),
                ("real_volume", "<i8"),
            ]
        )
    else:
        dtp = np.dtype(
            {
                "names": ["time", "open", "high", "low", "close", "tick_volume", "spread", "real_volume"],
                "formats": ["<i8", "<f8", "<f8", "<f8", "<f8", "<i8", "<i4", "<i8"],
                "offsets": [0, 8, 16, 24, 32, 40, 48, 56],
                "itemsize": rec,
            }
        )
    a = np.frombuffer(raw, dtype=dtp, count=cnt, offset=28)
    return dict(
        time=a["time"].copy(),
        open=a["open"].copy(),
        high=a["high"].copy(),
        low=a["low"].copy(),
        close=a["close"].copy(),
        spread=a["spread"].astype(np.int64),
        point=point,
        digits=digits,
    )


@njit(cache=True)
def _rmean(x, p):
    n = len(x)
    out = np.zeros(n)
    s = 0.0
    for i in range(n):
        s += x[i]
        if i >= p:
            s -= x[i - p]
        out[i] = s / p if i >= p - 1 else 0.0
    return out


@njit(cache=True)
def _rext(x, p, is_max):
    n = len(x)
    out = np.zeros(n)
    dq = np.zeros(n, np.int64)
    head = 0
    tail = 0
    for i in range(n):
        while tail > head and ((x[dq[tail - 1]] <= x[i]) if is_max else (x[dq[tail - 1]] >= x[i])):
            tail -= 1
        dq[tail] = i
        tail += 1
        while dq[head] <= i - p:
            head += 1
        out[i] = x[dq[head]]
    return out


@njit(cache=True)
def _shift(x):
    out = np.zeros(len(x))
    out[1:] = x[:-1]
    return out


@njit(cache=True)
def _clip(v, a, b):
    return a if v < a else (b if v > b else v)


@njit(cache=True)
def features(o, h, lw, c, t, use_time):
    n = len(c)
    tr = np.empty(n)
    tr[0] = h[0] - lw[0]
    for i in range(1, n):
        tr[i] = max(h[i] - lw[i], max(abs(h[i] - c[i - 1]), abs(lw[i] - c[i - 1])))
    atr14 = _rmean(tr, 14)
    atr100 = _rmean(tr, 100)
    s10 = _rmean(c, 10)
    s20 = _rmean(c, 20)
    s50 = _rmean(c, 50)
    s100 = _rmean(c, 100)
    s200 = _rmean(c, 200)
    gain = np.zeros(n)
    loss = np.zeros(n)
    for i in range(1, n):
        d = c[i] - c[i - 1]
        gain[i] = d if d > 0.0 else 0.0
        loss[i] = -d if d < 0.0 else 0.0
    ag = _rmean(gain, 14)
    al = _rmean(loss, 14)
    hh20 = _rext(h, 20, True)
    ll20 = _rext(lw, 20, False)
    hh100 = _rext(h, 100, True)
    ll100 = _rext(lw, 100, False)
    bh20 = _shift(hh20)
    bl20 = _shift(ll20)
    bh55 = _shift(_rext(h, 55, True))
    bl55 = _shift(_rext(lw, 55, False))
    bh100 = _shift(hh100)
    bl100 = _shift(ll100)
    X = np.zeros((n, 25), np.float32)
    prev = np.zeros(12)
    sig = np.zeros(12)
    sq5 = math.sqrt(5.0)
    sq20 = math.sqrt(20.0)
    sq60 = math.sqrt(60.0)
    for i in range(n):
        for k in range(12):
            sig[k] = 0.0
        if i >= 49:
            sig[0] = 1.0 if s10[i] > s50[i] else (-1.0 if s10[i] < s50[i] else prev[0])
        if i >= 99:
            sig[1] = 1.0 if s20[i] > s100[i] else (-1.0 if s20[i] < s100[i] else prev[1])
        if i >= 199:
            sig[2] = 1.0 if s50[i] > s200[i] else (-1.0 if s50[i] < s200[i] else prev[2])
            sig[3] = 1.0 if s20[i] > s200[i] else (-1.0 if s20[i] < s200[i] else prev[3])
        if i >= 20:
            sig[4] = 1.0 if c[i] > bh20[i] else (-1.0 if c[i] < bl20[i] else prev[4])
        if i >= 55:
            sig[5] = 1.0 if c[i] > bh55[i] else (-1.0 if c[i] < bl55[i] else prev[5])
        if i >= 100:
            sig[6] = 1.0 if c[i] > bh100[i] else (-1.0 if c[i] < bl100[i] else prev[6])
        if i >= 10:
            sig[7] = 1.0 if c[i] > c[i - 10] else (-1.0 if c[i] < c[i - 10] else prev[7])
        if i >= 20:
            sig[8] = 1.0 if c[i] > c[i - 20] else (-1.0 if c[i] < c[i - 20] else prev[8])
        if i >= 50:
            sig[9] = 1.0 if c[i] > c[i - 50] else (-1.0 if c[i] < c[i - 50] else prev[9])
        if i >= 100:
            sig[10] = 1.0 if c[i] > c[i - 100] else (-1.0 if c[i] < c[i - 100] else prev[10])
        if i >= 200:
            sig[11] = 1.0 if c[i] > c[i - 200] else (-1.0 if c[i] < c[i - 200] else prev[11])
        for k in range(12):
            prev[k] = sig[k]
        if i < 201:
            continue
        a100 = atr100[i] if atr100[i] > 0.0 else 1e-12
        a14 = atr14[i] if atr14[i] > 0.0 else 1e-12
        for k in range(12):
            X[i, k] = sig[k]
        X[i, 12] = _clip((c[i] - s20[i]) / a100, -8.0, 8.0)
        X[i, 13] = _clip((c[i] - s50[i]) / a100, -8.0, 8.0)
        X[i, 14] = _clip((c[i] - s200[i]) / a100, -8.0, 8.0)
        X[i, 15] = _clip((c[i] - c[i - 5]) / (a100 * sq5), -6.0, 6.0)
        X[i, 16] = _clip((c[i] - c[i - 20]) / (a100 * sq20), -6.0, 6.0)
        X[i, 17] = _clip((c[i] - c[i - 60]) / (a100 * sq60), -6.0, 6.0)
        den = ag[i] + al[i]
        rsi = 100.0 * ag[i] / den if den > 0.0 else 50.0
        X[i, 18] = (rsi - 50.0) / 50.0
        rng = hh20[i] - ll20[i]
        X[i, 19] = 2.0 * (c[i] - ll20[i]) / rng - 1.0 if rng > 0.0 else 0.0
        rng = hh100[i] - ll100[i]
        X[i, 20] = 2.0 * (c[i] - ll100[i]) / rng - 1.0 if rng > 0.0 else 0.0
        X[i, 21] = _clip(a14 / a100 - 1.0, -1.0, 3.0)
        X[i, 22] = _clip((c[i] - o[i]) / a14, -4.0, 4.0)
        if use_time:
            hr = (t[i] % 86400) / 3600.0
            X[i, 23] = math.sin(2.0 * math.pi * hr / 24.0)
            X[i, 24] = math.cos(2.0 * math.pi * hr / 24.0)
    return X, atr100, atr14


@njit(cache=True)
def swing(c, atr, k, start):
    n = len(c)
    y = np.zeros(n, np.int8)
    av = np.full(n, n, np.int64)
    d = 0
    hi = start
    lo = start
    leg = start
    ext = start
    for i in range(start + 1, n):
        th = k * atr[i]
        ci = c[i]
        if d == 0:
            if ci > c[hi]:
                hi = i
            if ci < c[lo]:
                lo = i
            if th > 0.0 and c[hi] - c[lo] >= th:
                if hi > lo:
                    d = 1
                    leg = lo
                    ext = hi
                else:
                    d = -1
                    leg = hi
                    ext = lo
            continue
        if d == 1:
            if ci >= c[ext]:
                ext = i
            elif c[ext] - ci >= th:
                for j in range(leg, ext):
                    y[j] = 1
                    av[j] = i
                leg = ext
                d = -1
                ext = i
        else:
            if ci <= c[ext]:
                ext = i
            elif ci - c[ext] >= th:
                for j in range(leg, ext):
                    y[j] = -1
                    av[j] = i
                leg = ext
                d = 1
                ext = i
    if d != 0:
        for j in range(leg, ext):
            y[j] = d
    return y, av


@njit(cache=True)
def sim(
    src, s, e, sbuf, bs, thr, mode, col, Xcol, ylab, track, inwin, o, atr, cost, point, prev0, write, out_pos
):
    """src 0 learned (sbuf scores from bs), 1 rule (Xcol), 2 long, 3 labels, 4 track.
    inwin[i] False forces the position flat (trading window). Returns R, pts, trades, wins, last."""
    R = 0.0
    pts = 0.0
    trades = 0
    wins = 0
    tp = 0.0
    p0 = prev0
    for i in range(s, e):
        if src == 0:
            v = sbuf[i - bs]
            if v > thr:
                p = 1
            elif v < -thr:
                p = -1
            else:
                p = p0 if mode == 1 else 0
        elif src == 1:
            p = int(round(Xcol[i]))
        elif src == 2:
            p = 1
        elif src == 3:
            p = int(ylab[i])
        else:
            p = int(track[i])
        if not inwin[i]:
            p = 0
        cc = 0.0
        if p != p0:
            if p0 != 0:
                trades += 1
                if tp > 0.0:
                    wins += 1
            tp = 0.0
            if p != 0:
                cc = cost
        mv = p * (o[i + 2] - o[i + 1]) - cc
        if atr[i] > 0.0:
            R += mv / atr[i]
        pts += mv / point
        tp += mv
        p0 = p
        if write:
            out_pos[i] = p
    if p0 != 0:
        trades += 1
        if tp > 0.0:
            wins += 1
    return R, pts, trades, wins, p0


def year_of(t):
    return dt.datetime.fromtimestamp(int(t), dt.timezone.utc).year


class Stats:
    def __init__(self):
        self.n = 0
        self.sx = np.zeros(F)
        self.sxx = np.zeros((F, F))
        self.sy = 0.0
        self.sxy = np.zeros(F)

    def add(self, Xc, yc):
        if len(yc) == 0:
            return
        Xd = Xc.astype(np.float64)
        self.n += len(yc)
        self.sx += Xd.sum(0)
        self.sxx += Xd.T @ Xd
        self.sy += yc.sum()
        self.sxy += Xd.T @ yc

    def solve(self, lam):
        n = float(self.n)
        mu = self.sx / n
        C = self.sxx / n - np.outer(mu, mu)
        sd = np.sqrt(np.maximum(np.diag(C), 0.0))
        act = sd > 1e-9
        ybar = self.sy / n
        R = np.zeros((F, F))
        sa = np.where(act, sd, 1.0)
        R[np.ix_(act, act)] = (C / np.outer(sa, sa))[np.ix_(act, act)]
        A = R.copy()
        A[np.diag_indices(F)] = np.where(act, np.diag(R) + lam, 1.0)
        rhs = np.where(act, (self.sxy / n - mu * ybar) / sa, 0.0)
        wz = np.linalg.solve(A, rhs)
        w = np.where(act, wz / sa, 0.0)
        b = ybar - float(w @ mu)
        sdv = math.sqrt(max(float(wz @ R @ wz), 0.0))
        return w, b, sdv


def tstat(v):
    m = len(v)
    if m < 2:
        return sum(v)
    mu = sum(v) / m
    sd = math.sqrt(sum((x - mu) ** 2 for x in v) / (m - 1))
    return mu / max(sd, 1e-9) * math.sqrt(m)


def run(
    bars, cost_pts, windows=WINDOWS, holdout=(2026, 1, 1), min_train_years=3, min_folds=2, start_time=None
):
    """Nested yearly walk-forward. Candidates = windows x (84 learned + 12 rules)."""
    t, o, h, lw, c = bars["time"], bars["open"], bars["high"], bars["low"], bars["close"]
    if start_time is not None:
        k0 = int(np.searchsorted(t, start_time))
        t, o, h, lw, c = t[k0:], o[k0:], h[k0:], lw[k0:], c[k0:]
    point = bars["point"]
    n = len(c)
    X, atr, _ = features(o, h, lw, c, t, False)
    cost = cost_pts * point
    hour = (t % 86400) // 3600
    inw = [((hour >= a) & (hour < b)) for (_, a, b) in windows]
    labs = [swing(c, atr, k, WARM) for k in SWING_K]
    end = n - 2
    hold_t = int(dt.datetime(*holdout, tzinfo=dt.timezone.utc).timestamp())
    hold = int(np.searchsorted(t, hold_t))
    hold = min(max(hold, WARM), end)
    years = np.array([year_of(x) for x in t[WARM : end + 1]])
    cuts = (
        [WARM]
        + [WARM + i for i in range(1, len(years)) if years[i] != years[i - 1] or WARM + i == hold]
        + [end]
    )
    cuts = sorted(set(cuts))
    segs = [(cuts[i], cuts[i + 1]) for i in range(len(cuts) - 1) if cuts[i + 1] > cuts[i]]
    nseg = len(segs)
    is_hold = [s >= hold for s, e in segs]
    min_secs = min_train_years * 365.25 * 86400
    is_fold = [(not is_hold[k]) and (t[segs[k][0]] - t[WARM] >= min_secs) for k in range(nseg)]
    nw = len(windows)
    NL = 3 * 28
    NC = nw * (NL + RULES)

    def cand(ci):
        w, r = divmod(ci, NL + RULES)
        return w, r  # r < NL learned (teacher r//28, cfg r%28), else rule r-NL

    def cname(ci):
        w, r = cand(ci)
        if r >= NL:
            return f"{windows[w][0]}:Rule {RULE_NAMES[r - NL]}"
        li, th, md = CONFIGS[r % 28]
        return (
            f"{windows[w][0]}:K{SWING_K[r // 28]:.0f} L{LAMBDAS[li]:g} T{th:.2f} {'hold' if md else 'flat'}"
        )

    # sample orders per (window, teacher)
    orders = {}
    for wi in range(nw):
        for ti, (y, av) in enumerate(labs):
            idx = np.nonzero((y != 0) & (av < n) & inw[wi])[0]
            idx = idx[idx >= WARM]
            idx = idx[np.argsort(av[idx], kind="stable")]
            orders[(wi, ti)] = (idx, av[idx])
    stats = {key: Stats() for key in orders}
    ptr = {key: 0 for key in orders}

    def feed(cut):
        for key, (idx, avs) in orders.items():
            j = int(np.searchsorted(avs, cut, side="left"))
            if j > ptr[key]:
                ch = idx[ptr[key] : j]
                stats[key].add(X[ch], labs[key[1]][0][ch].astype(np.float64))
                ptr[key] = j

    res = np.full((NC, nseg), np.nan)
    dummy = np.zeros(1)
    dummy8 = np.zeros(1, np.int8)
    cols = [np.ascontiguousarray(X[:, k], dtype=np.float64) for k in range(RULES)]
    allw = np.ones(n, np.bool_)
    score_cache = {}
    track_pos = np.zeros(n, np.int8)
    track_cand = [-1] * nseg

    def eval_seg(s, e, write_c=None):
        sols = {}
        for wi in range(nw):
            for ti in range(3):
                st = stats[(wi, ti)]
                if st.n < 1000:
                    continue
                for li, lam in enumerate(LAMBDAS):
                    sols[(wi, ti, li)] = st.solve(lam)
        return sols

    def sim_cand(ci, sols, s, e, write=False):
        wi, r = cand(ci)
        if r >= NL:
            R, pts, trd, wins, last = sim(
                1,
                s,
                e,
                dummy,
                0,
                0.0,
                1,
                0,
                cols[r - NL],
                dummy8,
                dummy8,
                inw[wi],
                o,
                atr,
                cost,
                point,
                0,
                write,
                track_pos,
            )
            return R
        ti, cf = divmod(r, 28)
        li, th, md = CONFIGS[cf]
        key = (wi, ti, li)
        if key not in sols:
            return np.nan
        w, b, sd = sols[key]
        ck = (key, s)
        if ck not in score_cache:
            score_cache.clear() if len(score_cache) > 200 else None
            score_cache[ck] = X[s : score_end[0]].astype(np.float64) @ w + b
        sc = score_cache[ck]
        R, pts, trd, wins, last = sim(
            0,
            s,
            e,
            sc,
            s,
            th * sd,
            md,
            0,
            dummy,
            dummy8,
            dummy8,
            inw[wi],
            o,
            atr,
            cost,
            point,
            0,
            write,
            track_pos,
        )
        return R

    def eval_end(k):
        return max(segs[k][0], segs[k][1] - 2)

    # rules for every segment
    for k, (s, _e) in enumerate(segs):
        for wi in range(nw):
            for rr in range(RULES):
                ci = wi * (NL + RULES) + NL + rr
                res[ci, k] = sim_cand(ci, {}, s, eval_end(k))
    folds = []

    def choose(fold_list):
        if len(fold_list) < min_folds:
            return -1
        sub = res[:, fold_list]
        best, bv = -1, -1e300
        for ci in range(NC):
            v = sub[ci]
            if np.any(np.isnan(v)):
                continue
            cv = tstat(list(v))
            if cv > bv:
                bv, best = cv, ci
        return best

    score_end = [0]
    for k, (s, e) in enumerate(segs):
        if not is_fold[k]:
            continue
        feed(s)
        sols = eval_seg(s, e)
        score_cache.clear()
        score_end[0] = e
        if not sols:
            continue
        for ci in range(NC):
            wi, r = cand(ci)
            if r < NL:
                res[ci, k] = sim_cand(ci, sols, s, eval_end(k))
        pick = choose(folds)
        if pick >= 0:
            sim_cand(pick, sols, s, e, write=True)
            track_cand[k] = pick
        folds.append(k)
    test_pick = -1
    hk = [k for k in range(nseg) if is_hold[k]]
    if hk:
        hs, he = segs[hk[0]][0], segs[hk[-1]][1]
        feed(hs)
        sols = eval_seg(hs, he)
        score_cache.clear()
        score_end[0] = he
        test_pick = choose(folds)
        if test_pick >= 0:
            sim_cand(test_pick, sols, hs, he, write=True)
            for k in hk:
                track_cand[k] = test_pick
    # continuous track
    rows = []
    p = 0
    for k, (s, e) in enumerate(segs):
        R, pts, trd, wins, p = sim(
            4,
            s,
            e,
            dummy,
            0,
            0.0,
            1,
            0,
            dummy,
            dummy8,
            track_pos,
            allw,
            o,
            atr,
            cost,
            point,
            p,
            False,
            track_pos,
        )
        if track_cand[k] >= 0:
            rows.append(
                dict(
                    year=year_of(t[s]),
                    hold=is_hold[k],
                    cand=cname(track_cand[k]),
                    R=R,
                    pts=pts,
                    trades=trd,
                    wins=wins,
                )
            )
    # per-window best-in-hindsight (for diagnosis only, not a result)
    return dict(
        rows=rows,
        res=res,
        folds=folds,
        cname=cname,
        NC=NC,
        test=cname(test_pick) if test_pick >= 0 else "-",
        n=n,
        first=t[0],
        segs=segs,
    )


def summary(out, y0=2001):
    v = [r["R"] for r in out["rows"] if not r["hold"] and r["year"] >= y0]
    hold = [r for r in out["rows"] if r["hold"]]
    tr = [r["trades"] for r in out["rows"] if not r["hold"] and r["year"] >= y0]
    return dict(
        years=len(v),
        sumR=sum(v),
        pos=sum(x > 0 for x in v),
        t=tstat(v) if len(v) > 1 else 0.0,
        trades=(sum(tr) / len(tr)) if tr else 0,
        holdR=sum(r["R"] for r in hold),
        test=out["test"],
    )
