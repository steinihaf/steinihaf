# SRBreak60_EA — the "60-minute break-through" Expert Advisor

`MQL5/Experts/SRBreak60_EA.mq5`, for XAUUSD on an M1 chart.

> **Research EA, not a proven system.** On the only clean stretch of test data the rule
> made about +0.17 USD per ounce per trade before costs, which is not statistically
> reliable and is smaller than a typical spread plus commission. Use the Strategy Tester
> and a demo account. See `scanner/goldscalp/README.md` for the evidence.

## What it does

1. It draws the same support/resistance lines as your `SRTrend_MT5_v2` indicator: the
   same ZigZag, the newest pivot skipped, then the newest **2** lines of each timeframe
   (M15, H1, H4, D1). No trend lines. Weekly and monthly lines are off by default: the
   Strategy Tester loads too little weekly and monthly history to reproduce them, and in
   the test data they were never close enough to price to be touched.
2. On every closed one-minute candle it looks for a **fresh touch**: price stayed away from
   a line for the previous 10 candles and this candle reached it. Only lines that were
   already on the chart when the candle opened count.
3. It trades **with the move**: price came down onto a line -> SELL; price came up onto a
   line -> BUY. Lines of several timeframes at the same price make one trade.
4. It closes the trade **60 minutes** later. A wide protective stop (15 times the size of
   a typical one-minute candle) is there for runaway moves only.

## Inputs worth knowing

| Input | Default | Meaning |
|---|---|---|
| `InpLinesPerTF` | 2 | Lines per timeframe, like the indicator's "how many lines" |
| `InpUseM5` ... `InpUseMN1` | M15, H1, H4, D1 on | Which timeframes' lines are used |
| `InpMinBars` | 200 | A timeframe's lines are used only once it has this much history |
| `InpHoldMinutes` | 60 | Minutes until the trade is closed |
| `InpStopA` | 15 | Protective stop in candle sizes; 0 = none (not advised) |
| `InpLotMode` / `InpFixedLots` | fixed 0.01 | Lot size; the alternative is risk % over the stop |
| `InpMaxPositions` | 3 | Most trades open at once |
| `InpMaxSpreadPoints` | 40 | No entry above this spread |
| `InpFirstEntry` / `InpLastEntry` / `InpForceClose` | 01:10 / 22:50 / 23:50 | Server-time trading window |
| `InpDailyLossPercent` | 2 | No new trades after losing this much in a day |
| `InpTradingOn` | true | false = log and draw signals, send nothing |
| `InpDrawLines` | true | Draw the lines the EA uses (names start with `B60_`) |

## Install

1. Copy `SRBreak60_EA.mq5` into `MQL5\Experts\` (MetaTrader: File > Open Data Folder).
2. Open it in MetaEditor and press **F7**. It needs no other files.
3. Send a screenshot if the compile shows errors: the file has only been syntax-checked on
   Linux, never compiled in MetaEditor.

## Check the lines first

Put the EA on an XAUUSD **M1** chart with `InpTradingOn = false`. Add your indicator to the
same chart with every "how many lines" input set to 2, trend lines off, and the W1 and MN1
lines switched off. The EA's dotted `B60_` lines should sit exactly on the indicator's lines. If they do not, stop and send a
screenshot.

## Strategy Tester

| Setting | Value |
|---|---|
| Symbol / timeframe | XAUUSD, M1 |
| Modelling | "Every tick based on real ticks" (or "1 minute OHLC" for a fast first look) |
| Period | as long as your broker has ticks for; start with the last 12 months |
| Deposit / leverage | your account's |
| Delays | Random delay |

"Open prices only" does not work with this EA. Two defaults make the EA take slightly
fewer trades than the rule that was measured: the cap of 3 open trades drops about 5% of
them, and with the fixed 0.01 lot the 2% daily loss stop starts to bite on deposits below
about 10,000. For a like-for-like test set `InpMaxPositions = 8`, `InpDailyLossPercent = 0`. The result of interest is the average
profit per trade after the tester's real spread and commission, and whether it holds in
each half of the period. Send the report (Backtest tab > right-click > Report).

## What has been verified

* The EA's arithmetic (ZigZag, line selection, touch test, grouping) is compiled and run by
  `tools/ea_core_test/run.py`: identical to the Python study on 400 random cases and on
  100,000 real one-minute candles.
* Its use of MetaTrader (reading bars, orders, exits) could only be reviewed by reading:
  two independent reviewers found no compile error or wrong terminal call, and the
  robustness gaps they found (old candles after a gap, partly loaded history, stop-loss
  closes missing from the daily loss count, netting accounts) are fixed.
* It needs a **hedging** account (one position per trade); on a netting account it logs
  the reason and opens nothing.
