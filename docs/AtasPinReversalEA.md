# AtasPinReversalEA — ATAS reversal volume + pin bar, traded inside the same bar

The EA sends a market order **while the signal bar is still open**. It does not wait for
the bar to close and it never enters at the next bar's open.

```
ATAS/Mt5BridgeExporter.cs               ATAS indicator: writes the chart's bars (with the forming one) to a file
ATAS/Mt5BridgeExporter.csproj           project file that builds it
ATAS/Mt5BridgeExporter.dll              the built indicator, ready to copy into ATAS
MQL5/Experts/AtasPinReversalEA.mq5      MetaTrader 5 Expert Advisor: reads the file and trades
```

```
ATAS chart ──► Mt5BridgeExporter ──► Common\Files\atas_bridge.csv ──► AtasPinReversalEA ──► order
              (every ~200 ms)                                       (polled every 200 ms + every tick)
```

ATAS and MetaTrader 5 must run on the same Windows PC.

## The signal

Both parts are checked on the bar that is still forming, for a buy and for a sell:

**1. Reversal volume** (ATAS data; every rule can be switched off)

| Rule | Buy | Input |
|------|-----|-------|
| Volume spike | bar volume ≥ 1.5 × the average of the 20 ATAS bars before it | `InpVolSpikeMult`, `InpVolAvgBars` |
| Wick volume | ≥ 30 % of the bar's volume traded below the body, in the rejection wick | `InpWickVolMinPct` |
| Delta rule (default *Turn*) | delta has come back from its lowest point inside the bar by ≥ 10 % of the volume (sellers pushed, buyers took it back) | `InpDeltaMode`, `InpDeltaMinPct` |

A sell is the mirror image (upper wick, delta falling back from its high). Other delta
rules: *Confirm* (bar delta points in the trade direction), *Absorption* (the aggressive
flow inside the wick was against the trade and price still left the wick), *Off*.

**2. Pin bar** — rejection wick ≥ 60 % of the range, body ≤ 35 %, opposite wick ≤ 25 %,
range ≥ 0.5 × ATR(14). `InpPinSource` picks the candle: the ATAS candle (default), the
MetaTrader candle, or both. `InpPinSweepBars` can also require the wick to exceed the
previous N bars.

**Entry** — as soon as both line up in the same direction and at least
`InpMinBarElapsedPct` (default 50 %) of the bar's time has passed, the EA buys at the Ask
or sells at the Bid. Set it to 0 to enter at the first moment, or to 90 to enter just
before the close. One trade per bar; a restart inside a bar that already traded does not
trade it again.

A forming bar can still change after the entry: a bar that looks like a pin bar at 60 % of
its time can close as something else. That is the price of entering on the same bar; a
higher `InpMinBarElapsedPct` reduces it.

**Exits** — stop-loss beyond the pin bar's wick (`InpSLBufferPoints`, plus the spread for
sells), take-profit at `InpTPRiskReward` × the risk (default 2), optional break-even after
`InpBreakEvenR` × the risk. Lot size risks `InpRiskPercent` of the balance over the stop
distance, or uses `InpFixedLots`.

## Install

### ATAS side

1. Copy the built `ATAS/Mt5BridgeExporter.dll` to `Documents\ATAS\Indicators` and restart
   ATAS (or use *Add custom indicator* in the indicators window). It was built against
   ATAS 8.0.16.387; an older ATAS must be updated first. To build it yourself, with ATAS
   and the .NET 10 SDK installed: `dotnet build ATAS/Mt5BridgeExporter.csproj -c Release`.
2. Open a **time-based** chart of the instrument, in the **same timeframe** as the
   MetaTrader chart, and add the indicator **MT5 Bridge Exporter**.
3. Settings: `File name` (default `atas_bridge.csv`; use one name per instrument),
   `Folder` (empty = `%APPDATA%\MetaQuotes\Terminal\Common\Files`), `Bars to export` (150),
   `Write interval (ms)` (200), `Write history file` (on) and `History file name`
   (`atas_history.csv`) for backtests.

### MetaTrader side

