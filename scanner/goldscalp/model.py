"""Stage 2: can a model learn WHICH touches of the indicator's lines to trade?

    python -m goldscalp.model train [variant]     walk-forward on the development period, picks the rule
    python -m goldscalp.model holdout [variant]   applies the frozen model and rule to the untouched period

This is meta-labelling: the indicator proposes (a line was touched), a gradient-boosted
tree model disposes (take it or skip it). Every feature is known at the close of the touch
bar. The model and its threshold are chosen on the development period only.
"""
from __future__ import annotations

import pickle
import sys

import numpy as np
import pandas as pd

from . import bars as B
from . import config as C
from . import events as E
from . import study as S

FEATURES = ["setup", "tf", "n_lines", "n_tfs", "has_sr", "has_trend", "rank", "risk_atr", "close_dist",
            "penetration", "bar_range", "vol_ratio", "hour_sin", "hour_cos", "dow", "mins_open",
            "mom5", "mom15", "mom60", "mom240", "ema240", "ema1380", "room_day", "back_day",
            "level_age", "touch_no", "room_line", "back_line"]
THRESHOLDS = (0.40, 0.45, 0.50, 0.55, 0.60)     # candidate minimum win probabilities
MIN_SELECTED = 300                             # a rule must keep at least this many trades
PARAMS = dict(n_estimators=300, learning_rate=0.03, num_leaves=15, min_child_samples=200,
              subsample=0.8, subsample_freq=1, colsample_bytree=0.8, reg_lambda=5.0,
              random_state=7, n_jobs=4, verbose=-1)


class LineBook:
    """Every line the indicator showed at a given one-minute bar."""

    def __init__(self, snaps, m1: B.M1):
        self.snaps, self.time = snaps, m1.time
        self.vf = {tf: np.asarray(s.valid_from) for tf, s in snaps.items()}

    def prices(self, t: int) -> np.ndarray:
        out = []
        for tf, s in self.snaps.items():
            k = int(np.searchsorted(self.vf[tf], t, side="right")) - 1
            if k < 0:
                continue
            out.extend(p for _, p in s.sr[k])
            for line in (s.dn[k], s.up[k]):
                if line is None or line[0] < self.time[0]:
                    continue
                i_old = int(np.searchsorted(self.time, line[0])); i_new = int(np.searchsorted(self.time, line[2]))
                if i_new > i_old:
                    out.append(line[1] + (line[3] - line[1]) * (t - i_old) / (i_new - i_old))
        return np.asarray(out)


