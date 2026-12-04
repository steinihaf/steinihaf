"""Stage 1: do the indicator's lines matter for a gold scalp?

    python -m goldscalp.study build [variant]     replay the indicator, find touches, simulate (cached)
    python -m goldscalp.study train [variant]     real lines vs placebo lines on the development period
    python -m goldscalp.study clean [variant]     the same, only where the vendor's closes are clean
    python -m goldscalp.study holdout [variant]   the same tables on the untouched period (run once)

On the Twelve Data file the holdout was deliberately NOT run: quality.py shows that period
was built differently by the vendor (one-minute autocorrelation of +0.2), so it would
measure the vendor's bars, not the rule.

Variants (which of the indicator's lines are used):
    all   every line with the indicator's default inputs (8 S/R lines per timeframe + trend lines)
    sr2   support/resistance lines only, the newest 2 per timeframe, no trend lines

"Placebo" lines are the indicator's own lines moved 0.15%-0.40% away. They appear and
disappear exactly when the real ones do, so anything that real and placebo lines share is
not information from the indicator.
"""
from __future__ import annotations

import pickle
import sys
from pathlib import Path

import numpy as np
import pandas as pd

from . import bars as B
from . import config as C
from . import events as E
from . import levels as L

ROOT = Path(__file__).resolve().parent.parent
CACHE = ROOT / ".cache" / "goldscalp"
PLACEBO_SEEDS = (1, 2, 3, 4, 5)
VARIANTS = {"all": dict(max_rank=None, use_trend=True),
            "sr2": dict(max_rank=2, use_trend=False)}
SETUP = {1: "bounce", 2: "break"}
TF_NAME = {v: k for k, v in E.TF_CODE.items()}


def build(m1_path, d1_path, variant="all", mode="close", log=print):
    CACHE.mkdir(parents=True, exist_ok=True)
    m1 = B.load_m1(m1_path)
    log(f"{len(m1)} one-minute bars, {pd.Timestamp(m1.time[0])} .. {pd.Timestamp(m1.time[-1])} (server time)")
    snap_file = CACHE / "snaps.pkl"
    snaps = None
    if snap_file.exists():                          # the replay does not depend on the variant
        with open(snap_file, "rb") as f:
            saved = pickle.load(f)
        if saved.get("m1_path") == str(m1_path) and saved.get("bars") == len(m1):
            snaps = saved["snaps"]
    if snaps is None:
        hist = B.load_daily_history(d1_path, m1.time[0])
        snaps = L.replay_all(m1, hist, log=log)
        with open(snap_file, "wb") as f:
            pickle.dump({"snaps": snaps, "m1_path": str(m1_path), "bars": len(m1)}, f)
    det = E.Detector(m1)
    opts = VARIANTS[variant]
    real = E.simulate(det.run(snaps, **opts), det, mode=mode)
    log(f"[{variant}] real lines: {len(real)} touches")
    placebo = []
    for seed in PLACEBO_SEEDS:
        p = E.simulate(det.run(snaps, placebo_seed=seed, **opts), det, mode=mode)
        p["seed"] = seed
        placebo.append(p)
    log(f"[{variant}] placebo: {sum(len(p) for p in placebo) / len(placebo):.0f} touches per set")
    with open(CACHE / f"stage1_{variant}.pkl", "wb") as f:
        pickle.dump({"real": real, "placebo": pd.concat(placebo, ignore_index=True), "mode": mode,
                     "variant": variant, "m1_path": str(m1_path), "d1_path": str(d1_path),
                     "bars": len(m1)}, f)
    return real


def load(variant="all"):
    with open(CACHE / f"stage1_{variant}.pkl", "rb") as f:
        return pickle.load(f)


def load_snaps(expect: dict | None = None):
    """The cached line snapshots. `expect` (a stage-1 cache) guards against mixing the
    lines of one price file with the touches of another."""
    with open(CACHE / "snaps.pkl", "rb") as f:
        saved = pickle.load(f)
    if expect is not None and (saved.get("m1_path") != expect.get("m1_path") or saved.get("bars") != expect.get("bars")):
        raise RuntimeError("snaps.pkl was built from a different one-minute file than this variant's cache: "
                           "run `python -m goldscalp.study build <variant>` again")
    return saved["snaps"]


