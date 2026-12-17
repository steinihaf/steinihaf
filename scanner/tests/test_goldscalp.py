import numpy as np
import pandas as pd
import pytest

from goldscalp import bars as B
from goldscalp import config as C
from goldscalp import events as E
from goldscalp import levels as L
from goldscalp.srtrend import SR_PARAMS, TREND_PARAMS, ZigZag, sr_lines, trend_pair


def synth_m1(days=12, seed=0, start="2025-03-03"):
    """Random-walk one-minute bars on the server clock, weekdays 01:00-23:59."""
    rng = np.random.default_rng(seed)
    stamps = []
    for d in pd.bdate_range(start, periods=days):
        stamps.append(pd.date_range(d + pd.Timedelta(hours=1), d + pd.Timedelta(hours=23, minutes=59), freq="1min"))
    idx = stamps[0].append(stamps[1:])
    c = 3000 + np.cumsum(rng.normal(0, 0.8, len(idx)))
    o = np.concatenate(([c[0]], c[:-1]))
    h = np.maximum(o, c) + rng.exponential(0.3, len(idx))
    l = np.minimum(o, c) - rng.exponential(0.3, len(idx))
    ns = idx.values.astype("datetime64[ns]").astype(np.int64)
    return B.M1(ns, ns.copy(), o, np.round(h, 2), np.round(l, 2), c)


def cut(m1, n):
    return B.M1(m1.time[:n], m1.utc[:n], m1.o[:n], m1.h[:n], m1.l[:n], m1.c[:n])


def test_server_clock_and_market_hours():
    utc = pd.DatetimeIndex(["2026-01-15 22:00", "2026-07-15 21:00", "2026-07-17 20:59", "2026-07-17 21:30",
                            "2026-07-19 22:30", "2026-07-15 21:30"])
    s = B.to_server_time(utc)
    assert str(s[0]) == "2026-01-16 00:00:00"      # winter: 17:00 New York is server midnight
    assert str(s[1]) == "2026-07-16 00:00:00"      # summer too
    open_ = B.market_open(s)
    # daily break, daily break, Friday 16:59 NY (open), Friday 17:30 NY (weekend),
    # Sunday 18:30 NY (the week has opened), Wednesday 17:30 NY (daily break)
    assert open_.tolist() == [False, False, True, False, True, False]
    assert not B.market_open(B.to_server_time(pd.DatetimeIndex(["2026-07-18 15:00"])))[0]   # Saturday


def test_tf_keys():
    s = pd.DatetimeIndex(["2026-12-02 13:47", "2026-12-04 23:59", "2026-12-07 01:00"])
    as_ts = lambda tf: [str(pd.Timestamp(k)) for k in B.tf_keys(s, tf)]
    assert as_ts("M15")[0] == "2026-12-02 13:45:00" and as_ts("H4")[0] == "2026-12-02 12:00:00"
    assert as_ts("D1")[1] == "2026-12-04 00:00:00"
    assert as_ts("W1") == ["2026-11-29 00:00:00", "2026-11-29 00:00:00", "2026-12-06 00:00:00"]   # Sunday starts
    assert as_ts("MN1")[0] == "2026-12-01 00:00:00"


def brute_force(m1, tf):
    """Recompute the indicator from scratch at EVERY one-minute bar (no change detection)."""
    keys = B.tf_keys(m1.index, tf)
    zz = ZigZag()
    states, last, dn, up = [], None, None, None
    for j in range(len(m1)):
        k = keys[:j + 1]
        starts = np.flatnonzero(np.concatenate(([True], k[1:] != k[:-1])))
        hi = np.maximum.reduceat(m1.h[:j + 1], starts)[::-1].copy()
        lo = np.minimum.reduceat(m1.l[:j + 1], starts)[::-1].copy()
        t = k[starts][::-1]
        z = zz.run(hi, lo, SR_PARAMS[0], SR_PARAMS[1] * B.POINT, SR_PARAMS[2])
        sr = tuple((int(t[s]), p) for s, p in sr_lines(z, 8))
        z = zz.run(hi, lo, TREND_PARAMS[0], TREND_PARAMS[1] * B.POINT, TREND_PARAMS[2])
        d, u = trend_pair(z)
        if d is not None:
            dn = (int(t[d[0][0]]), d[0][1], int(t[d[1][0]]), d[1][1])
        if u is not None:
            up = (int(t[u[0][0]]), u[0][1], int(t[u[1][0]]), u[1][1])
        state = (sr, dn, up)
        if state != last:
            states.append((j + 1, state))
            last = state
    return states


