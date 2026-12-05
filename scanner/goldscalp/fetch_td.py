"""Download one-minute XAU/USD bars from Twelve Data into a single compressed CSV.

    python -m goldscalp.fetch_td --start 2024-01-01 --out .cache/xau_m1.csv.gz

Pages backwards 5000 bars at a time, paced for the free plan's 8 requests a minute, and
keeps every page on disk so an interrupted download resumes where it stopped.
The API key is read from TWELVEDATA_API_KEY (or injected by a network proxy).
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import time
from pathlib import Path

import pandas as pd

URL = "https://api.twelvedata.com/time_series"


def fetch_page(session, symbol: str, end: pd.Timestamp | None, key: str) -> list[dict]:
    params = {"symbol": symbol, "interval": "1min", "outputsize": 5000, "timezone": "UTC", "order": "desc"}
    if end is not None:
        params["end_date"] = end.strftime("%Y-%m-%d %H:%M:%S")
    for attempt in range(6):
        try:
            r = session.get(URL, params=params, headers={"Authorization": f"apikey {key}"}, timeout=60)
            payload = r.json()
        except Exception as exc:                       # network trouble: back off and retry
            print(f"  retry after error: {exc}", file=sys.stderr)
            time.sleep(5 * (attempt + 1))
            continue
        if payload.get("status") == "ok":
            return payload.get("values") or []
        code = payload.get("code")
        if code == 429:                                # minute quota used: wait for the next minute
            time.sleep(62)
            continue
        if code == 400 and "No data" in str(payload.get("message")):
            return []
        raise RuntimeError(f"Twelve Data error {code}: {payload.get('message')}")
    raise RuntimeError("Twelve Data: gave up after repeated failures")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--symbol", default="XAU/USD")
    ap.add_argument("--start", required=True, help="oldest date wanted, YYYY-MM-DD")
    ap.add_argument("--out", required=True)
    ap.add_argument("--per-minute", type=float, default=7.5)
    args = ap.parse_args(argv)

    import requests
    out = Path(args.out)
    pages = out.parent / (out.name + ".pages")
    pages.mkdir(parents=True, exist_ok=True)
    start = pd.Timestamp(args.start)
    key = os.environ.get("TWELVEDATA_API_KEY") or "set-by-proxy"
    session = requests.Session()
    gap = 60.0 / args.per_minute

    done = sorted(pages.glob("*.json"))
    end = None
    if done:                                           # resume below the oldest page already saved
        oldest = min(json.loads(p.read_text())[-1]["datetime"] for p in done)
        end = pd.Timestamp(oldest) - pd.Timedelta(minutes=1)
    n = len(done)
    while end is None or end > start:
        t0 = time.time()
        values = fetch_page(session, args.symbol, end, key)
        if not values:
            break
        n += 1
        (pages / f"{n:05d}.json").write_text(json.dumps(values))
        oldest = pd.Timestamp(values[-1]["datetime"])
        print(f"page {n}: {values[-1]['datetime']} .. {values[0]['datetime']} ({len(values)} bars)", flush=True)
        if len(values) < 100:
            break
        end = oldest - pd.Timedelta(minutes=1)
        time.sleep(max(0.0, gap - (time.time() - t0)))

    rows = [v for p in sorted(pages.glob("*.json")) for v in json.loads(p.read_text())]
    df = pd.DataFrame(rows)
    df["time"] = pd.to_datetime(df.pop("datetime"))
    df = df.astype({c: float for c in ("open", "high", "low", "close")})
    df = df[["time", "open", "high", "low", "close"]].drop_duplicates("time").sort_values("time")
    df = df[df["time"] >= start]
    df.to_csv(out, index=False, compression="gzip")
    print(f"wrote {len(df)} bars, {df['time'].iloc[0]} .. {df['time'].iloc[-1]} -> {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
