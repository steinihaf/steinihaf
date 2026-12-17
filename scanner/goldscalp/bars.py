"""One-minute bars and the higher-timeframe bars built from them, on a broker-style clock.

IC Markets' MT5 server runs at New York time + 7 hours (GMT+2, or GMT+3 while the US is on
daylight time), so its daily bar starts at the 17:00 New York close and its H4 bars start
at 00:00, 04:00 ... server time. Timestamps here follow that clock so that the bars match
what the user's chart shows as closely as a different data vendor allows.
"""
from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

import numpy as np
import pandas as pd

TF_ORDER = ["M5", "M15", "H1", "H4", "D1", "W1", "MN1"]
POINT = 0.01                       # XAUUSD price step at the user's broker (2 decimals)


def to_server_time(utc: pd.DatetimeIndex) -> pd.DatetimeIndex:
    ny = utc.tz_localize("UTC").tz_convert("America/New_York").tz_localize(None)
    return ny + pd.Timedelta(hours=7)


def market_open(server: pd.DatetimeIndex) -> np.ndarray:
    """True while spot gold actually trades: Sunday 18:00 to Friday 17:00 New York, minus
    the daily 17:00-18:00 break. On the server clock: Monday to Friday, from 01:00."""
    return (server.weekday < 5) & (server.hour >= 1)


def tf_keys(server: pd.DatetimeIndex, tf: str) -> np.ndarray:
    """Open time (ns) of the `tf` bar each timestamp belongs to."""
    if tf in ("M5", "M15", "H1", "H4"):
        k = server.floor({"M5": "5min", "M15": "15min", "H1": "1h", "H4": "4h"}[tf])
    elif tf == "D1":
        k = server.normalize()
    elif tf == "W1":                                   # MT5 weeks start on Sunday
        d = server.normalize()
        k = d - pd.to_timedelta((d.weekday + 1) % 7, unit="D")
    elif tf == "MN1":
        k = server.to_period("M").to_timestamp()
    else:
        raise ValueError(tf)
    return k.values.astype("datetime64[ns]").astype(np.int64)


@dataclass
class M1:
    time: np.ndarray        # server time, int64 ns
    utc: np.ndarray         # int64 ns
    o: np.ndarray
    h: np.ndarray
    l: np.ndarray
    c: np.ndarray

    def __len__(self) -> int:
        return len(self.c)

    @property
    def index(self) -> pd.DatetimeIndex:
        return pd.DatetimeIndex(self.time)


def load_m1(path: str | Path, start: str | None = None, end: str | None = None,
            clock: str | None = None) -> M1:
    """Read time,open,high,low,close.

    clock="utc": timestamps are UTC (as written by fetch_td) and are moved to the server
    clock. clock="server": timestamps already are broker server time (export_mt5). By
    default a file whose name contains "_server" is read as server time.
    """
    if clock is None:
        clock = "server" if "_server" in Path(path).name else "utc"
    df = pd.read_csv(path, parse_dates=["time"])
    df = df.dropna(subset=["time", "open", "high", "low", "close"]).drop_duplicates("time").sort_values("time")
    if start:
        df = df[df["time"] >= pd.Timestamp(start)]
    if end:
        df = df[df["time"] < pd.Timestamp(end)]
    stamp = pd.DatetimeIndex(df["time"])
    server = to_server_time(stamp) if clock == "utc" else stamp
    keep = market_open(server)                      # vendors pad closed hours with stale quotes
    df, stamp, server = df[keep], stamp[keep], server[keep]
    o, h, l, c = (df[k].to_numpy(dtype=float) for k in ("open", "high", "low", "close"))
    h = np.maximum(h, np.maximum(o, c))
    l = np.minimum(l, np.minimum(o, c))
    as_ns = lambda idx: idx.values.astype("datetime64[ns]").astype(np.int64)
    return M1(as_ns(server), as_ns(stamp), o, h, l, c)


def load_daily_history(path: str | Path, before_ns: int) -> pd.DataFrame:
    """Daily bars older than the one-minute sample, for the D1 / W1 / MN1 charts.

    Returns columns time (ns, stamped as a server day), high, low.
    """
    df = pd.read_csv(path, parse_dates=["time"]).dropna().sort_values("time")
    df = df[df["time"].dt.weekday < 5]
    t = df["time"].values.astype("datetime64[ns]").astype(np.int64)
    day_ns = 86_400_000_000_000
    # strictly before the first sample DAY: that day's own daily row already holds its
    # whole high and low, which the one-minute bars have not reached yet
    keep = t < (before_ns // day_ns) * day_ns
    return pd.DataFrame({"time": t[keep], "high": df["high"].to_numpy()[keep], "low": df["low"].to_numpy()[keep]})


def aggregate(keys: np.ndarray, high: np.ndarray, low: np.ndarray):
    """Collapse rows sharing a key into bars: (bar_keys, bar_high, bar_low, bar_id_per_row)."""
    starts = np.flatnonzero(np.concatenate(([True], keys[1:] != keys[:-1])))
    bar_id = np.cumsum(np.concatenate(([0], (keys[1:] != keys[:-1]).astype(np.int64))))
    return keys[starts], np.maximum.reduceat(high, starts), np.minimum.reduceat(low, starts), bar_id


def running_extremes(bar_id: np.ndarray, high: np.ndarray, low: np.ndarray):
    """High and low of each row's bar SO FAR (what the forming bar looked like at that row)."""
    s_hi = pd.Series(high).groupby(bar_id).cummax().to_numpy()
    s_lo = pd.Series(low).groupby(bar_id).cummin().to_numpy()
    return s_hi, s_lo