@pytest.mark.parametrize("tf", ["M15", "H1"])
def test_replay_equals_recomputing_at_every_bar(tf):
    m1 = synth_m1(days=3, seed=3)
    snap = L.replay_tf(m1, tf)
    got = [(vf, (sr, dn, up)) for vf, sr, dn, up in zip(snap.valid_from, snap.sr, snap.dn, snap.up)]
    assert got == brute_force(m1, tf)
    assert len(got) >= 3


def test_replay_never_sees_the_future():
    m1 = synth_m1(days=8, seed=5)
    full = L.replay_tf(m1, "M15")
    n = len(m1) // 2
    part = L.replay_tf(cut(m1, n), "M15")
    k = sum(v <= n for v in full.valid_from)
    assert k > 10
    assert full.valid_from[:k] == part.valid_from
    assert full.sr[:k] == part.sr and full.dn[:k] == part.dn and full.up[:k] == part.up


def perturbed(m1, n, seed=99):
    """The same bars up to index n-1, different ones from n on."""
    rng = np.random.default_rng(seed)
    k = len(m1) - n
    c = m1.c.copy(); o = m1.o.copy(); h = m1.h.copy(); l = m1.l.copy()
    c[n:] = m1.c[n - 1] + np.cumsum(rng.normal(0, 2.5, k))
    o[n:] = np.concatenate(([m1.c[n - 1]], c[n:-1]))
    h[n:] = np.maximum(o[n:], c[n:]) + rng.exponential(1.0, k)
    l[n:] = np.minimum(o[n:], c[n:]) - rng.exponential(1.0, k)
    return B.M1(m1.time, m1.utc, o, np.round(h, 2), np.round(l, 2), c)


@pytest.mark.parametrize("n", [2611, 3977, 5003])        # cuts inside M15, H1 and H4 bars
def test_changing_the_future_changes_nothing_before_it(n):
    """Lines, touches and their classification up to bar n-1 must not depend on bars >= n."""
    m1 = synth_m1(days=6, seed=11)
    other = perturbed(m1, n)
    tfs = ["M5", "M15", "H1", "H4"]
    a = {tf: L.replay_tf(m1, tf, do_sr=tf != "M5") for tf in tfs}
    b = {tf: L.replay_tf(other, tf, do_sr=tf != "M5") for tf in tfs}
    for tf in tfs:
        k = sum(v <= n for v in a[tf].valid_from)
        assert a[tf].valid_from[:k] == b[tf].valid_from[:k]
        assert a[tf].sr[:k] == b[tf].sr[:k] and a[tf].dn[:k] == b[tf].dn[:k] and a[tf].up[:k] == b[tf].up[:k]
    da, db = E.Detector(m1), E.Detector(other)
    ea, eb = da.run(a), db.run(b)
    cols = ["t", "side", "price", "zone", "tf", "kind", "rank", "level_time", "n_lines"]
    pa, pb = ea[ea.t < n][cols].reset_index(drop=True), eb[eb.t < n][cols].reset_index(drop=True)
    assert len(pa) > 20
    pd.testing.assert_frame_equal(pa, pb)
    # the bounce / break decision is made at the touch bar's close: it must agree too
    sa, sb = E.simulate(ea, da), E.simulate(eb, db)
    early = n - C.MAX_HOLD_MINUTES - 10                      # trades that were over before the change
    ra, rb = sa[sa.t < early].reset_index(drop=True), sb[sb.t < early].reset_index(drop=True)
    pd.testing.assert_frame_equal(ra[["t", "setup", "dir", "risk", "r", "exit", "held"]],
                                  rb[["t", "setup", "dir", "risk", "r", "exit", "held"]])


def test_forming_bar_must_use_its_running_extremes(monkeypatch):
    """A replay that gave the forming bar its FINAL high and low would be caught."""
    m1 = synth_m1(days=4, seed=13)
    honest = L.replay_tf(m1, "H1")
    real_running = B.running_extremes

    def cheating(bar_id, high, low):                          # every row sees the finished bar
        hi = pd.Series(high).groupby(bar_id).transform("max").to_numpy()
        lo = pd.Series(low).groupby(bar_id).transform("min").to_numpy()
        return hi, lo
    monkeypatch.setattr(B, "running_extremes", cheating)
    cheat = L.replay_tf(m1, "H1")
    monkeypatch.setattr(B, "running_extremes", real_running)
    assert (honest.valid_from, honest.sr) != (cheat.valid_from, cheat.sr)


