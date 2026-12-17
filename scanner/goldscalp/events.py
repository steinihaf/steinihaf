"""Touches of the indicator's lines by one-minute bars, and what happened next.

Two trade simulators:

* "close" - enter at the close of the touch bar, then watch one-minute CLOSES only: the
  trade ends at the first close beyond the stop or the target, at that close. This is the
  one to use on vendor data. Twelve Data's one-minute gold bars have stale opens in places
  (each open sits back inside the previous bar, and so drags the bar's high or low with
  it), which makes "enter at the next open" look like a winning momentum trade on any line
  at all. Using closes only removes that, but NOT every vendor artefact: the file is
  several differently built datasets joined end to end (see quality.py). Its closes behave
  like a clean random walk only from 2024-01 to 2025-03; later months have negative or
  positive one-minute autocorrelation, which by itself makes trades look bad or good.
* "ohlc"  - enter at the next bar's open, stop and target checked against each bar's high
  and low, stop first when both are inside one bar. For broker bars, whose opens are real.
"""
from __future__ import annotations

import numpy as np
import pandas as pd
from numba import njit

from . import bars as B
from . import config as C
from .levels import TFSnapshots

TF_CODE = {tf: i for i, tf in enumerate(B.TF_ORDER)}
KIND_SR, KIND_TREND_DN, KIND_TREND_UP = 0, 1, 2
MIN_NS = 60_000_000_000


def atr_m1(m1: B.M1, n: int = C.ATR_BARS) -> np.ndarray:
    """A: the size of a typical one-minute bar, estimated from closes alone.

    Twice the average absolute one-minute close change - for a random walk that equals the
    average bar range - so it does not depend on a vendor's opens, highs and lows.
    """
    move = np.abs(np.diff(m1.c, prepend=m1.c[0]))
    return 2.0 * pd.Series(move).rolling(n, min_periods=n).mean().to_numpy()


