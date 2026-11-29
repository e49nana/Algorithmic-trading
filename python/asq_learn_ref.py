"""Reference implementation of ASQ Learn in Python.

ASQ Learn is the walk-forward learning engine in ``mql5/Include/AlgoSphere/Learn/``.
This module mirrors that MQL5 code operation by operation: same features, same teacher,
same ridge solver, same walk-forward and the same order of floating-point operations
wherever it matters. Two uses:

* ``tests/test_asq_learn.py`` checks the method itself: no look-ahead, it learns when
  there is something to learn, the choice of a year only depends on the years before it.
* ``python asq_learn_ref.py`` prints the golden values that the MQL5 self-test
  (``mql5/Scripts/AlgoSphere/ASQ_LearnSelfTest.mq5``) must reproduce once compiled.
  The synthetic series come from an integer generator written identically in both
  languages, so both sides start from bit-identical prices.
"""

from __future__ import annotations

import calendar
import datetime as dt
import math
from dataclasses import dataclass, field

import numpy as np

F = 25  # features
RULES = 12  # features 0..11 are rule signals
WARM = 201  # first bar with every feature defined
TEACHERS = 3
LAMBDAS = 4
CONFIGS = 28
LEARNED = 84  # TEACHERS * CONFIGS
CANDS = 96  # LEARNED + RULES

MASK64 = (1 << 64) - 1
OFF62 = 1 << 62
POINT = 0.00001

RULE_NAMES = [
    "MA 10/50", "MA 20/100", "MA 50/200", "MA 20/200", "Breakout 20", "Breakout 55",
    "Breakout 100", "Momentum 10", "Momentum 20", "Momentum 50", "Momentum 100", "Momentum 200",
]  # fmt: skip


def swing_k(t: int) -> float:
    return 3.0 if t == 0 else (6.0 if t == 1 else 12.0)


def lam(li: int) -> float:
    return (0.001, 0.01, 0.1, 1.0)[li]


def decode_config(cfg: int) -> tuple[int, float, int]:
    """Config 0..27 -> (lambda index, threshold in score SD, mode 1 = hold / 0 = flat)."""
    theta, mode = ((0.0, 1), (0.25, 1), (0.25, 0), (0.5, 1), (0.5, 0), (1.0, 1), (1.0, 0))[cfg % 7]
    return cfg // 7, theta, mode


def cand_name(c: int) -> str:
    if c < 0:
        return "-"
    if c >= LEARNED:
        return "Rule " + RULE_NAMES[c - LEARNED]
    li, theta, mode = decode_config(c % CONFIGS)
    return f"Learned K{swing_k(c // CONFIGS):.0f} L{lam(li):g} T{theta:.2f} {'hold' if mode else 'flat'}"


# --------------------------------------------------------------------------- data
class SplitMix64:
    """Same generator as ASQL_TestRng in the MQL5 self-test."""

    def __init__(self, seed: int) -> None:
        self.s = seed & MASK64

    def next(self) -> int:
        self.s = (self.s + 0x9E3779B97F4A7C15) & MASK64
        z = self.s
        z = ((z ^ (z >> 30)) * 0xBF58476D1CE4E5B9) & MASK64
        z = ((z ^ (z >> 27)) * 0x94D049BB133111EB) & MASK64
        return z ^ (z >> 31)

    def gauss(self) -> int:
        """Sum of 12 uniform 20-bit integers, centred: roughly N(0, 2^20)."""
        g = 0
        for _ in range(12):
            g += self.next() >> 44
        return g - 6 * ((1 << 20) - 1)


def asr(x: int, k: int) -> int:
    """Arithmetic shift right that only ever shifts a positive number (same result in MQL5)."""
    return ((x + OFF62) >> k) - (OFF62 >> k)