def period(df: pd.DataFrame, which: str) -> pd.DataFrame:
    t = df["time"]
    if which == "train":
        return df[(t >= C.WARMUP_END) & (t < C.TRAIN_END)]
    if which == "clean":                 # the only stretch of the vendor file with clean closes
        return df[(t >= C.WARMUP_END) & (t < C.VENDOR_CLEAN_END)]
    if which == "holdout":
        return df[(t >= C.TRAIN_END) & (t < C.HOLDOUT_END)]
    if which == "seen":
        return df[t >= C.HOLDOUT_END]
    raise ValueError(which)


def clustered(df: pd.DataFrame, col: str) -> tuple[int, float, float]:
    """(n, mean over all trades, t of that mean) with calendar days as clusters.

    Trades on the same day are not independent, so the standard error is the
    cluster-robust one for a pooled mean: sqrt(D/(D-1) * sum_d (S_d - m*n_d)^2) / N.
    """
    x = df.dropna(subset=[col])
    if len(x) < 2:
        return len(x), float("nan"), float("nan")
    m = float(x[col].mean())
    g = x.groupby("date")[col]
    resid = g.sum() - m * g.size()
    days = len(resid)
    if days < 2:
        return len(x), m, float("nan")
    se = np.sqrt(days / (days - 1) * float((resid ** 2).sum())) / len(x)
    return len(x), m, m / se if se > 0 else float("nan")


def paired(real: pd.DataFrame, placebo: pd.DataFrame, col: str) -> tuple[float, float]:
    """Real minus placebo, day by day: (mean of the daily differences of daily means, t).

    Every day counts once here, so this figure is NOT the difference of the two pooled
    means printed beside it; it answers "on a typical day, how much better were the real
    lines"."""
    a = real.dropna(subset=[col]).groupby("date")[col].mean()
    b = placebo.dropna(subset=[col]).groupby("date")[col].mean()
    d = (a - b).dropna()
    if len(d) < 3:
        return float("nan"), float("nan")
    return float(d.mean()), float(d.mean() / (d.std(ddof=1) / np.sqrt(len(d))))


def _fmt(n, mean, t):
    return f"{mean:+.3f} (t {t:+.1f}, n={n})"