def features(ev: pd.DataFrame, m1: B.M1, atr: np.ndarray, snaps) -> pd.DataFrame:
    """One row per tradable touch. Uses bars up to and including the touch bar only."""
    ev = ev[ev["setup"] > 0].copy()
    t = ev["t"].to_numpy()
    d = ev["dir"].to_numpy(float)
    side = ev["side"].to_numpy(float)
    c = pd.Series(m1.c)
    a = atr[t]
    idx = pd.DatetimeIndex(m1.time)
    day = idx.normalize()
    day_hi = pd.Series(m1.h).groupby(day).cummax().to_numpy()
    day_lo = pd.Series(m1.l).groupby(day).cummin().to_numpy()
    mins_open = pd.Series(1, index=range(len(m1))).groupby(day).cumsum().to_numpy()
    vol_day = pd.Series(atr).rolling(1380, min_periods=300).mean().to_numpy()
    X = pd.DataFrame(index=ev.index)
    for col in ("setup", "tf", "n_lines", "n_tfs", "has_sr", "has_trend", "rank"):
        X[col] = ev[col].to_numpy()
    X["risk_atr"] = ev["risk"].to_numpy() / a
    X["close_dist"] = side * (m1.c[t] - ev["price"].to_numpy()) / a
    wick = np.where(side > 0, m1.l[t], m1.h[t])
    X["penetration"] = side * (ev["price"].to_numpy() - wick) / a
    X["bar_range"] = (m1.h[t] - m1.l[t]) / a
    X["vol_ratio"] = a / vol_day[t]
    hour = idx.hour.to_numpy()[t] + idx.minute.to_numpy()[t] / 60.0
    X["hour_sin"], X["hour_cos"] = np.sin(2 * np.pi * hour / 24), np.cos(2 * np.pi * hour / 24)
    X["dow"] = idx.weekday.to_numpy()[t]
    X["mins_open"] = mins_open[t]
    for k in (5, 15, 60, 240):
        X[f"mom{k}"] = d * (c - c.shift(k)).to_numpy()[t] / a
    for span in (240, 1380):
        X[f"ema{span}"] = d * (m1.c - c.ewm(span=span, adjust=False).mean().to_numpy())[t] / a
    X["room_day"] = np.where(d > 0, day_hi[t] - m1.c[t], m1.c[t] - day_lo[t]) / a
    X["back_day"] = np.where(d > 0, m1.c[t] - day_lo[t], day_hi[t] - m1.c[t]) / a
    X["level_age"] = np.log1p(np.maximum(m1.time[t] - ev["level_time"].to_numpy(), 0) / 6e10)
    X["touch_no"] = ev.groupby(["tf", "kind", "level_time"]).cumcount().to_numpy()
    book = LineBook(snaps, m1)
    room = np.full(len(ev), 50.0); back = np.full(len(ev), 50.0)
    for i, (ti, di, ai) in enumerate(zip(t, d, a)):
        gap = (book.prices(int(ti)) - m1.c[ti]) * di / ai
        ahead = gap[gap > 0.5]; behind = -gap[gap < -0.5]
        if len(ahead):
            room[i] = min(50.0, ahead.min())
        if len(behind):
            back[i] = min(50.0, behind.min())
    X["room_line"], X["back_line"] = room, back
    return X[FEATURES]


def dataset(which_lines: str = "real", seed: int = 1, variant: str = "all"):
    data = S.load(variant)
    snaps = S.load_snaps(expect=data)
    m1 = B.load_m1(data["m1_path"])
    atr = E.atr_m1(m1)
    ev = data["real"] if which_lines == "real" else data["placebo"][data["placebo"]["seed"] == seed]
    ev = ev[ev["setup"] > 0].sort_values("t").reset_index(drop=True)
    X = features(ev, m1, atr, snaps)
    return ev, X


def _fit(X, y):
    import lightgbm as lgb
    return lgb.LGBMClassifier(**PARAMS).fit(X, y)


def walk_forward(ev: pd.DataFrame, X: pd.DataFrame) -> pd.Series:
    """Out-of-fold win probabilities: each quarter predicted by a model fit on earlier quarters."""
    q = ev["time"].dt.to_period("Q")
    quarters = sorted(q.unique())
    oof = pd.Series(np.nan, index=ev.index)
    for k in range(2, len(quarters)):
        te = (q == quarters[k]).to_numpy()
        # purge: drop training trades still open when the test quarter starts
        cut = ev.loc[te, "time"].min() - pd.Timedelta(minutes=C.MAX_HOLD_MINUTES + 5)
        tr = ((q < quarters[k]) & (ev["time"] < cut)).to_numpy()
        if tr.sum() < 2000 or te.sum() == 0:
            continue
        model = _fit(X[tr], (ev.loc[tr, "r"] > 0).astype(int))
        oof[te] = model.predict_proba(X[te])[:, 1]
    return oof


def pick_threshold(ev: pd.DataFrame, prob: pd.Series, out=print):
    best = None
    out("| Min. win probability | Trades kept | Mean R | t (by day) |")
    out("|---|---|---|---|")
    for th in THRESHOLDS:
        sel = ev[(prob >= th).to_numpy()]
        n, mean, tstat = S.clustered(sel, "r")
        out(f"| {th:.2f} | {n} | {mean:+.3f} | {tstat:+.1f} |")
        if n >= MIN_SELECTED and (best is None or mean > best[1]):
            best = (th, mean, tstat, n)
    return best