def _placebo_shift(level_time: int, tf_code: int, kind: int, seed: int) -> float:
    """A fixed pseudo-random relative offset for one line, so a placebo line persists."""
    x = (level_time // 1_000_000_000) * 2654435761 + tf_code * 97 + kind * 13 + seed * 7919
    x = (x ^ (x >> 15)) * 2246822519 % (1 << 32)
    x = (x ^ (x >> 13)) * 3266489917 % (1 << 32)
    u = (x % 1_000_003) / 1_000_003.0
    lo, hi = C.PLACEBO_SHIFT
    return (1 if (x >> 20) & 1 else -1) * (lo + (hi - lo) * u)


class Detector:
    """Finds fresh touches of every line in a set of timeframe snapshots."""

    def __init__(self, m1: B.M1):
        self.m1 = m1
        self.n = len(m1)
        self.atr = atr_m1(m1)
        self.rmin = pd.Series(m1.l).rolling(C.FRESH_BARS, min_periods=C.FRESH_BARS).min().to_numpy()
        self.rmax = pd.Series(m1.h).rolling(C.FRESH_BARS, min_periods=C.FRESH_BARS).max().to_numpy()
        self.first = max(C.ATR_BARS, C.FRESH_BARS) + 2

    def _touch(self, a: int, b: int, price):
        """Bars in [a, b) that freshly touch `price` (a scalar, or one value per bar)."""
        a = max(a, self.first)
        if b <= a:
            return None
        idx = np.arange(a, b)
        z = C.ZONE_ATR * self.atr[idx - 1]
        sup = (self.rmin[idx - 1] > price + z) & (self.m1.l[idx] <= price + z)
        res = (self.rmax[idx - 1] < price - z) & (self.m1.h[idx] >= price - z)
        hit = sup | res
        if not hit.any():
            return None
        k = np.flatnonzero(hit)
        p = price[k] if isinstance(price, np.ndarray) else np.full(len(k), price)
        return idx[k], np.where(sup[k], 1, -1), p, z[k]

    def run(self, snaps: dict[str, TFSnapshots], placebo_seed: int | None = None,
            max_rank: int | None = None, use_trend: bool = True) -> pd.DataFrame:
        """max_rank: use only the newest N support/resistance lines of each timeframe (the
        indicator's "how many lines" input). use_trend=False ignores the trend lines."""
        out = {k: [] for k in ("t", "side", "price", "zone", "tf", "kind", "rank", "level_time")}
        t_arr = self.m1.time

        def add(res, tf_code, kind, rank, level_time):
            if res is None:
                return
            idx, side, price, z = res
            out["t"].append(idx); out["side"].append(side); out["price"].append(price); out["zone"].append(z)
            for key, val in (("tf", tf_code), ("kind", kind), ("rank", rank), ("level_time", level_time)):
                out[key].append(np.full(len(idx), val, dtype=np.int64))

        for tf, s in snaps.items():
            code = TF_CODE[tf]
            ends = s.valid_from[1:] + [self.n]
            for a, b, sr, dn, up in zip(s.valid_from, ends, s.sr, s.dn, s.up):
                if a >= self.n:
                    continue
                for rank, (lt, price) in enumerate(sr, 1):
                    if max_rank is not None and rank > max_rank:
                        break
                    if placebo_seed is not None:
                        price = price * (1.0 + _placebo_shift(lt, code, KIND_SR, placebo_seed))
                    add(self._touch(a, b, price), code, KIND_SR, rank, lt)
                for kind, line in ((KIND_TREND_DN, dn), (KIND_TREND_UP, up)):
                    if line is None or not use_trend:
                        continue
                    t_old, p_old, t_new, p_new = line
                    if t_old < t_arr[0]:
                        continue                       # anchored before the sample: price unknown
                    i_old = int(np.searchsorted(t_arr, t_old)); i_new = int(np.searchsorted(t_arr, t_new))
                    if i_new <= i_old or max(a, self.first) >= b:
                        continue
                    idx = np.arange(max(a, self.first), b)
                    price = p_old + (p_new - p_old) * (idx - i_old) / (i_new - i_old)
                    if placebo_seed is not None:
                        price = price * (1.0 + _placebo_shift(t_new, code, kind, placebo_seed))
                    add(self._touch(int(idx[0]), b, price), code, kind, 0, t_new)
        if not out["t"]:
            return pd.DataFrame(columns=list(out))
        ev = pd.DataFrame({k: np.concatenate(v) for k, v in out.items()})
        return merge_clusters(ev)


def merge_clusters(ev: pd.DataFrame) -> pd.DataFrame:
    """Lines of several timeframes often sit at the same price: one touch, one event.

    Events on the same bar and side whose prices are within the zone of each other are
    merged; the merged event keeps the highest timeframe and counts the lines behind it.
    """
    ev = ev.sort_values(["t", "side", "price"]).reset_index(drop=True)
    new = (ev["t"].diff() != 0) | (ev["side"].diff() != 0) | (ev["price"].diff().abs() > ev["zone"])
    ev["cluster"] = new.cumsum()
    g = ev.groupby("cluster", sort=False)
    top = ev.loc[g["tf"].idxmax()].set_index("cluster")
    top["n_lines"] = g.size()
    top["has_sr"] = g["kind"].apply(lambda k: (k == KIND_SR).any()).astype(np.int8)
    top["has_trend"] = g["kind"].apply(lambda k: (k != KIND_SR).any()).astype(np.int8)
    top["n_tfs"] = g["tf"].nunique()
    return top.reset_index(drop=True)


@njit(cache=True)
def _simulate(ev_t, ev_side, ev_price, ev_zone, time, o, h, l, c, atr,
              cost, stop_buf, min_risk, max_risk, rr, max_hold_ns):
    n = len(ev_t)
    setup = np.zeros(n, np.int8)        # 1 bounce, 2 break, 0 neither
    direction = np.zeros(n, np.int8)
    risk = np.full(n, np.nan)
    r = np.full(n, np.nan)
    exit_code = np.zeros(n, np.int8)    # 1 target, 2 stop, 3 time, 4 session end
    held = np.zeros(n, np.int32)
    fwd = np.full((n, 3), np.nan)       # bounce-signed move over 5 / 15 / 60 bars, in A
    horizons = (5, 15, 60)
    m = len(c)
    for j in range(n):
        t = ev_t[j]; side = ev_side[j]; p = ev_price[j]; z = ev_zone[j]
        e = t + 1
        if e >= m or time[e] - time[t] > 2 * MIN_NS:
            continue
        a = atr[t]
        if not (a > 0.0):
            continue
        for q in range(3):
            k = e + horizons[q] - 1
            if k < m and time[k] - time[e] <= (horizons[q] + 5) * MIN_NS:
                fwd[j, q] = side * (c[k] - o[e]) / a
        if side > 0:
            if c[t] > p:
                setup[j] = 1; d = 1
            elif c[t] < p - z:
                setup[j] = 2; d = -1
            else:
                continue
        else:
            if c[t] < p:
                setup[j] = 1; d = -1
            elif c[t] > p + z:
                setup[j] = 2; d = 1
            else:
                continue
        direction[j] = d
        entry = o[e]
        stop = (l[t] - stop_buf * a) if d > 0 else (h[t] + stop_buf * a)
        rk = (entry - stop) * d
        if rk < min_risk * a:
            rk = min_risk * a
            stop = entry - d * rk
        if rk > max_risk * a:
            setup[j] = 0; direction[j] = 0
            continue
        target = entry + d * rr * rk
        risk[j] = rk
        px = np.nan; code = 0; i = e
        while i < m:
            if i > e and time[i] - time[i - 1] > 5 * MIN_NS:
                px = c[i - 1]; code = 4; i -= 1          # the session ended: out at the last bar
                break
            if i > e and (o[i] - stop) * d <= 0.0:
                px = o[i]; code = 2
                break
            if (l[i] <= stop) if d > 0 else (h[i] >= stop):
                px = stop; code = 2
                break
            if (h[i] >= target) if d > 0 else (l[i] <= target):
                px = target; code = 1
                break
            if time[i] - time[e] >= max_hold_ns - MIN_NS:
                px = c[i]; code = 3
                break
            i += 1
        if code == 0:
            setup[j] = 0; direction[j] = 0; risk[j] = np.nan     # ran off the end of the data
            continue
        r[j] = ((px - entry) * d - cost) / rk
        exit_code[j] = code
        held[j] = i - e + 1
    return setup, direction, risk, r, exit_code, held, fwd


@njit(cache=True)
def _simulate_close(ev_t, ev_side, ev_price, ev_zone, time, h, l, c, atr,
                    cost, stop_buf, min_risk, max_risk, rr, max_hold_ns):
    """Close-only simulator (see the module note). Same outputs as _simulate."""
    n = len(ev_t)
    setup = np.zeros(n, np.int8)
    direction = np.zeros(n, np.int8)
    risk = np.full(n, np.nan)
    r = np.full(n, np.nan)
    exit_code = np.zeros(n, np.int8)
    held = np.zeros(n, np.int32)
    fwd = np.full((n, 3), np.nan)
    horizons = (5, 15, 60)
    m = len(c)
    for j in range(n):
        t = ev_t[j]; side = ev_side[j]; p = ev_price[j]; z = ev_zone[j]
        a = atr[t]
        if t + 1 >= m or not (a > 0.0):
            continue
        for q in range(3):
            k = t + horizons[q]
            if k < m and time[k] - time[t] <= (horizons[q] + 5) * MIN_NS:
                fwd[j, q] = side * (c[k] - c[t]) / a
        if side > 0:
            if c[t] > p:
                setup[j] = 1; d = 1
            elif c[t] < p - z:
                setup[j] = 2; d = -1
            else:
                continue
        else:
            if c[t] < p:
                setup[j] = 1; d = -1
            elif c[t] > p + z:
                setup[j] = 2; d = 1
            else:
                continue
        entry = c[t]
        stop = (l[t] - stop_buf * a) if d > 0 else (h[t] + stop_buf * a)
        rk = (entry - stop) * d
        if rk < min_risk * a:
            rk = min_risk * a
            stop = entry - d * rk
        if rk > max_risk * a:
            setup[j] = 0
            continue
        target = entry + d * rr * rk
        px = np.nan; code = 0; i = t + 1
        while i < m:
            if time[i] - time[i - 1] > 5 * MIN_NS:
                px = c[i - 1]; code = 4; i -= 1          # the session ended: out at the last close
                break
            if (c[i] - stop) * d <= 0.0:
                px = c[i]; code = 2
                break
            if (c[i] - target) * d >= 0.0:
                px = c[i]; code = 1
                break
            if time[i] - time[t] >= max_hold_ns:
                px = c[i]; code = 3
                break
            i += 1
        if code == 0:
            setup[j] = 0                                  # ran off the end of the data
            continue
        direction[j] = d
        risk[j] = rk
        r[j] = ((px - entry) * d - cost) / rk
        exit_code[j] = code
        held[j] = i - t
    return setup, direction, risk, r, exit_code, held, fwd


def simulate(ev: pd.DataFrame, det: Detector, cost: float = C.COST, rr: float = C.REWARD_RISK,
             mode: str = "close") -> pd.DataFrame:
    m1 = det.m1
    if mode == "close":
        setup, direction, risk, r, code, held, fwd = _simulate_close(
            ev["t"].to_numpy(np.int64), ev["side"].to_numpy(np.int64), ev["price"].to_numpy(float),
            ev["zone"].to_numpy(float), m1.time, m1.h, m1.l, m1.c, det.atr,
            cost, C.STOP_BUFFER_ATR, C.MIN_RISK_ATR, C.MAX_RISK_ATR, rr, C.MAX_HOLD_MINUTES * MIN_NS)
        return _frame(ev, det, setup, direction, risk, r, code, held, fwd)
    setup, direction, risk, r, code, held, fwd = _simulate(
        ev["t"].to_numpy(np.int64), ev["side"].to_numpy(np.int64), ev["price"].to_numpy(float),
        ev["zone"].to_numpy(float), m1.time, m1.o, m1.h, m1.l, m1.c, det.atr,
        cost, C.STOP_BUFFER_ATR, C.MIN_RISK_ATR, C.MAX_RISK_ATR, rr, C.MAX_HOLD_MINUTES * MIN_NS)
    return _frame(ev, det, setup, direction, risk, r, code, held, fwd)


def _frame(ev, det, setup, direction, risk, r, code, held, fwd) -> pd.DataFrame:
    m1 = det.m1
    out = ev.copy()
    out["setup"] = setup; out["dir"] = direction; out["risk"] = risk; out["r"] = r
    out["exit"] = code; out["held"] = held
    out["f5"], out["f15"], out["f60"] = fwd[:, 0], fwd[:, 1], fwd[:, 2]
    out["atr"] = det.atr[out["t"].to_numpy()]
    ts = pd.DatetimeIndex(m1.time[out["t"].to_numpy()])
    out["time"] = ts
    out["date"] = ts.normalize()
    out["hour"] = ts.hour
    return out
