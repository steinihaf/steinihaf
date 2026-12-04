"""Export XAUUSD one-minute and daily bars from YOUR MetaTrader 5 terminal (Windows).

    py -3.14 -m goldscalp.export_mt5                 from 2024-01-01 to now
    py -3.14 -m goldscalp.export_mt5 --start 2023-01-01

Writes export\\xauusd_m1_server.csv.gz, export\\xauusd_d1_server.csv.gz and export\\symbol.json
next to the scanner folder's code. It only reads price history: no orders, no account data
beyond the server name. MetaTrader must be open and logged in.

If it reports few bars, raise the limit in MetaTrader: Tools > Options > Charts >
"Max bars in chart" = Unlimited, restart MetaTrader, and run this again.
"""
from __future__ import annotations

import argparse
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pandas as pd

ROOT = Path(__file__).resolve().parent.parent


def find_symbol(mt5, wanted: str) -> str:
    for name in (wanted, "GOLD"):
        if mt5.symbol_info(name) is not None:
            return name
    names = [s.name for s in (mt5.symbols_get(f"{wanted}*") or [])]
    if not names:
        raise SystemExit(f"{wanted} was not found at this broker")
    return min(names, key=len)


def frame(rates) -> pd.DataFrame:
    df = pd.DataFrame(rates)
    df["time"] = pd.to_datetime(df["time"], unit="s")       # the broker's server clock
    return df[["time", "open", "high", "low", "close", "tick_volume", "spread"]]


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--symbol", default="XAUUSD")
    ap.add_argument("--start", default="2024-01-01")
    args = ap.parse_args(argv)

    import MetaTrader5 as mt5
    if not mt5.initialize():
        raise SystemExit(f"MetaTrader 5 is not reachable: {mt5.last_error()}")
    name = find_symbol(mt5, args.symbol)
    mt5.symbol_select(name, True)
    info = mt5.symbol_info(name)
    out = ROOT / "export"
    out.mkdir(exist_ok=True)

    start = datetime.strptime(args.start, "%Y-%m-%d").replace(tzinfo=timezone.utc)
    end = datetime.now(timezone.utc) + timedelta(days=1)
    parts, cur = [], start
    while cur < end:                                        # month by month keeps each request small
        nxt = min(cur + timedelta(days=31), end)
        rates = mt5.copy_rates_range(name, mt5.TIMEFRAME_M1, cur, nxt)
        got = 0 if rates is None else len(rates)
        print(f"  {cur:%Y-%m-%d} .. {nxt:%Y-%m-%d}: {got} bars")
        if got:
            parts.append(frame(rates))
        cur = nxt
    if not parts:
        raise SystemExit("No one-minute bars came back. See the note about 'Max bars in chart'.")
    m1 = pd.concat(parts).drop_duplicates("time").sort_values("time")
    m1.to_csv(out / "xauusd_m1_server.csv.gz", index=False, compression="gzip")

    daily = mt5.copy_rates_from_pos(name, mt5.TIMEFRAME_D1, 0, 20000)
    if daily is None or len(daily) == 0:
        daily = mt5.copy_rates_from_pos(name, mt5.TIMEFRAME_D1, 0, 5000)
    d1 = frame(daily)
    d1.to_csv(out / "xauusd_d1_server.csv.gz", index=False, compression="gzip")

    account = mt5.account_info()
    meta = {"symbol": name, "server": account.server if account else None, "digits": info.digits,
            "point": info.point, "contract_size": info.trade_contract_size,
            "volume_min": info.volume_min, "volume_step": info.volume_step,
            "stops_level_points": info.trade_stops_level, "spread_now_points": info.spread,
            "m1_bars": len(m1), "m1_first": str(m1["time"].iloc[0]), "m1_last": str(m1["time"].iloc[-1]),
            "d1_bars": len(d1), "d1_first": str(d1["time"].iloc[0])}
    (out / "symbol.json").write_text(json.dumps(meta, indent=1))
    print(f"\n{len(m1)} one-minute bars, {m1['time'].iloc[0]} .. {m1['time'].iloc[-1]}")
    print(f"{len(d1)} daily bars from {d1['time'].iloc[0].date()}")
    print(f"Files are in {out}. Send the three files in that folder.")
    mt5.shutdown()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