def test_first_sample_day_is_not_taken_from_the_daily_file(tmp_path):
    days = pd.bdate_range("2025-01-01", "2025-03-10")
    daily = pd.DataFrame({"time": days, "open": 3000.0, "high": 3010.0, "low": 2990.0, "close": 3000.0})
    daily.loc[daily.time == "2025-03-10", ["high", "low"]] = [9999.0, 1.0]     # the sample's own first day
    f = tmp_path / "d1.csv"
    daily.to_csv(f, index=False)
    first_bar = pd.Timestamp("2025-03-10 05:32").value
    hist = B.load_daily_history(f, first_bar)
    assert pd.Timestamp(hist["time"].iloc[-1]) == pd.Timestamp("2025-03-07")
    assert hist["high"].max() == 3010.0


def test_clustered_mean_and_t_describe_the_same_number():
    from goldscalp import study as S
    df = pd.DataFrame({"date": ["a"] * 9 + ["b"], "x": [1.0] * 9 + [-9.0]})
    n, mean, t = S.clustered(df, "x")
    assert n == 10 and mean == 0.0 and t == 0.0              # pooled mean 0: its t is 0, not +/-something
    df = pd.DataFrame({"date": list("aabbccdd"), "x": [1, 1, 2, 2, 1, 1, 2, 2.0]})
    n, mean, t = S.clustered(df, "x")
    assert mean == 1.5 and t == pytest.approx(1.5 / (np.sqrt(4 / 3 * 4 * 1.0) / 8))


def test_quality_flags_a_momentum_feed():
    from goldscalp import quality as Q
    clean = synth_m1(days=25, seed=21)
    assert Q.monthly(clean)["autocorr"].abs().max() < 0.05
    rng = np.random.default_rng(3)
    step = rng.normal(0, 0.8, len(clean))
    smooth = np.convolve(step, [0.6, 0.4], mode="same")       # each move bleeds into the next
    c = 3000 + np.cumsum(smooth)
    o = np.concatenate(([c[0]], c[:-1]))
    bad = B.M1(clean.time, clean.utc, o, np.maximum(o, c), np.minimum(o, c), c)
    table = Q.monthly(bad)
    assert table["autocorr"].min() > 0.2 and "do not look like a clean series" in Q.verdict(table)


def test_daily_history_feeds_the_higher_timeframes():
    m1 = synth_m1(days=6, seed=7, start="2025-03-10")
    days = pd.bdate_range(end="2025-03-07", periods=400)
    rng = np.random.default_rng(1)
    px = 3000 + np.cumsum(rng.normal(0, 15, len(days)))
    hist = pd.DataFrame({"time": days.values.astype("datetime64[ns]").astype(np.int64), "high": px + 10, "low": px - 10})
    d1 = L.replay_tf(m1, "D1", hist)
    assert len(d1.sr[0]) == 8                        # enough history for all eight lines
    assert all(t < m1.time[0] for t, _ in d1.sr[0])  # and they come from before the sample
    assert L.replay_tf(m1, "D1").sr[0] == ()          # without history there is nothing to draw


def flat_m1(prices):
    """Bars with no wicks whose closes follow `prices` (one per minute)."""
    c = np.asarray(prices, float)
    o = np.concatenate(([c[0]], c[:-1]))
    idx = pd.date_range("2025-03-03 01:00", periods=len(c), freq="1min")
    ns = idx.values.astype("datetime64[ns]").astype(np.int64)
    return B.M1(ns, ns.copy(), o, np.maximum(o, c), np.minimum(o, c), c)


def one_line(m1, price, valid_from=0):
    s = L.TFSnapshots("H1")
    s.valid_from, s.sr, s.dn, s.up = [valid_from], [((int(m1.time[0]) - 10**12, price),)], [None], [None]
    return {"H1": s}


def wiggle(n, base, amp=0.5):
    return base + amp * np.sin(np.arange(n))


