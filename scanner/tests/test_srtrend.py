"""The numba port must match a literal, line-by-line transliteration of the indicator."""
import numpy as np
import pytest

from goldscalp.srtrend import ZBUF, ZigZag, sr_lines, trend_pair


def literal_zz(high, low, depth, deviation, backstep):
    """Straight transliteration of ZzInit()+ZzCompute() from SRTrend_MT5_v2.mq5 (slow)."""
    n = len(high)
    zzMain = [0.0] * ZBUF; zzHiCand = [0.0] * ZBUF; zzLoCand = [0.0] * ZBUF
    start = n - depth
    if start > ZBUF - backstep - 1:
        start = ZBUF - backstep - 1
    if start < 1:
        return zzMain
    lastLow = 0.0; lastHigh = 0.0
    for i in range(start, -1, -1):
        lo = min(low[i:i + depth])
        if lo == lastLow:
            lo = 0.0
        else:
            lastLow = lo
            if low[i] - lo > deviation:
                lo = 0.0
            else:
                for b in range(1, backstep + 1):
                    v = zzLoCand[i + b]
                    if v != 0.0 and v > lo:
                        zzLoCand[i + b] = 0.0
        zzLoCand[i] = lo if low[i] == lo else 0.0
        hi = max(high[i:i + depth])
        if hi == lastHigh:
            hi = 0.0
        else:
            lastHigh = hi
            if hi - high[i] > deviation:
                hi = 0.0
            else:
                for b in range(1, backstep + 1):
                    v = zzHiCand[i + b]
                    if v != 0.0 and v < hi:
                        zzHiCand[i + b] = 0.0
        zzHiCand[i] = hi if high[i] == hi else 0.0
    lookFor = 0; lastHighIdx = -1; lastLowIdx = -1; curLow = 0.0; curHigh = 0.0
    for i in range(start, -1, -1):
        if lookFor == 0:
            if curLow == 0.0 and curHigh == 0.0:
                if zzHiCand[i] != 0.0:
                    curHigh = high[i]; lastHighIdx = i; lookFor = -1; zzMain[i] = curHigh
                if zzLoCand[i] != 0.0:
                    curLow = low[i]; lastLowIdx = i; lookFor = 1; zzMain[i] = curLow
        elif lookFor == 1:
            if zzLoCand[i] != 0.0 and zzLoCand[i] < curLow and zzHiCand[i] == 0.0:
                zzMain[lastLowIdx] = 0.0; lastLowIdx = i; curLow = zzLoCand[i]; zzMain[i] = curLow
            if zzHiCand[i] != 0.0 and zzLoCand[i] == 0.0:
                curHigh = zzHiCand[i]; lastHighIdx = i; zzMain[i] = curHigh; lookFor = -1
        elif lookFor == -1:
            if zzHiCand[i] != 0.0 and zzHiCand[i] > curHigh and zzLoCand[i] == 0.0:
                zzMain[lastHighIdx] = 0.0; lastHighIdx = i; curHigh = zzHiCand[i]; zzMain[i] = curHigh
            if zzLoCand[i] != 0.0 and zzHiCand[i] == 0.0:
                curLow = zzLoCand[i]; lastLowIdx = i; zzMain[i] = curLow; lookFor = 1
    return zzMain


def bars(n, seed, tick=0.01):
    rng = np.random.default_rng(seed)
    c = 2000 + np.cumsum(rng.normal(0, 1.0, n))
    o = np.concatenate(([c[0]], c[:-1]))
    hi = np.round(np.maximum(o, c) + rng.exponential(0.4, n), 2)
    lo = np.round(np.minimum(o, c) - rng.exponential(0.4, n), 2)
    return hi[::-1].copy(), lo[::-1].copy()          # series order: index 0 = newest


@pytest.mark.parametrize("n", [5, 13, 60, 400, 1990, 2003, 3500])
@pytest.mark.parametrize("params", [(12, 0.06, 3), (9, 0.0, 3)])
def test_port_matches_literal_transliteration(n, params):
    zz = ZigZag()
    for seed in range(6):
        hi, lo = bars(n, seed)
        got = zz.run(hi, lo, *params)
        assert got.tolist() == literal_zz(hi.tolist(), lo.tolist(), *params)


def test_pivots_alternate_and_sit_on_bar_extremes():
    hi, lo = bars(3000, 1)
    zz = ZigZag().run(hi, lo, 12, 0.06, 3)
    idx = np.flatnonzero(zz > 0)
    assert len(idx) > 20
    for i in idx:
        assert zz[i] in (hi[i], lo[i])
    kinds = [zz[i] == hi[i] for i in idx]
    assert all(a != b for a, b in zip(kinds, kinds[1:]))     # high, low, high, ...


def test_sr_lines_skip_the_newest_pivot():
    hi, lo = bars(3000, 2)
    zz = ZigZag().run(hi, lo, 12, 0.06, 3)
    idx = np.flatnonzero(zz > 0)
    lines = sr_lines(zz, 8)
    assert [s for s, _ in lines] == idx[1:9].tolist()
    assert len(sr_lines(zz, 3)) == 3


def test_trend_pair_slopes():
    hi, lo = bars(3000, 3)
    zz = ZigZag().run(hi, lo, 9, 0.0, 3)
    dn, up = trend_pair(zz)
    assert dn is not None and up is not None
    (older, newer) = dn
    assert older[0] > newer[0] and older[1] >= newer[1]      # older anchor further back and higher
    (older, newer) = up
    assert older[0] > newer[0] and older[1] <= newer[1]
    first = zz[np.flatnonzero(zz > 0)[0]]
    assert first not in (dn[1][1], up[1][1])                 # the newest pivot is never an anchor


def test_too_few_bars_gives_nothing():
    hi, lo = bars(10, 4)
    zz = ZigZag().run(hi, lo, 12, 0.06, 3)
    assert not zz.any() and sr_lines(zz) == [] and trend_pair(zz) == (None, None)
