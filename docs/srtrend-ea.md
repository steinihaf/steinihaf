# SRTrend_EA — trades the SRTrend indicator's lines

`MQL5/Experts/SRTrend_EA.mq5`, version 1.20. A separate EA, not related to LineTouchEA.
One file; it needs no indicator on the chart because it calculates the same lines itself.

> **New and untested.** It has never been compiled or run in MetaTrader, and nothing shows
> that it makes money. Earlier tests of similar "bounce at a line" rules in this repository
> lost slightly after costs. Strategy Tester and demo account first.

## What it does

It calculates the lines of `SRTrend_MT5_v2` (same ZigZag, same support/resistance lines,
same pair of trend lines per timeframe). Once per closed signal candle (H4 by default) it
checks that candle against the lines that were already there when the candle opened:

| Event | Trade | Switch |
|---|---|---|
| Candle closes **below a rising** trend line | SELL | `InpTrendBreak` |
| Candle closes **above a falling** trend line | BUY | `InpTrendBreak` |
| Candle reaches a trend line and closes back off it | away from the line | `InpTouchTrend` |
| Candle reaches a support/resistance line and closes back off it | BUY at support, SELL at resistance | `InpTouchSR` |
| Candle closes through a support/resistance line | with the break | `InpSRBreak` (off by default) |

## Timeframes

Every timeframe M5, M15, H1, H4, D1, W1, MN1 has three inputs:

- `Inp<TF>_SR` on/off and `Inp<TF>_Lines` (1 to 8): its support/resistance lines;
- `Inp<TF>_Trend` on/off: its trend lines.

Defaults: H4, D1 and W1 on with 2 lines each and trend lines on; the rest off.
`InpSignalTF` is the candle size that decides a break or a touch.
`InpMaxPositions` is the most trades open at the same time.

## Filters (each has its own switch)

| Filter | Rule | Main inputs |
|---|---|---|
| RSI divergence | Sell: price at a new high, RSI lower than at an earlier swing high. Buy: the mirror image. Applies to touch trades, all trades, or is off. | `InpDivFilter`, `InpRSI_TF`, `InpRSIPeriod` |
| OBV | Buy only when on-balance volume is above its average, sell only when below. | `InpOBV_On`, `InpOBV_TF`, `InpOBV_MAPeriod` |
| USDX | Dollar "up" = USDX closed above its average. Dollar up: only buys on USDxxx, only sells on xxxUSD (and gold). Dollar down: the opposite. Does nothing on symbols without USD. | `InpUSDX_On`, `InpUSDX_Symbol`, `InpUSDX_TF`, `InpUSDX_MAPeriod` |
| Value area | The previous day's (or week's) volume profile from tick volume: POC and the area holding 70% of the volume. Touch trades: buy only below the POC, sell only above. Break trades: buy only above, sell only below. | `InpVA_Filter`, `InpVA_Period`, `InpVA_Percent` |

`InpRSI_TF` and `InpOBV_TF` set to "current" mean "same as the signal candles".
`InpVA_Lines` additionally trades value area high and low like support/resistance lines.
A signal refused by a filter is written to the Experts log with the reason.

## Stop loss, take profit, break-even, trailing

| Input | Choices |
|---|---|
| `InpStopMode` | Beyond the line by `InpStopATR` x ATR (default) / `InpStopPips` from the entry / just beyond the signal candle's high or low (+ `InpStopBufferPips`) |
| `InpTargetMode` | None / `InpTargetR` x risk (default) / `InpTargetPips` / the next higher high (buy) or lower low (sell) of the signal candles |
| `InpBE_On` | After `InpBE_TriggerPips` of profit the stop goes to entry + `InpBE_LockPips` |
| `InpTrailMode` | Off / follow the price at `InpTrailDistancePips` once `InpTrailStartPips` in profit / behind the low or high of the last `InpTrailCandles` signal candles |
| `InpMaxHoldBars` | Close after this many signal candles (0 = off) |

`InpPipPoints` is the number of points in one pip (10 on 5- and 3-digit symbols).
`InpMaxRiskATR` skips a trade whose stop would be too far away (0 = off).
With the "next high / low" target, a swing closer than `InpTargetMinR` x risk is passed
over; if none is found the `InpTargetR` target is used.

## Install and check

1. Copy `SRTrend_EA.mq5` to `MQL5\Experts`, open it in MetaEditor, press F7.
2. Put it on a chart of a **hedging** account.
3. Put `SRTrend_MT5_v2` on the same chart. The EA's lines are named `SRT_...` (dotted
   horizontal lines, dashed trend lines). With the same line counts they should lie on the
   indicator's lines.
4. Strategy Tester: model "Every tick" or "1 minute OHLC". The tester loads history only
   from 1 January of the year before the start date, so weekly lines in a test can differ
   from the live chart. The USDX filter needs the tester to load the dollar-index symbol
   too, which it does by itself.

## Known limits

- A trend line is followed in bars of its own timeframe. On a chart of another timeframe
  MetaTrader draws the same two anchors slightly differently, so a break can be a few
  points away from where the drawn line appears.
- One candle that gives a buy and a sell signal at the same time is skipped.
- The value area uses tick volume (forex has no real volume) in 120 price rows.
- Every filter that is switched on must agree, so several filters together leave few trades.
- Tested here: all the arithmetic (lines, RSI, divergence, OBV, value area, targets, stop,
  break-even, trailing) against Python references
  (`python3 tools/ea_core_test/run_srtrend_ea.py`) and the syntax. Not tested: everything
  that needs MetaTrader - reading bars, the dollar-index symbol, sending and changing orders.
