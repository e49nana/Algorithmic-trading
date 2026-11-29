"""Tests for ASQ Learn through its Python reference (python/asq_learn_ref.py).

They check the method, not only the code: nothing is computed with the future, the engine
finds an edge only where one exists, and the choice made for a year depends on the years
before it alone. The last test keeps the golden values of the MQL5 self-test in sync.
"""

import calendar
import re
from pathlib import Path

import numpy as np
import pytest

import asq_learn_ref as al

REPO = Path(__file__).resolve().parents[2]
SELF_TEST = REPO / "mql5" / "Scripts" / "AlgoSphere" / "ASQ_LearnSelfTest.mq5"


def ts(y: int, m: int = 1, d: int = 1) -> int:
    return calendar.timegm((y, m, d, 0, 0, 0))


def splice(base: al.Bars, other: al.Bars, k: int) -> al.Bars:
    """Bars 0..k from `base`, the rest from `other` shifted to continue from base's close."""
    shift = base.close[k] - other.close[k]

    def mix(a: np.ndarray, b: np.ndarray, add: float) -> np.ndarray:
        out = a.copy()
        out[k + 1 :] = b[k + 1 :] + add
        return out

    return al.Bars(base.time.copy(), mix(base.open, other.open, shift), mix(base.high, other.high, shift),
                   mix(base.low, other.low, shift), mix(base.close, other.close, shift))  # fmt: skip


@pytest.fixture(scope="module")
def trend_bars() -> al.Bars:
    return al.make_bars(al.GOLDEN_SEED, trend=True)


@pytest.fixture(scope="module")
def trend_engine(trend_bars) -> al.Engine:
    return al.run_engine(trend_bars)


# --- generator --------------------------------------------------------------


def test_splitmix64_matches_the_reference_algorithm():
    rng = al.SplitMix64(0)
    assert rng.next() == 0xE220A8397B1DCDAF
    assert rng.next() == 0x6E789E6AA1B965F4