def test_touch_bounce_and_break_are_detected_and_simulated():
    # 100 quiet bars near 3010, a dip that touches 3000 and closes back above it, then a rally
    pre = wiggle(100, 3010)
    path = np.concatenate((pre, [3006, 3003, 3000.6], 3000.6 + np.arange(1, 40) * 0.5))
    m1 = flat_m1(path)
    m1.l[102] = 2999.8                               # the touch bar's wick pierces the line
    det = E.Detector(m1)
    ev = det.run(one_line(m1, 3000.0))
    assert len(ev) == 1 and ev.t[0] == 102 and ev.side[0] == 1
    res = E.simulate(ev, det, cost=0.2, mode="close")
    assert res.setup[0] == 1 and res["dir"][0] == 1 and res.exit[0] == 1      # bounce, long, target
    a = det.atr[102]
    risk = max(3000.6 - (2999.8 - C.STOP_BUFFER_ATR * a), C.MIN_RISK_ATR * a)
    assert res.risk[0] == pytest.approx(risk)
    exit_i = 102 + res.held[0]
    assert m1.c[exit_i] >= 3000.6 + C.REWARD_RISK * risk > m1.c[exit_i - 1]   # first close past the target
    assert res.r[0] == pytest.approx((m1.c[exit_i] - 3000.6 - 0.2) / risk)

    # the same approach, but the bar closes well below the line and keeps falling: a break, short
    path = np.concatenate((pre, [3006, 3003, 2998.0], 2998.0 - np.arange(1, 40) * 0.5))
    m1 = flat_m1(path)
    det = E.Detector(m1)
    res = E.simulate(det.run(one_line(m1, 3000.0)), det, cost=0.2, mode="close")
    assert len(res) == 1 and res.setup[0] == 2 and res["dir"][0] == -1 and res.exit[0] == 1 and res.r[0] > 1.0


def test_no_touch_when_price_was_already_at_the_line():
    path = np.concatenate((wiggle(100, 3000.2, 0.3), [3000.1, 3000.0, 3000.3]))
    m1 = flat_m1(path)
    assert len(E.Detector(m1).run(one_line(m1, 3000.0))) == 0     # never "fresh": it sat in the zone


def test_a_line_is_invisible_before_it_exists():
    path = np.concatenate((wiggle(100, 3010), [3006, 3003, 3000.6], 3000.6 + np.arange(1, 20) * 0.5))
    m1 = flat_m1(path)
    m1.l[102] = 2999.8
    det = E.Detector(m1)
    assert len(det.run(one_line(m1, 3000.0, valid_from=103))) == 0   # the line appeared after the touch
    assert len(det.run(one_line(m1, 3000.0, valid_from=102))) == 1


def test_stop_out_and_cost():
    path = np.concatenate((wiggle(100, 3010), [3006, 3003, 3000.6], 3000.6 - np.arange(1, 40) * 0.7))
    m1 = flat_m1(path)
    m1.l[102] = 2999.8
    det = E.Detector(m1)
    ev = det.run(one_line(m1, 3000.0))
    cheap = E.simulate(ev, det, cost=0.0, mode="close")
    dear = E.simulate(ev, det, cost=0.4, mode="close")
    assert cheap.exit[0] == 2 and cheap.r[0] <= -1.0              # closed beyond the stop: at least -1R
    assert dear.r[0] == pytest.approx(cheap.r[0] - 0.4 / cheap.risk[0])


def test_clusters_merge_lines_at_the_same_price():
    ev = pd.DataFrame({"t": [5, 5, 5, 9], "side": [1, 1, 1, -1], "price": [3000.0, 3000.2, 3004.0, 3010.0],
                       "zone": [0.5] * 4, "tf": [2, 4, 1, 3], "kind": [0, 1, 0, 0], "rank": [1, 0, 2, 3],
                       "level_time": [1, 2, 3, 4]})
    out = E.merge_clusters(ev)
    assert len(out) == 3
    first = out.iloc[0]
    assert first.tf == 4 and first.n_lines == 2 and first.has_sr == 1 and first.has_trend == 1 and first.n_tfs == 2


def test_placebo_lines_are_stable_and_nearby():
    a = E._placebo_shift(1_700_000_000_000_000_000, 3, 0, 1)
    assert a == E._placebo_shift(1_700_000_000_000_000_000, 3, 0, 1)
    assert C.PLACEBO_SHIFT[0] <= abs(a) <= C.PLACEBO_SHIFT[1]
    shifts = [E._placebo_shift(1_700_000_000_000_000_000 + k * 3_600_000_000_000, 3, 0, 1) for k in range(400)]
    assert 0.35 < np.mean(np.array(shifts) > 0) < 0.65            # both directions


def test_volatility_unit_uses_closes_only():
    m1 = synth_m1(days=1, seed=2)
    a = E.atr_m1(m1)
    wild = B.M1(m1.time, m1.utc, m1.o + 50, m1.h + 99, m1.l - 99, m1.c)
    assert np.allclose(a, E.atr_m1(wild), equal_nan=True)
    assert np.isnan(a[:C.ATR_BARS - 1]).all() and a[C.ATR_BARS] > 0
