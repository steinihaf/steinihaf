"""Python port of MQL5/Indicators/SRTrend_MT5_v2.mq5 (the SRTrend / U_MTF_SRTrend indicator).

The indicator fills no buffers: it draws horizontal support/resistance lines and a pair of
trend lines per timeframe from ZigZag pivots. This module reproduces those lines from bars.

Arrays passed to the functions here are SERIES-indexed, exactly like iHigh()/iLow() in the
indicator: index 0 is the bar still forming, index 1 the last closed bar, and so on.
"""
from __future__ import annotations

import numpy as np
from numba import njit

ZBUF = 2000                 # the indicator scans at most this many bars per timeframe
SR_PARAMS = (12, 6, 3)      # inputs y1, y2, y3: ZigZag depth, deviation (points), backstep
TREND_PARAMS = (9, 0, 3)    # inputs z1, z2, z3


@njit(cache=True)
def zz_compute(high, low, depth, deviation, backstep, zz, hi_cand, lo_cand):
    """ZzInit() + ZzCompute(): fills zz (the indicator's zzMain) for shifts 0..ZBUF-1.

    high / low: series-indexed bars of one timeframe (len = iBars). deviation is in price
    units (the indicator's `deviation * _Point`).
    """
    zz[:] = 0.0
    hi_cand[:] = 0.0
    lo_cand[:] = 0.0
    start = high.shape[0] - depth
    if start > ZBUF - backstep - 1:
        start = ZBUF - backstep - 1
    if start < 1:
        return
    last_low = 0.0
    last_high = 0.0
    for i in range(start, -1, -1):
        # iLow(iLowest(MODE_LOW, depth, i)): lowest low of bars i .. i+depth-1
        lo = low[i]
        for k in range(i + 1, i + depth):
            if low[k] < lo:
                lo = low[k]
        if lo == last_low:
            lo = 0.0
        else:
            last_low = lo
            if low[i] - lo > deviation:
                lo = 0.0
            else:
                for b in range(1, backstep + 1):
                    v = lo_cand[i + b]
                    if v != 0.0 and v > lo:
                        lo_cand[i + b] = 0.0
        lo_cand[i] = lo if low[i] == lo else 0.0

        hi = high[i]
        for k in range(i + 1, i + depth):
            if high[k] > hi:
                hi = high[k]
        if hi == last_high:
            hi = 0.0
        else:
            last_high = hi
            if hi - high[i] > deviation:
                hi = 0.0
            else:
                for b in range(1, backstep + 1):
                    v = hi_cand[i + b]
                    if v != 0.0 and v < hi:
                        hi_cand[i + b] = 0.0
        hi_cand[i] = hi if high[i] == hi else 0.0

    look_for = 0
    last_high_idx = -1
    last_low_idx = -1
    cur_low = 0.0
    cur_high = 0.0
    for i in range(start, -1, -1):
        if look_for == 0:
            if cur_low == 0.0 and cur_high == 0.0:
                if hi_cand[i] != 0.0:
                    cur_high = high[i]; last_high_idx = i; look_for = -1; zz[i] = cur_high
                if lo_cand[i] != 0.0:
                    cur_low = low[i]; last_low_idx = i; look_for = 1; zz[i] = cur_low
        elif look_for == 1:
            if lo_cand[i] != 0.0 and lo_cand[i] < cur_low and hi_cand[i] == 0.0:
                zz[last_low_idx] = 0.0; last_low_idx = i; cur_low = lo_cand[i]; zz[i] = cur_low
            if hi_cand[i] != 0.0 and lo_cand[i] == 0.0:
                cur_high = hi_cand[i]; last_high_idx = i; zz[i] = cur_high; look_for = -1
        else:
            if hi_cand[i] != 0.0 and hi_cand[i] > cur_high and lo_cand[i] == 0.0:
                zz[last_high_idx] = 0.0; last_high_idx = i; cur_high = hi_cand[i]; zz[i] = cur_high
            if lo_cand[i] != 0.0 and hi_cand[i] == 0.0:
                cur_low = lo_cand[i]; last_low_idx = i; zz[i] = cur_low; look_for = 1


class ZigZag:
    """Reusable work arrays around zz_compute()."""

    def __init__(self):
        self.zz = np.zeros(ZBUF)
        self._hi = np.zeros(ZBUF)
        self._lo = np.zeros(ZBUF)

    def run(self, high, low, depth, deviation, backstep) -> np.ndarray:
        zz_compute(high, low, depth, deviation, backstep, self.zz, self._hi, self._lo)
        return self.zz


def sr_lines(zz: np.ndarray, max_lines: int = 8) -> list[tuple[int, float]]:
    """DrawSR(): the pivots drawn as horizontal lines, newest first, as (shift, price).

    The newest pivot is skipped (it still moves); the next `max_lines` pivots are drawn.
    """
    shifts = np.flatnonzero(zz > 0.0)
    return [(int(i), float(zz[i])) for i in shifts[1:1 + max_lines]]


def trend_pair(zz: np.ndarray):
    """DrawTrendPair() after ZzCompute(): anchors of the down line and of the up line.

    Each is ((older_shift, older_price), (newer_shift, newer_price)) or None when the
    indicator would leave the line where it was. FillZtZb() deals the pivots out alternately
    to a highs stream and a lows stream, starting from the comparison of the two newest.
    """
    shifts = np.flatnonzero(zz > 0.0)
    if len(shifts) == 0:
        return None, None
    vals = zz[shifts]
    first = float(vals[0])                                   # ZzFirstPoint(): the newest pivot
    second = float(vals[1]) if len(vals) > 1 else 0.0
    toggle = 1 if first > second else 2
    highs, lows = [], []
    for s, v in zip(shifts, vals):
        if toggle == 1:
            highs.append((int(s), float(v))); toggle = 2
        else:
            lows.append((int(s), float(v))); toggle = 1

    def pick(stream, older_is_higher: bool):
        newer = None
        for s, v in stream:
            if v == first:                                   # the indicator skips values equal to it
                continue
            if newer is None:
                newer = (s, v)
            elif (v >= newer[1]) if older_is_higher else (v <= newer[1]):
                return (s, v), newer
        return None

    return pick(highs, True), pick(lows, False)
