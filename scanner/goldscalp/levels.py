"""Replay the SRTrend indicator through history, one-minute bar by one-minute bar.

For every timeframe the indicator draws (M15 ... MN1 support/resistance, M5 ... D1 trend
lines) this records each state of its lines together with the first one-minute bar that
could SEE that state: a snapshot computed from everything up to the close of bar j is
valid from bar j+1. Nothing here looks at a bar before it has closed, except that - as the
live indicator does - the still-forming higher-timeframe bar counts with its high and low
so far.
"""
from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

from . import bars as B
from .srtrend import SR_PARAMS, TREND_PARAMS, ZBUF, ZigZag, sr_lines, trend_pair

SR_TFS = ["M15", "H1", "H4", "D1", "W1", "MN1"]       # indicator defaults: M5 S/R is off
TREND_TFS = ["M5", "M15", "H1", "H4", "D1"]           # W1 / MN1 trend lines: see TrendNote
SR_COUNT = 8
WINDOW = ZBUF + 40

TREND_NOTE = ("W1 and MN1 trend lines are not replayed: their anchors lie years before the "
              "one-minute sample, and a sloped line's price depends on the exact bar count "
              "between its anchors on the trading chart.")


@dataclass
class TFSnapshots:
    tf: str
    valid_from: list = field(default_factory=list)   # first M1 bar index that sees the state
    sr: list = field(default_factory=list)           # tuple of (pivot_time_ns, price), newest first
    dn: list = field(default_factory=list)           # (t_old, p_old, t_new, p_new) or None
    up: list = field(default_factory=list)
    recomputes: int = 0


def replay_tf(m1: B.M1, tf: str, daily_hist=None, do_sr=True, do_trend=True, sr_count=SR_COUNT) -> TFSnapshots:
    keys = B.tf_keys(m1.index, tf)
    bar_keys, bar_hi, bar_lo, bar_id = B.aggregate(keys, m1.h, m1.l)
    run_hi, run_lo = B.running_extremes(bar_id, m1.h, m1.l)

    # history before the sample (only the daily-and-above charts have any)
    if daily_hist is not None and len(daily_hist) and tf in ("D1", "W1", "MN1"):
        import pandas as pd
        hk = B.tf_keys(pd.DatetimeIndex(daily_hist["time"].to_numpy().astype("datetime64[ns]")), tf)
        pk, ph, pl, _ = B.aggregate(hk, daily_hist["high"].to_numpy(), daily_hist["low"].to_numpy())
        if len(pk) and pk[-1] == bar_keys[0]:          # the sample starts inside this bar: fold it in
            bar_hi = bar_hi.copy(); bar_lo = bar_lo.copy()
            run_hi = np.where(bar_id == 0, np.maximum(run_hi, ph[-1]), run_hi)
            run_lo = np.where(bar_id == 0, np.minimum(run_lo, pl[-1]), run_lo)
            bar_hi[0] = max(bar_hi[0], ph[-1]); bar_lo[0] = min(bar_lo[0], pl[-1])
            pk, ph, pl = pk[:-1], ph[:-1], pl[:-1]
    else:
        pk = np.empty(0, np.int64); ph = np.empty(0); pl = np.empty(0)
    P = len(pk)
    all_t = np.concatenate((pk, bar_keys))
    all_h = np.concatenate((ph, bar_hi))
    all_l = np.concatenate((pl, bar_lo))

    # the lines can only change when a new bar opens or the forming bar makes a new extreme
    changed = np.ones(len(m1), bool)
    changed[1:] = (bar_id[1:] != bar_id[:-1]) | (run_hi[1:] != run_hi[:-1]) | (run_lo[1:] != run_lo[:-1])

    snap = TFSnapshots(tf)
    zz = ZigZag()
    last_sr = last_dn = last_up = None
    dn = up = None
    dev_sr = SR_PARAMS[1] * B.POINT
    dev_tr = TREND_PARAMS[1] * B.POINT
    for j in np.flatnonzero(changed):
        g = P + int(bar_id[j])                         # chronological index of the forming bar
        lo_i = max(0, g + 1 - WINDOW)
        hs = all_h[lo_i:g + 1].copy(); ls = all_l[lo_i:g + 1].copy()
        hs[-1] = run_hi[j]; ls[-1] = run_lo[j]         # the forming bar as it stood at bar j
        hs = hs[::-1].copy(); ls = ls[::-1].copy()     # series order: index 0 = forming bar
        snap.recomputes += 1
        sr = last_sr
        if do_sr:
            z = zz.run(hs, ls, SR_PARAMS[0], dev_sr, SR_PARAMS[2])
            sr = tuple((int(all_t[g - s]), p) for s, p in sr_lines(z, sr_count))
        if do_trend:
            z = zz.run(hs, ls, TREND_PARAMS[0], dev_tr, TREND_PARAMS[2])
            d, u = trend_pair(z)
            if d is not None:                          # otherwise the line stays where it was
                dn = (int(all_t[g - d[0][0]]), d[0][1], int(all_t[g - d[1][0]]), d[1][1])
            if u is not None:
                up = (int(all_t[g - u[0][0]]), u[0][1], int(all_t[g - u[1][0]]), u[1][1])
        if sr != last_sr or dn != last_dn or up != last_up:
            snap.valid_from.append(int(j) + 1)
            snap.sr.append(sr if sr is not None else ())
            snap.dn.append(dn); snap.up.append(up)
            last_sr, last_dn, last_up = sr, dn, up
    return snap


def replay_all(m1: B.M1, daily_hist=None, log=None) -> dict[str, TFSnapshots]:
    out = {}
    for tf in B.TF_ORDER:
        do_sr, do_tr = tf in SR_TFS, tf in TREND_TFS
        if not (do_sr or do_tr):
            continue
        out[tf] = replay_tf(m1, tf, daily_hist, do_sr, do_tr)
        if log:
            log(f"{tf}: {out[tf].recomputes} recomputes, {len(out[tf].valid_from)} distinct states")
    return out