def test_generator_is_deterministic_and_seed_dependent():
    a = al.make_bars(7, trend=False, end=(2008, 1, 1))
    b = al.make_bars(7, trend=False, end=(2008, 1, 1))
    c = al.make_bars(8, trend=False, end=(2008, 1, 1))
    assert np.array_equal(a.close, b.close) and np.array_equal(a.time, b.time)
    assert not np.array_equal(a.close, c.close)
    assert np.all(a.high >= np.maximum(a.open, a.close)) and np.all(a.low <= np.minimum(a.open, a.close))
    assert np.all((a.time // 86400 + 3) % 7 < 5)  # weekdays only


# --- no look-ahead ----------------------------------------------------------


def test_features_do_not_use_future_bars():
    base = al.make_bars(1, trend=False, end=(2009, 1, 1))
    k = 4000
    changed = splice(base, al.make_bars(99, trend=True, end=(2009, 1, 1)), k)
    xa, _ = al.build_features(base)
    xb, _ = al.build_features(changed)
    assert np.array_equal(xa[: k + 1], xb[: k + 1])
    assert not np.array_equal(xa[k + 1 :], xb[k + 1 :])


def test_features_have_finite_memory():
    """An EA reading 3,000 bars computes exactly the full-history features."""
    bars = al.make_bars(2, trend=True, end=(2010, 1, 1))
    full, _ = al.build_features(bars)
    n = len(bars)
    for end in (5000, n):
        win, _ = al.build_features(bars.slice(end - 3000, end))
        assert np.array_equal(win[-100:], full[end - 100 : end])


def test_labels_are_known_only_after_their_confirmation_bar():
    bars = al.make_bars(3, trend=True, end=(2010, 1, 1))
    _, atr = al.build_features(bars)
    y, avail = al.swing_labels(bars.close, atr, 6.0, al.WARM)
    labelled = np.nonzero((y != 0) & (avail < len(bars)))[0]
    assert len(labelled) > 1000
    assert np.all(avail[labelled] > labelled)
    k = 6000  # cut the history at bar k: every label known by then must stay the same
    yk, ak = al.swing_labels(bars.close[: k + 1], atr[: k + 1], 6.0, al.WARM)
    known = labelled[avail[labelled] <= k]
    assert len(known) > 500
    assert np.array_equal(y[known], yk[known]) and np.array_equal(avail[known], ak[known])


# --- ridge ------------------------------------------------------------------


def test_ridge_from_running_sums_matches_a_direct_solution():
    rng = np.random.default_rng(5)
    X = rng.normal(size=(3000, al.F)).astype(np.float32)
    X[:, 3] = 0.0  # a constant feature must get a zero weight
    w_true = rng.normal(size=al.F)
    y = X.astype(np.float64) @ w_true + 0.5 + rng.normal(scale=0.1, size=3000)
    st = al.Stats()
    for i in range(len(y)):
        st.add(X[i], y[i])
    for lam in (0.001, 1.0):
        sol = st.solve(lam)
        Xd = X.astype(np.float64)
        mu, sd = Xd.mean(axis=0), Xd.std(axis=0)
        act = sd > 1e-9
        Z = (Xd[:, act] - mu[act]) / sd[act]
        wz = np.linalg.solve(Z.T @ Z / len(y) + lam * np.eye(act.sum()), Z.T @ (y - y.mean()) / len(y))
        w = np.zeros(al.F)
        w[act] = wz / sd[act]
        assert np.allclose(sol.w, w, rtol=1e-8, atol=1e-10)
        assert sol.bias == pytest.approx(y.mean() - w @ mu, rel=1e-8)
        assert sol.w[3] == 0.0


# --- walk-forward -----------------------------------------------------------


@pytest.mark.parametrize("seed", [11, 12, 13])
def test_no_edge_on_a_random_walk(seed):
    """If the engine read the future, it would find an edge on a series that has none."""
    eng = al.run_engine(al.make_bars(seed, trend=False, end=(2021, 1, 1)), holdout=(2020, 1, 1))
    years, _, t = eng.oos_tstat()
    assert years >= 8
    assert t < 2.0


def test_learns_persistent_trends(trend_engine):
    years, positive, t = trend_engine.oos_tstat()
    assert years >= 12
    assert positive >= 2 * years / 3
    assert t > 2.0


def test_choice_of_a_year_uses_only_the_years_before_it(trend_bars, trend_engine):
    """Rewrite every bar from 2018 on: the choices up to 2018 included must not move."""
    k = int(np.searchsorted(trend_bars.time, ts(2018))) - 1
    changed = splice(trend_bars, al.make_bars(4242, trend=True), k)
    other = al.run_engine(changed)

    def chosen(eng):
        return {y: c for (y, _, c, _) in eng.oos_rows() if y <= 2018}

    assert chosen(other) == chosen(trend_engine)
    assert len(chosen(trend_engine)) >= 6
    seg2018 = next(
        i for i in range(trend_engine.nseg) if al.year_of(trend_engine.time[trend_engine.seg_s[i]]) == 2018
    )
    for c in range(al.CANDS):
        for k_ in range(seg2018):
            assert other.res[c][k_].r == trend_engine.res[c][k_].r


def test_holdout_never_reaches_the_test_model(trend_bars, trend_engine):
    k = int(np.searchsorted(trend_bars.time, ts(2026))) - 1
    other = al.run_engine(splice(trend_bars, al.make_bars(77, trend=False), k))
    assert other.test_cand == trend_engine.test_cand >= 0
    for a, b in zip(other.test_sol, trend_engine.test_sol, strict=True):
        assert np.array_equal(a.w, b.w) and a.bias == b.bias and a.sd == b.sd
    assert [r[2] for r in other.oos_rows()] == [r[2] for r in trend_engine.oos_rows()]


# --- MQL5 self-test sync ----------------------------------------------------


def _mql5_array(text: str, name: str) -> list[float]:
    m = re.search(name + r"\[\]\s*=\s*\{([^}]*)\}", text)
    assert m, f"{name} not found in {SELF_TEST.name}"
    return [float(v) for v in m.group(1).replace("\n", " ").split(",") if v.strip()]


def _mql5_define(text: str, name: str) -> float:
    m = re.search(r"#define\s+" + name + r"\s+\(?(-?[\d.]+)\)?", text)
    assert m, f"{name} not found in {SELF_TEST.name}"
    return float(m.group(1))


def test_mql5_self_test_carries_the_current_golden_values(trend_bars, trend_engine):
    text = SELF_TEST.read_text(encoding="utf-8")
    rows = trend_engine.oos_rows()
    assert _mql5_define(text, "GOLD_BARS") == len(trend_bars)
    assert _mql5_define(text, "GOLD_TEST_CAND") == trend_engine.test_cand
    assert _mql5_define(text, "GOLD_LIVE_CAND") == trend_engine.live_cand
    assert _mql5_array(text, "GOLD_YEARS") == [r[0] for r in rows]
    assert _mql5_array(text, "GOLD_CANDS") == [r[2] for r in rows]
    assert _mql5_array(text, "GOLD_R") == pytest.approx([r[3] for r in rows], rel=1e-9, abs=1e-9)
    assert _mql5_define(text, "GOLD_CLOSE_LAST") == pytest.approx(float(trend_bars.close[-1]), abs=1e-9)
