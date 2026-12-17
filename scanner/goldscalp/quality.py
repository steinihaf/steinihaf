"""Is a one-minute price file fit for testing a scalp? Run this before believing any result.

    python -m goldscalp.quality <file.csv.gz>

A clean one-minute series looks like a random walk at that scale: the change in one minute
says almost nothing about the change in the next (autocorrelation near 0), prices rarely
stand still, and a bar opens where the previous one closed. Month by month this prints:

    autocorr    correlation of one close-to-close change with the next. Beyond about
                +/-0.05 a "trade with the last move" or "fade the last move" rule wins or
                loses for that reason alone.
    no_move     share of minutes whose close did not change (padded or stale quotes)
    open=close  share of bars that open exactly at the previous close
    gap/body    how far a bar's open sits from the previous close, relative to bar bodies;
                near 0 for real bars, large when opens are stale
"""
from __future__ import annotations

import sys

import numpy as np
import pandas as pd

from . import bars as B


def monthly(m1: B.M1) -> pd.DataFrame:
    step = np.diff(m1.time) == 60_000_000_000          # consecutive minutes only
    month = pd.DatetimeIndex(m1.time[1:]).to_period("M")
    df = pd.DataFrame({"month": month, "dc": np.diff(m1.c), "gap": m1.o[1:] - m1.c[:-1],
                       "body": (m1.c - m1.o)[1:]})[step]

    def stats(g: pd.DataFrame) -> pd.Series:
        x = g["dc"].to_numpy()
        ac = np.corrcoef(x[:-1], x[1:])[0, 1] if len(x) > 3 and x.std() > 0 else np.nan
        return pd.Series({"bars": len(g), "autocorr": ac, "no_move": (x == 0).mean(),
                          "open=close": (g["gap"].abs() < 1e-9).mean(),
                          "gap/body": g["gap"].abs().mean() / max(g["body"].abs().mean(), 1e-12)})

    return df.groupby("month")[["dc", "gap", "body"]].apply(stats)


def verdict(table: pd.DataFrame) -> str:
    bad = table[(table["autocorr"].abs() > 0.05) | (table["no_move"] > 0.10) | (table["gap/body"] > 0.25)]
    if bad.empty:
        return "Every month looks like a clean one-minute series."
    return (f"{len(bad)} of {len(table)} months do not look like a clean series "
            f"({bad.index[0]} .. {bad.index[-1]}): results from those months measure the data, not the rule.")


def main(argv=None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    if not argv:
        print(__doc__)
        return 2
    m1 = B.load_m1(argv[0])
    table = monthly(m1)
    with pd.option_context("display.width", 200):
        print(table.assign(bars=table["bars"].astype(int)).round(3).to_string())
    print()
    print(verdict(table))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