def report(which: str, variant: str = "all", out=print) -> None:
    data = load(variant)
    real, plc = period(data["real"], which), period(data["placebo"], which)
    out(f"# Stage 1 [{variant}] - {which} period: {real['time'].min().date()} to {real['time'].max().date()}")
    out(f"Simulator: {data['mode']}. Touches: {len(real)} on real lines, "
        f"{len(plc) / len(PLACEBO_SEEDS):.0f} per placebo set. Cost charged: {C.COST} USD/oz.")
    out("")
    out("## A. Price after a touch, signed as a bounce (positive = price bounced off the line), in units of A")
    out("| Horizon | Real lines | Placebo lines | Real minus placebo |")
    out("|---|---|---|---|")
    for col, name in (("f5", "5 minutes"), ("f15", "15 minutes"), ("f60", "60 minutes")):
        d, t = paired(real, plc, col)
        out(f"| {name} | {_fmt(*clustered(real, col))} | {_fmt(*clustered(plc, col))} | {d:+.3f} (t {t:+.1f}) |")
    out("")
    out("## B. The two trades, in R after costs")
    out("| Trade | Real lines | Win rate | Placebo lines | Win rate | Real minus placebo |")
    out("|---|---|---|---|---|---|")
    for code, name in SETUP.items():
        r, p = real[real["setup"] == code], plc[plc["setup"] == code]
        d, t = paired(r, p, "r")
        out(f"| {name} | {_fmt(*clustered(r, 'r'))} | {(r['r'] > 0).mean():.0%} | {_fmt(*clustered(p, 'r'))} | "
            f"{(p['r'] > 0).mean():.0%} | {d:+.3f} (t {t:+.1f}) |")
    out("")
    out("## C. By the timeframe of the line (real lines; placebo in brackets)")
    out("| Timeframe | Touches | Bounce R | Break R |")
    out("|---|---|---|---|")
    for code in sorted(real["tf"].unique()):
        r, p = real[real["tf"] == code], plc[plc["tf"] == code]
        cells = []
        for s in (1, 2):
            n, m, t = clustered(r[r["setup"] == s], "r")
            _, pm, _ = clustered(p[p["setup"] == s], "r")
            cells.append(f"{m:+.3f} (t {t:+.1f}, n={n}) [{pm:+.3f}]")
        out(f"| {TF_NAME[code]} | {len(r)} | {cells[0]} | {cells[1]} |")
    out("")
    out("## D. By kind of line and by session (real lines; placebo in brackets)")
    out("| Group | Touches | Bounce R | Break R |")
    out("|---|---|---|---|")
    groups = [("support/resistance lines", lambda d: d["has_sr"] == 1),
              ("trend lines", lambda d: (d["has_trend"] == 1) & (d["has_sr"] == 0)),
              ("lines of H1 and above", lambda d: d["tf"] >= E.TF_CODE["H1"]),
              ("lines below H1", lambda d: d["tf"] < E.TF_CODE["H1"]),
              ("two or more lines together", lambda d: d["n_lines"] >= 2),
              ("Asia (server 01-09)", lambda d: d["hour"] < 9),
              ("London (server 09-15)", lambda d: (d["hour"] >= 9) & (d["hour"] < 15)),
              ("New York (server 15-24)", lambda d: d["hour"] >= 15)]
    for name, f in groups:
        r, p = real[f(real)], plc[f(plc)]
        cells = []
        for s in (1, 2):
            n, m, t = clustered(r[r["setup"] == s], "r")
            _, pm, _ = clustered(p[p["setup"] == s], "r")
            cells.append(f"{m:+.3f} (t {t:+.1f}, n={n}) [{pm:+.3f}]")
        out(f"| {name} | {len(r)} | {cells[0]} | {cells[1]} |")
    out("")
    out("## E. Cost sensitivity (real lines, mean R)")
    out("| Cost USD/oz | Bounce | Break |")
    out("|---|---|---|")
    for cost in (0.0, 0.10, 0.20, 0.40):
        cells = []
        for s in (1, 2):
            r = real[real["setup"] == s]
            cells.append(f"{(r['r'] + (C.COST - cost) / r['risk']).mean():+.3f}")
        out(f"| {cost:.2f} | {cells[0]} | {cells[1]} |")
    out("")
    out("## F. Going WITH the move through the line: enter at the touch bar's close in the direction")
    out("price was travelling, exit 15 or 60 minutes later (no stop, no target), USD per ounce")
    out("| Hold | Real: gross | Real: after cost | Placebo: gross | Real minus placebo (gross) |")
    out("|---|---|---|---|---|")
    for col, name in (("f15", "15 minutes"), ("f60", "60 minutes")):
        rr_ = real.assign(g=-real[col] * real["atr"]); pp_ = plc.assign(g=-plc[col] * plc["atr"])
        rr_["net"] = rr_["g"] - C.COST
        d, t = paired(rr_, pp_, "g")
        out(f"| {name} | {_fmt(*clustered(rr_, 'g'))} | {_fmt(*clustered(rr_, 'net'))} | "
            f"{_fmt(*clustered(pp_, 'g'))} | {d:+.3f} (t {t:+.1f}) |")
    r = real[real["setup"] > 0]
    out("")
    out(f"Typical one-minute bar A: median {real['atr'].median():.2f} USD. Stop distance: median "
        f"{r['risk'].median():.2f} USD. The assumed cost is {C.COST / r['risk'].median():.1%} of the median risk.")


def main(argv=None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    cmd = argv[0] if argv else "train"
    variant = argv[1] if len(argv) > 1 else "all"
    if variant not in VARIANTS:
        print(f"unknown variant {variant!r}; choose from {', '.join(VARIANTS)}")
        return 2
    if cmd == "build":
        m1 = argv[2] if len(argv) > 2 else ROOT / ".cache" / "xau_m1.csv.gz"
        d1 = argv[3] if len(argv) > 3 else ROOT / ".cache" / "xau_d1.csv.gz"
        mode = argv[4] if len(argv) > 4 else "close"
        build(m1, d1, variant, mode)
    elif cmd in ("train", "clean", "holdout", "seen"):
        report(cmd, variant)
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
