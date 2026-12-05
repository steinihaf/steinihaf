# SRTrend_EA — trades the SRTrend indicator's lines on H4 / D1 / W1

`MQL5/Experts/SRTrend_EA.mq5`. A separate EA, not related to LineTouchEA. One file; it
needs no indicator on the chart because it calculates the same lines itself.

> **New and untested.** It has never been compiled or run in MetaTrader, and nothing shows
> that it makes money. Earlier tests of similar "bounce at a line" rules in this repository
> lost slightly after costs. Strategy Tester and demo account first.

## What it does

It calculates the lines of `SRTrend_MT5_v2` (same ZigZag, same support/resistance lines,
same pair of trend lines per timeframe) on H4, D1, W1 and optionally MN1. Once per closed
candle (H4 by default) it checks that candle against the lines that were already there
when the candle opened:

| Event | Trade | Switch |
|---|---|---|
| Candle closes **below a rising** trend line | SELL | `InpTrendBreak` |
| Candle closes **above a falling** trend line | BUY | `InpTrendBreak` |
| Candle reaches a trend line and closes back off it | away from the line | `InpTouchTrend` |
| Candle reaches a support/resistance line and closes back off it | BUY at support, SELL at resistance | `InpTouchSR` |
| Candle closes through a support/resistance line | with the break | `InpSRBreak` (off by default) |

The stop goes 1 ATR beyond the line, the target is 2 times the risk.

## RSI divergence filter (v1.10)

By default a **touch** is traded only when the RSI (14) disagrees with price on the signal
candles:

- **Sell at a line**: the highest high of the last 5 candles is the highest price all the
  way back to an earlier swing high (up to 60 candles back), but the RSI peaked at least
  2 points higher at that earlier swing. Price higher, RSI lower.
- **Buy at a line**: the mirror image. Price lower, RSI higher.

`InpDivFilter` chooses what needs divergence: nothing, touch trades (default), or every
trade including breaks. A traded divergence is marked on the chart with a thick line over
the two highs (orange-red) or under the two lows (lime). Signals that were refused for
lack of divergence are written to the Experts log.

The RSI is measured on the signal candles. To trade divergences you see on a daily chart,
set `InpSignalTF` to D1.

## Inputs

| Input | Default | Meaning |
|---|---|---|
| `InpH4_Lines`, `InpD1_Lines`, `InpW1_Lines`, `InpMN1_Lines` | 2, 2, 2, 0 | How many support/resistance lines of each timeframe (0 = none, max 8) |
| `InpH4_Trend`, `InpD1_Trend`, `InpW1_Trend`, `InpMN1_Trend` | on, on, on, off | Which timeframes' trend lines are traded |
| `InpSignalTF` | H4 | The candles that decide a break or a touch |
| `InpTrendBreak`, `InpSRBreak`, `InpTouchSR`, `InpTouchTrend` | on, off, on, on | What is traded |
| `InpSides` | both | Buy only / sell only / both |
| `InpZoneATR` | 0.15 | Touch: how close price must come to the line, in ATR |
| `InpBreakATR` | 0.10 | Break: how far beyond the line the candle must close, in ATR |
| `InpCooldownBars` | 5 | Candles a line is left alone after it gave a trade |
| `InpDivFilter` | touch trades | Which trades need RSI divergence: off / touch trades / all trades |
| `InpRSIPeriod` | 14 | RSI period |
| `InpDivRecentBars` | 5 | The new high or low must be within this many last candles |
| `InpDivLookback` | 60 | How many candles back the earlier swing may be |
| `InpDivSwing` | 3 | The earlier swing is the highest / lowest of this many candles each side |
| `InpDivMinRSI` | 2.0 | Smallest RSI difference that counts |
| `InpStopATR` / `InpTargetR` | 1.0 / 2.0 | Stop beyond the line (ATR) / target (times the risk) |
| `InpMaxRiskATR` | 3.0 | Skip the trade when the stop would be further away than this |
| `InpMaxHoldBars` | 0 | Close after this many signal candles (0 = off) |
| `InpLotMode`, `InpRiskPercent`, `InpFixedLots` | risk 0.5% | Lot size |
| `InpMaxPositions` | 2 | Most trades open at once |
| `InpDailyLossPercent` | 2 | No new trades after losing this much in a day |
| `InpTradingOn` | true | false = signals are logged and drawn, no orders |

## Install and check

1. Copy `SRTrend_EA.mq5` to `MQL5\Experts`, open it in MetaEditor, press F7.
2. Put it on a chart (any timeframe; H4 is convenient) of a **hedging** account.
3. Put `SRTrend_MT5_v2` on the same chart. The EA's lines are named `SRT_...` (dotted
   horizontal lines, dashed trend lines). With the same line counts they should lie on the
   indicator's lines.
4. Strategy Tester: model "Every tick" or "1 minute OHLC". The tester loads history only
   from 1 January of the year before the start date, so weekly lines in a test can differ
   from the live chart; start with H4 and D1 only if they do.

## Known limits

- A trend line is followed in bars of its own timeframe. On a chart of another timeframe
  MetaTrader draws the same two anchors slightly differently, so a break can be a few
  points away from where the drawn line appears.
- One candle that gives a buy and a sell signal at the same time is skipped.
- Tested here: the line calculation against a port of the indicator, the RSI and the
  divergence test against Python references
  (`python3 tools/ea_core_test/run_srtrend_ea.py`) and the syntax. Not tested: everything
  that needs MetaTrader.