def train(variant="all", out=print):
    ev_all, X_all = dataset("real", variant=variant)
    tr = ((ev_all["time"] >= C.WARMUP_END) & (ev_all["time"] < C.TRAIN_END)).to_numpy()
    ev, X = ev_all[tr].reset_index(drop=True), X_all[tr].reset_index(drop=True)
    out(f"# Stage 2 [{variant}] - development period: {len(ev)} tradable touches")
    n, mean, t = S.clustered(ev, "r")
    out(f"Taking every touch: mean R {mean:+.3f} (t {t:+.1f}).")
    out("")
    out("## Walk-forward (each quarter predicted from earlier quarters only)")
    oof = walk_forward(ev, X)
    have = oof.notna().to_numpy()
    n0, m0, t0 = S.clustered(ev[have], "r")
    out(f"Quarters with predictions: {have.sum()} touches, every touch taken: {m0:+.3f} (t {t0:+.1f}).")
    best = pick_threshold(ev[have], oof[have], out)
    out("")
    rng = np.random.default_rng(11)
    shuffled = ev.copy()
    shuffled["r"] = rng.permutation(ev["r"].to_numpy())
    oof_s = walk_forward(shuffled, X)
    out("Control - the same procedure with the outcomes shuffled (should show nothing):")
    pick_threshold(ev[have], oof_s[have], out)
    model = _fit(X, (ev["r"] > 0).astype(int))
    imp = pd.Series(model.booster_.feature_importance("gain"), index=FEATURES).sort_values(ascending=False)
    out("")
    out("Features by gain: " + ", ".join(f"{k} {v / imp.sum():.0%}" for k, v in imp.head(8).items()))
    frozen = {"model": model, "threshold": best[0] if best else None, "walk_forward": best}
    with open(S.CACHE / f"model_{variant}.pkl", "wb") as f:
        pickle.dump(frozen, f)
    out("")
    if best is None:
        out("No threshold kept enough trades. Nothing to take to the holdout.")
    else:
        out(f"Frozen rule: take a touch when the model's win probability is at least {best[0]:.2f} "
            f"(walk-forward: {best[3]} trades, mean R {best[1]:+.3f}, t {best[2]:+.1f}).")
    return frozen


def holdout(variant="all", out=print):
    with open(S.CACHE / f"model_{variant}.pkl", "rb") as f:
        frozen = pickle.load(f)
    if frozen["threshold"] is None:
        out("No frozen rule: nothing to test.")
        return
    out(f"# Stage 2 [{variant}] - holdout, frozen rule: win probability >= {frozen['threshold']:.2f}")
    out("| Lines | Period | Every touch: mean R | Model's picks: trades | Mean R | t (by day) | Win rate |")
    out("|---|---|---|---|---|---|---|")
    for lines in ("real", "placebo"):
        ev_all, X_all = dataset(lines, variant=variant)
        for which in ("holdout", "seen"):
            m = S.period(ev_all, which).index
            ev, X = ev_all.loc[m], X_all.loc[m]
            if len(ev) == 0:
                continue
            p = frozen["model"].predict_proba(X)[:, 1]
            sel = ev[p >= frozen["threshold"]]
            _, m_all, _ = S.clustered(ev, "r")
            n, mean, t = S.clustered(sel, "r")
            win = (sel["r"] > 0).mean() if len(sel) else float("nan")
            out(f"| {lines} | {which} | {m_all:+.3f} | {n} | {mean:+.3f} | {t:+.1f} | {win:.0%} |")


def main(argv=None) -> int:
    cmd = list(sys.argv[1:] if argv is None else argv) or ["train"]
    variant = cmd[1] if len(cmd) > 1 else "all"
    if cmd[0] == "train":
        train(variant)
    elif cmd[0] == "holdout":
        holdout(variant)
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