1. Copy the compiled `MQL5/Experts/AtasPinReversalEA.ex5` to `<data folder>\MQL5\Experts\`
   (or copy the `.mq5` and compile it in MetaEditor with F7), restart MetaTrader or
   refresh the Navigator, and drag the EA onto the chart. Allow algo trading.
2. `InpAtasFile` must be the exporter's file name.
3. Start with `InpTradeMode = Signal only`: the EA then draws arrows and alerts and sends
   no orders. The panel on the chart shows, for buy and sell, which of the four conditions
   are met right now, so the thresholds can be tuned to what you call a signal.

## Backtesting

A backtest needs ATAS data for every bar of the test period. The exporter writes it to a
second file, `atas_history.csv`, next to the live one: every finished bar loaded on the ATAS
chart, written once when the chart has loaded and extended as bars close.

1. **ATAS**: open the chart in the timeframe you will test and set its history to reach back
   to the first test day (for a test from 1 January, load the days since 1 January). Add
   **MT5 Bridge Exporter** with `Write history file` on. Loading months of one-minute
   footprint data takes ATAS a while, and the first write of the file can freeze the chart for
   a moment. The file is in MetaTrader's *File → Open Common Data Folder → Files*.
2. **MetaTrader**: in the Strategy Tester pick the EA, the symbol, the **same timeframe**, the
   dates, and the modelling *Every tick based on real ticks* (or *Every tick*). *Open prices
   only* cannot work: the EA enters late inside the bar.
3. **Time zone**: `InpTesterZone` tells the EA the broker's server time during the test. The
   default, UTC+2 with UTC+3 in US summer time, fits most forex brokers. Use *Fixed* with
   `InpManualShiftMinutes` for anything else.
4. The tester's **Journal** shows `history: N ATAS bars ... server time <from> .. <to>` at the
   start and `test summary: N bars, N with ATAS data, N signals, N trades` at the end. If
   "with ATAS data" is 0, the test dates lie outside the history range or the time zone is wrong.

Why it is an approximation: the history file holds each bar's **final** volume and delta,
while live the EA sees them build. To keep the test from looking far ahead, entries in the
tester wait until `InpTesterMinElapsedPct` (default 90 %) of the bar has passed. Live results
will differ, because live the entry can come earlier and on a bar that later changes shape.

## What the panel tells you

| Message | Meaning |
|---------|---------|
| `cannot open Common\Files\...` | The exporter is not running or writes somewhere else. |
| `TIMEFRAME MISMATCH` | The ATAS chart and the MetaTrader chart use different bar lengths (or the ATAS chart is not time-based). |
| `ATAS data is N s old` | No write for longer than `InpMaxDataAgeSec`. The exporter writes when a trade prints, so this also shows in a dead market. |
| `No ATAS row for the bar that opened ...` | Bar times do not line up; see below. |

### Bar times

The EA matches the ATAS bar and the MetaTrader bar by open time. In *Auto* mode it takes
ATAS bar times as UTC and adds the broker server's UTC offset, which it measures from the
terminal. If the panel keeps reporting that no row matches, compare the two times it
prints, set `InpTimeMode = Manual` and put the difference (server time minus ATAS time, in
minutes) in `InpManualShiftMinutes`.

## Limits

* The two platforms usually show different feeds (for example a futures contract in ATAS
  and a CFD in MetaTrader). Volume and delta come from ATAS, the order and the stop use
  MetaTrader prices. With `InpPinSource = ATAS candle` the shape is judged on the candle
  the volume belongs to; pick *Both* if the two candles must agree.
* Wick volume needs footprint (cluster) data in ATAS. Without it the wick columns are 0
  and the wick-volume rule never passes; set `InpWickVolMinPct = 0` in that case.
* Strategy Tester results are an approximation; see *Backtesting* above for why.
* The EA compiles in MetaEditor with 0 errors and 0 warnings, and a compiled
  `MQL5/Experts/AtasPinReversalEA.ex5` is in the repository (built with the MetaEditor
  from MetaQuotes' February 2025 package). It has not been run on a chart; start in
  *Signal only* mode.
* The ATAS exporter builds against the real `ATAS.Indicators.dll` (8.0.16.387) with 0 errors
  and 0 warnings, and the built `ATAS/Mt5BridgeExporter.dll` is in the repository. It has
  not been loaded in ATAS itself; the first run on a chart is the real test.
