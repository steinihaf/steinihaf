# goldscalp — can the SRTrend indicator's lines be scalped on gold?

A research package. It replays `MQL5/Indicators/SRTrend_MT5_v2.mq5` through one-minute
XAUUSD history and measures what happens after price touches its lines.

> **Status: no tradable edge has been established.** Tight bounce and break scalps at the
> lines lose after costs, and a machine-learning model could not pick out good touches.
> One effect appeared with two lines per timeframe - price tends to carry on *through* the
> newest lines over the next hour - but in the only stretch of clean data it is about the
> size of trading costs and not statistically reliable. The vendor data used here turned
> out to be unreliable for most of the period. Broker data is needed for a real answer.

```
srtrend.py     exact port of the indicator's ZigZag, S/R line selection and trend-line pairs
bars.py        one-minute bars on the broker's clock, market hours, higher-timeframe bars
levels.py      bar-by-bar replay: every state of the lines and the first minute that saw it
events.py      fresh touches, placebo lines, the two trade simulators
study.py       stage 1: real lines against placebo lines
model.py       stage 2: a LightGBM model that decides which touches to take
quality.py     is a one-minute file fit for this kind of test?
config.py      every parameter
fetch_td.py    download from Twelve Data        export_mt5.py   export from your own MetaTrader
```

## Run it

Needs `numpy pandas numba lightgbm scikit-learn` (and `pytest` for the tests), from `scanner/`.

```
python -m goldscalp.quality <one-minute file>     # check the data first
python -m goldscalp.study build all               # replay + touches, about 4 minutes
python -m goldscalp.study build sr2
python -m goldscalp.study clean sr2               # tables for the clean stretch of data
python -m goldscalp.model train sr2
python -m pytest -q tests
python ../tools/ea_core_test/run.py               # the EA's arithmetic against this study
```

Variants: `all` = the indicator's defaults (8 S/R lines per timeframe plus trend lines);
`sr2` = S/R lines only, the newest 2 per timeframe.

## Method

* **Lines.** `srtrend.py` is a line-by-line port of the indicator; tests compare it with a
  literal transliteration, and an independent reviewer's own transliteration agreed.
  `levels.py` recomputes each timeframe whenever its forming bar changes and records the
  first one-minute bar that could see each state, so a line is never used before it
  existed. Tests replace the future with other bars and check nothing earlier changes.
* **Touch.** With A the size of a typical one-minute candle, a touch is fresh when the
  previous 10 candles stayed more than 0.25 A away from the line and this candle reached it.
* **Trades tested.** *Bounce*: the candle closed back on the side it came from. *Break*:
  it closed beyond the line. Both with the stop behind the touch candle's wick, a 1.5R
  target and a 60-minute limit. *With the move*: enter in the direction price was
  travelling and exit 60 minutes later.
* **Control.** Every measurement is repeated on placebo lines: the same lines moved
  0.15%-0.40% away. Whatever real and placebo lines share is not the indicator.
* **Statistics.** Days are clusters; t values are for the mean printed beside them.

## The data problem

`python -m goldscalp.quality` on the Twelve Data file shows it is several differently
built datasets joined end to end:

| Months | One-minute autocorrelation | What it does to a test |
|---|---|---|
| 2024-01 to 2025-03 | about 0 | clean |
| 2025-04 to 2025-07 | down to -0.24 | "with the move" trades lose, fades win, for no real reason |
| 2025-08 to 2025-10 | about 0, but up to 21% of minutes do not move | padded quotes |
| 2025-11 to 2026-04 | +0.17 to +0.26 | "with the move" trades win on any line at all |
| 2026-05 onward | about +0.05, stale opens | the next close is partly predictable from the bar |

It also pads closed-market hours with fake bars (removed by `bars.market_open`). Only
2024-07 to 2025-03 can be trusted, so that is the period reported below, and the planned
holdout (2026) was **not** run: it would have measured the vendor, not the rule.

## Results on the clean stretch (2024-07 to 2025-03)

Cost assumed: 0.20 USD per ounce per round trip. R = multiples of the amount risked.

| Test | Real lines | Placebo lines | Real minus placebo |
|---|---|---|---|
| all lines: bounce | -0.194 R (t -10.0, n=8868) | -0.180 R | -0.014 (t -0.7) |
| all lines: break | -0.126 R (t -4.0, n=2380) | -0.116 R | -0.004 (t -0.1) |
| sr2: bounce | -0.129 R (t -3.1, n=1532) | -0.197 R | +0.096 (t +1.7) |
| sr2: break | -0.108 R (t -1.6, n=453) | -0.121 R | +0.047 (t +0.5) |
| sr2: with the move, 60 min, before costs | +0.169 USD/oz (t +1.3, n=2268) | -0.022 USD/oz | +0.223 (t +1.4) |
| sr2: with the move, 60 min, after costs | -0.031 USD/oz (t -0.2) | | |

A protective stop 15 A from the entry was hit in 2-3% of the with-the-move trades and left
their average unchanged.

**Model stage** (development period 2024-07 to 2025-12, which includes bad months): the
best walk-forward rule still lost 0.13 R per trade for `all` and 0.07 R for `sr2`, no
better than the same procedure on shuffled outcomes, and a model trained on placebo lines
improved by more. Nothing was taken further.

## What the review found (and what was done)

Three independent reviewers read the code. One confirmed the port matches the indicator.
The other two found the data problem above, and: the placebo is not a perfectly neutral
control (lines placed beyond a real line are only reached after the real line gave way);
the day-level test has little power for `sr2` (it could only detect effects above roughly
0.12 R); printed means and t values described different numbers (fixed); the model's
shuffle control was a single noisy run. Two more reviewers (bugs, broker-data path) did
not finish.

## Running it on your own broker's bars

On the Windows PC with MetaTrader open: `py -3.14 -m goldscalp.export_mt5` writes three
files into `scanner\export\`. The export script has not been run against MetaTrader yet.
Then here:

```
python -m goldscalp.quality export/xauusd_m1_server.csv.gz
python -m goldscalp.study build sr2 export/xauusd_m1_server.csv.gz export/xauusd_d1_server.csv.gz ohlc
python -m goldscalp.study train sr2
```

The quicker route to a real answer is the Expert Advisor `MQL5/Experts/SRBreak60_EA.mq5`
in MetaTrader's Strategy Tester on real ticks: see `docs/srbreak60-ea.md`.