@dataclass
class Bars:
    time: np.ndarray  # int64 seconds
    open: np.ndarray
    high: np.ndarray
    low: np.ndarray
    close: np.ndarray

    def __len__(self) -> int:
        return len(self.close)

    def slice(self, a: int, b: int) -> Bars:
        return Bars(self.time[a:b], self.open[a:b], self.high[a:b], self.low[a:b], self.close[a:b])


def make_bars(
    seed: int,
    trend: bool,
    start: tuple[int, int, int] = (2006, 1, 2),
    end: tuple[int, int, int] = (2026, 11, 28),
    hours: int = 4,
    vol: int = 50,
    drift_noise: int = 14500,
) -> Bars:
    """Weekday bars of `hours` hours. Prices in integer points (POINT = 1e-5), four sub-steps
    per bar. trend=True adds a persistent drift (AR(1), half-life about 180 bars)."""
    rng = SplitMix64(seed)
    t = calendar.timegm((*start, 0, 0, 0))
    t_end = calendar.timegm((*end, 0, 0, 0))
    p = 1_000_000
    mu = 0
    rows = []
    while t < t_end:
        if (t // 86400 + 3) % 7 < 5:  # Monday = 0
            if trend:
                mu = mu - asr(mu, 8) + asr(rng.gauss() * drift_noise, 20)
            o = hi = lo = p
            for _ in range(4):
                p += asr(rng.gauss() * vol, 20) + asr(mu, 16)
                hi = max(hi, p)
                lo = min(lo, p)
            rows.append((t, o, hi, lo, p))
        t += hours * 3600
    a = np.array(rows, dtype=np.int64)
    return Bars(a[:, 0].copy(), a[:, 1] * POINT, a[:, 2] * POINT, a[:, 3] * POINT, a[:, 4] * POINT)


# --------------------------------------------------------------------------- features
def rolling_mean(x: np.ndarray, p: int) -> np.ndarray:
    out = np.zeros(len(x))
    s = 0.0
    for i in range(len(x)):
        s += x[i]
        if i >= p:
            s -= x[i - p]
        out[i] = s / p if i >= p - 1 else 0.0
    return out


def rolling_extreme(x: np.ndarray, p: int, is_max: bool) -> np.ndarray:
    n = len(x)
    out = np.zeros(n)
    dq = [0] * n
    head = tail = 0
    for i in range(n):
        while tail > head and ((x[dq[tail - 1]] <= x[i]) if is_max else (x[dq[tail - 1]] >= x[i])):
            tail -= 1
        dq[tail] = i
        tail += 1
        while dq[head] <= i - p:
            head += 1
        out[i] = x[dq[head]]
    return out


def shift_one(x: np.ndarray) -> np.ndarray:
    out = np.zeros(len(x))
    out[1:] = x[:-1]
    return out


def clip(v: float, lo: float, hi: float) -> float:
    return lo if v < lo else (hi if v > hi else v)


def build_features(bars: Bars, use_time: bool = False) -> tuple[np.ndarray, np.ndarray]:
    """ASQL_BuildFeatures: X (n x 25, float32) and ATR(100). Rows before WARM are zero."""
    o, h, lo_, c = bars.open, bars.high, bars.low, bars.close
    n = len(c)
    tr = np.empty(n)
    tr[0] = h[0] - lo_[0]
    for i in range(1, n):
        tr[i] = max(h[i] - lo_[i], max(abs(h[i] - c[i - 1]), abs(lo_[i] - c[i - 1])))
    atr14 = rolling_mean(tr, 14)
    atr100 = rolling_mean(tr, 100)
    sma = {p: rolling_mean(c, p) for p in (10, 20, 50, 100, 200)}
    gain = np.zeros(n)
    loss = np.zeros(n)
    for i in range(1, n):
        d = c[i] - c[i - 1]
        gain[i] = d if d > 0.0 else 0.0
        loss[i] = -d if d < 0.0 else 0.0
    ag = rolling_mean(gain, 14)
    al = rolling_mean(loss, 14)
    hh20, ll20 = rolling_extreme(h, 20, True), rolling_extreme(lo_, 20, False)
    hh100, ll100 = rolling_extreme(h, 100, True), rolling_extreme(lo_, 100, False)
    bh = {20: shift_one(hh20), 55: shift_one(rolling_extreme(h, 55, True)), 100: shift_one(hh100)}
    bl = {20: shift_one(ll20), 55: shift_one(rolling_extreme(lo_, 55, False)), 100: shift_one(ll100)}

    X = np.zeros((n, F), dtype=np.float32)
    prev = [0.0] * RULES
    sq = {5: math.sqrt(5.0), 20: math.sqrt(20.0), 60: math.sqrt(60.0)}
    ma_pairs = ((10, 50, 49), (20, 100, 99), (50, 200, 199), (20, 200, 199))
    for i in range(n):
        sig = [0.0] * RULES
        for k, (pf, ps, first) in enumerate(ma_pairs):
            if i >= first:
                f, s = sma[pf][i], sma[ps][i]
                sig[k] = 1.0 if f > s else (-1.0 if f < s else prev[k])
        for k, p in ((4, 20), (5, 55), (6, 100)):
            if i >= p:
                sig[k] = 1.0 if c[i] > bh[p][i] else (-1.0 if c[i] < bl[p][i] else prev[k])
        for k, p in ((7, 10), (8, 20), (9, 50), (10, 100), (11, 200)):
            if i >= p:
                sig[k] = 1.0 if c[i] > c[i - p] else (-1.0 if c[i] < c[i - p] else prev[k])
        prev = sig
        if i < WARM:
            continue
        a100 = atr100[i] if atr100[i] > 0.0 else 1e-12
        a14 = atr14[i] if atr14[i] > 0.0 else 1e-12
        row = list(sig)
        row.append(clip((c[i] - sma[20][i]) / a100, -8.0, 8.0))
        row.append(clip((c[i] - sma[50][i]) / a100, -8.0, 8.0))
        row.append(clip((c[i] - sma[200][i]) / a100, -8.0, 8.0))
        for p in (5, 20, 60):
            row.append(clip((c[i] - c[i - p]) / (a100 * sq[p]), -6.0, 6.0))
        den = ag[i] + al[i]
        rsi = 100.0 * ag[i] / den if den > 0.0 else 50.0
        row.append((rsi - 50.0) / 50.0)
        rng = hh20[i] - ll20[i]
        row.append(2.0 * (c[i] - ll20[i]) / rng - 1.0 if rng > 0.0 else 0.0)
        rng = hh100[i] - ll100[i]
        row.append(2.0 * (c[i] - ll100[i]) / rng - 1.0 if rng > 0.0 else 0.0)
        row.append(clip(a14 / a100 - 1.0, -1.0, 3.0))
        row.append(clip((c[i] - o[i]) / a14, -4.0, 4.0))
        if use_time:
            hr = float(int(bars.time[i]) % 86400) / 3600.0
            row.append(math.sin(2.0 * math.pi * hr / 24.0))
            row.append(math.cos(2.0 * math.pi * hr / 24.0))
        else:
            row.extend((0.0, 0.0))
        X[i] = row
    return X, atr100


# --------------------------------------------------------------------------- teacher
def swing_labels(close: np.ndarray, atr: np.ndarray, k: float, start: int) -> tuple[np.ndarray, np.ndarray]:
    """ASQL_SwingLabels: y[i] in {-1, 0, 1} and avail[i], the bar where y[i] is known (n = never)."""
    n = len(close)
    y = np.zeros(n, dtype=np.int8)
    avail = np.full(n, n, dtype=np.int64)
    if start >= n - 1:
        return y, avail
    d = 0
    hi = lo = leg = ext = start
    for i in range(start + 1, n):
        th = k * atr[i]
        ci = close[i]
        if d == 0:
            if ci > close[hi]:
                hi = i
            if ci < close[lo]:
                lo = i
            if th > 0.0 and close[hi] - close[lo] >= th:
                d, leg, ext = (1, lo, hi) if hi > lo else (-1, hi, lo)
            continue
        if d == 1:
            if ci >= close[ext]:
                ext = i
            elif close[ext] - ci >= th:
                y[leg:ext] = 1
                avail[leg:ext] = i
                leg, d, ext = ext, -1, i
        else:
            if ci <= close[ext]:
                ext = i
            elif ci - close[ext] >= th:
                y[leg:ext] = -1
                avail[leg:ext] = i
                leg, d, ext = ext, 1, i
    if d != 0:
        y[leg:ext] = d
    return y, avail


# --------------------------------------------------------------------------- ridge
def cholesky_solve(A: list[float], rhs: list[float], n: int) -> list[float] | None:
    L = [0.0] * (n * n)
    z = [0.0] * n
    for i in range(n):
        for j in range(i + 1):
            s = A[i * n + j]
            for k in range(j):
                s -= L[i * n + k] * L[j * n + k]
            if i == j:
                L[i * n + i] = math.sqrt(s if s > 1e-12 else 1e-12)
            else:
                L[i * n + j] = s / L[j * n + j]
    for i in range(n):
        s = rhs[i]
        for k in range(i):
            s -= L[i * n + k] * z[k]
        z[i] = s / L[i * n + i]
    x = [0.0] * n
    for i in range(n - 1, -1, -1):
        s = z[i]
        for k in range(i + 1, n):
            s -= L[k * n + i] * x[k]
        x[i] = s / L[i * n + i]
    if not all(math.isfinite(v) for v in x):
        return None
    return x


@dataclass
class Solution:
    ok: bool = False
    w: np.ndarray = field(default_factory=lambda: np.zeros(F))
    bias: float = 0.0
    sd: float = 0.0


class Stats:
    """CASQLearnStats: running sums of x, x x', y, x y."""

    def __init__(self) -> None:
        self.cnt = 0
        self.sx = np.zeros(F)
        self.sxx = np.zeros((F, F))
        self.sy = 0.0
        self.sxy = np.zeros(F)

    def add(self, x32: np.ndarray, y: float) -> None:
        x = x32.astype(np.float64)
        self.cnt += 1
        self.sy += y
        self.sx += x
        self.sxy += x * y
        self.sxx += np.outer(x, x)

    def solve(self, lam_: float) -> Solution:
        sol = Solution()
        if self.cnt < 2:
            return sol
        n = float(self.cnt)
        ybar = self.sy / n
        mu = [self.sx[a] / n for a in range(F)]
        sd = []
        for a in range(F):
            v = self.sxx[a, a] / n - mu[a] * mu[a]
            sd.append(math.sqrt(v if v > 0.0 else 0.0))
        act = [s > 1e-9 for s in sd]
        R = [0.0] * (F * F)
        A = [0.0] * (F * F)
        rhs = [0.0] * F
        for a in range(F):
            for c in range(F):
                lo, hi = (a, c) if a < c else (c, a)
                v = 0.0
                if act[a] and act[c]:
                    v = (self.sxx[lo, hi] / n - mu[a] * mu[c]) / (sd[a] * sd[c])
                R[a * F + c] = v
                A[a * F + c] = v
            A[a * F + a] = (R[a * F + a] + lam_) if act[a] else 1.0
            rhs[a] = (self.sxy[a] / n - mu[a] * ybar) / sd[a] if act[a] else 0.0
        wz = cholesky_solve(A, rhs, F)
        if wz is None:
            return sol
        bias = ybar
        w = np.zeros(F)
        for a in range(F):
            w[a] = wz[a] / sd[a] if act[a] else 0.0
            bias -= w[a] * mu[a]
        var = 0.0
        for a in range(F):
            for c in range(F):
                var += wz[a] * wz[c] * R[a * F + c]
        sol.w, sol.bias = w, bias
        sol.sd = math.sqrt(var if var > 0.0 else 0.0)
        sol.ok = sol.sd > 0.0
        return sol


# --------------------------------------------------------------------------- engine
@dataclass
class Settings:
    spread_pts: float = 10.0
    point: float = POINT
    min_train_years: int = 3
    min_folds: int = 2
    criterion: int = 0  # 0 = t-stat, 1 = sum
    use_time: bool = False
    min_samples: int = 1000


@dataclass
class Perf:
    ok: bool = False
    r: float = 0.0
    pts: float = 0.0
    trades: int = 0
    wins: int = 0


def year_of(t: int) -> int:
    return dt.datetime.fromtimestamp(int(t), dt.timezone.utc).year


class Engine:
    """CASQLearnEngine: anchored yearly walk-forward with nested selection among 96 candidates."""

    def prepare(self, bars: Bars, s: Settings) -> None:
        n = len(bars)
        if n < WARM + 500:
            raise ValueError(f"not enough bars ({n})")
        self.s, self.n = s, n
        self.X, self.atr = build_features(bars, s.use_time)
        self.time, self.open = bars.time, bars.open
        self.y = np.zeros(TEACHERS * n, dtype=np.int8)
        self.av = np.zeros(TEACHERS * n, dtype=np.int64)
        self.order = []
        for t in range(TEACHERS):
            y, av = swing_labels(bars.close, self.atr, swing_k(t), WARM)
            self.y[t * n : (t + 1) * n] = y
            self.av[t * n : (t + 1) * n] = av
            idx = [i for i in range(WARM, n) if y[i] != 0 and av[i] < n]
            idx.sort(key=lambda i, av=av: (av[i], i))  # = counting sort of the MQL5 code
            self.order.append(idx)

    def _feed(self, cut: int) -> None:
        for t in range(TEACHERS):
            idx, off = self.order[t], t * self.n
            while self.ptr[t] < len(idx):
                i = idx[self.ptr[t]]
                if self.av[off + i] >= cut:
                    break
                self.st[t].add(self.X[i], float(self.y[off + i]))
                self.ptr[t] += 1

    def _solve_all(self) -> bool:
        if any(st.cnt < self.s.min_samples for st in self.st):
            return False
        self.sol = [self.st[t].solve(lam(li)) for t in range(TEACHERS) for li in range(LAMBDAS)]
        return True

    def _score_range(self, s: int, e: int) -> None:
        self.bs, self.blen = s, e - s
        self.sbuf = []
        Xr = self.X[s:e].astype(np.float64)
        for q in range(TEACHERS * LAMBDAS):
            sol = self.sol[q]
            v = np.full(e - s, sol.bias)
            if sol.ok:
                for j in range(F):  # same summation order as the MQL5 loop
                    v = v + sol.w[j] * Xr[:, j]
            self.sbuf.append(v)

    def _sim(self, s: int, e: int, src: int, a: int, mode: int, thr: float, write: bool, prev0: int):
        out = Perf(ok=True)
        cost = self.s.spread_pts * self.s.point
        p0, tp = prev0, 0.0
        o, atr, X = self.open, self.atr, self.X
        for i in range(s, e):
            if src == 0:
                v = self.sbuf[a][i - self.bs]
                p = 1 if v > thr else (-1 if v < -thr else (p0 if mode == 1 else 0))
            elif src == 1:
                p = int(round(float(X[i, a])))
            elif src == 2:
                p = 1
            elif src == 3:
                p = int(self.y[a * self.n + i])
            else:
                p = int(self.track_pos[i])
            c = 0.0
            if p != p0:
                if p0 != 0:
                    out.trades += 1
                    if tp > 0.0:
                        out.wins += 1
                tp = 0.0
                if p != 0:
                    c = cost
            mv = p * (o[i + 2] - o[i + 1]) - c
            if atr[i] > 0.0:
                out.r += mv / atr[i]
            out.pts += mv / self.s.point
            tp += mv
            p0 = p
            if write:
                self.track_pos[i] = p
        if p0 != 0:
            out.trades += 1
            if tp > 0.0:
                out.wins += 1
        return out, p0

    def _sim_cand(self, c: int, s: int, e: int, write: bool) -> Perf:
        if c >= LEARNED:
            return self._sim(s, e, 1, c - LEARNED, 1, 0.0, write, 0)[0]
        li, theta, mode = decode_config(c % CONFIGS)
        q = (c // CONFIGS) * LAMBDAS + li
        if not self.sol[q].ok:
            return Perf()
        return self._sim(s, e, 0, q, mode, theta * self.sol[q].sd, write, 0)[0]

    def _eval_end(self, k: int) -> int:
        return max(self.seg_s[k], self.seg_e[k] - 2)

    def _crit(self, v: list[float]) -> float:
        m = len(v)
        if m <= 0:
            return -math.inf
        total = 0.0
        for x in v:
            total += x
        if self.s.criterion == 1 or m < 2:
            return total
        mean = total / m
        ss = 0.0
        for x in v:
            ss += (x - mean) * (x - mean)
        return mean / max(math.sqrt(ss / (m - 1)), 1e-9) * math.sqrt(m)

    def _choose(self, with_hold: bool) -> int:
        if len(self.folds) < self.s.min_folds:
            return -1
        best, bv = -1, -math.inf
        for c in range(CANDS):
            v = []
            ok = True
            for k in self.folds:
                p = self.res[c][k]
                if not p.ok:
                    ok = False
                    break
                v.append(p.r)
            if not ok:
                continue
            if with_hold and self.has_hold:
                if not self.hres[c].ok:
                    continue
                v.append(self.hres[c].r)
            cv = self._crit(v)
            if cv > bv:
                bv, best = cv, c
        return best

    def _best_rule_before(self, s: int) -> int:
        best, bv = 0, -math.inf
        for r in range(RULES):
            v = 0.0
            for k in range(self.nseg):
                if self.seg_e[k] <= s:
                    v += self.res[LEARNED + r][k].r
            if v > bv:
                bv, best = v, r
        return best

    def run(self, holdout_start: int) -> None:
        n = self.n
        self.end = n - 2
        self.hold = self.end
        for i in range(WARM, self.end):
            if self.time[i] >= holdout_start:
                self.hold = i
                break
        self.seg_s, self.seg_e = [], []
        s0 = WARM
        for i in range(WARM + 1, self.end + 1):
            if i == self.end or i == self.hold or year_of(self.time[i]) != year_of(self.time[i - 1]):
                self.seg_s.append(s0)
                self.seg_e.append(i)
                s0 = i
        self.nseg = nseg = len(self.seg_s)
        min_secs = self.s.min_train_years * 365.25 * 86400.0
        self.seg_hold = [self.seg_s[k] >= self.hold for k in range(nseg)]
        self.seg_fold = [
            not self.seg_hold[k] and float(self.time[self.seg_s[k]] - self.time[WARM]) >= min_secs
            for k in range(nseg)
        ]
        self.res = [[Perf() for _ in range(nseg)] for _ in range(CANDS)]
        self.hres = [Perf() for _ in range(CANDS)]
        self.bh, self.mx, self.track = [None] * nseg, [None] * nseg, [Perf() for _ in range(nseg)]
        self.track_cand, self.rule_pick = [-1] * nseg, [-1] * nseg
        self.track_pos = np.zeros(n, dtype=np.int8)
        self.folds = []
        self.has_hold = False
        self.test_cand = self.live_cand = -1
        self.test_sol = self.live_sol = None

        for k in range(nseg):
            s, e = self.seg_s[k], self.seg_e[k]
            # evidence stops 2 bars before the segment end (see EvalEnd in the MQL5 engine)
            for r in range(RULES):
                self.res[LEARNED + r][k] = self._sim(s, self._eval_end(k), 1, r, 1, 0.0, False, 0)[0]
            self.bh[k] = self._sim(s, e, 2, 0, 1, 0.0, False, 0)[0]
            self.mx[k] = self._sim(s, e, 3, 1, 1, 0.0, False, 0)[0]

        self.st = [Stats() for _ in range(TEACHERS)]
        self.ptr = [0] * TEACHERS
        for k in range(nseg):
            if not self.seg_fold[k]:
                continue
            s, e = self.seg_s[k], self.seg_e[k]
            self._feed(s)
            if not self._solve_all():
                continue
            self._score_range(s, e)
            for c in range(LEARNED):
                self.res[c][k] = self._sim_cand(c, s, self._eval_end(k), False)
            self.rule_pick[k] = self._best_rule_before(s)
            pick = self._choose(False)
            if pick >= 0:
                self._sim_cand(pick, s, e, True)
                self.track_cand[k] = pick
            self.folds.append(k)

        if self.hold < self.end:
            self._feed(self.hold)
            if self._solve_all():
                self._score_range(self.hold, self.end)
                for c in range(CANDS):
                    self.hres[c] = self._sim_cand(c, self.hold, self.end, False)
                self.has_hold = True
                pick = self._choose(False)
                if pick >= 0:
                    self._sim_cand(pick, self.hold, self.end, True)
                    self.test_cand = pick
                    self.test_sol = list(self.sol)
            rp = self._best_rule_before(self.hold)
            for k in range(nseg):
                if self.seg_hold[k]:
                    self.rule_pick[k] = rp
                    self.track_cand[k] = self.test_cand

        self._feed(n)
        if self._solve_all():
            self.live_cand = self._choose(True)
            self.live_sol = list(self.sol)

        prev = 0
        for k in range(nseg):
            self.track[k], prev = self._sim(self.seg_s[k], self.seg_e[k], 4, 0, 1, 0.0, False, prev)

    # ---- summaries used by the tests and the golden values
    def oos_rows(self) -> list[tuple[int, bool, int, float]]:
        """(year, is_holdout, chosen candidate, engine R) for every traded segment."""
        return [
            (year_of(self.time[self.seg_s[k]]), self.seg_hold[k], self.track_cand[k], self.track[k].r)
            for k in range(self.nseg)
            if self.track_cand[k] >= 0
        ]

    def oos_tstat(self) -> tuple[int, int, float]:
        """(years, positive years, t-stat) of the engine over the walk-forward years."""
        v = [r for (_, hold, _, r) in self.oos_rows() if not hold]
        m = len(v)
        if m < 2:
            return m, sum(x > 0 for x in v), 0.0
        mean = sum(v) / m
        sd = math.sqrt(sum((x - mean) ** 2 for x in v) / (m - 1))
        return m, sum(x > 0 for x in v), mean / max(sd, 1e-9) * math.sqrt(m)


def run_engine(
    bars: Bars, holdout: tuple[int, int, int] = (2026, 1, 1), settings: Settings | None = None
) -> Engine:
    eng = Engine()
    eng.prepare(bars, settings or Settings())
    eng.run(calendar.timegm((*holdout, 0, 0, 0)))
    return eng


# --------------------------------------------------------------------------- golden values
GOLDEN_SEED = 20261129


def golden() -> dict:
    """Values the MQL5 self-test must reproduce (trend series, seed GOLDEN_SEED)."""
    bars = make_bars(GOLDEN_SEED, trend=True)
    eng = run_engine(bars)
    rows = eng.oos_rows()
    return {
        "bars": len(bars),
        "close_last": float(bars.close[-1]),
        "years": [r[0] for r in rows],
        "cands": [r[2] for r in rows],
        "r": [r[3] for r in rows],
        "test_cand": eng.test_cand,
        "live_cand": eng.live_cand,
    }


if __name__ == "__main__":
    g = golden()
    print(f"bars={g['bars']} close_last={g['close_last']:.5f} test={g['test_cand']} live={g['live_cand']}")
    for y, c, r in zip(g["years"], g["cands"], g["r"], strict=True):
        print(f"{y}  {c:3d}  {r:+.10f}  {cand_name(c)}")
