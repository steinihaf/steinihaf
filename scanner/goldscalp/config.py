"""The numbers the study depends on.

The touch and trade parameters below were fixed before any result was looked at. Three
things were added after the first development-period results had been seen, and are
exploratory for that reason: the "sr2" variant (asked for by the user), the split of lines
into H1-and-above and below, and section F of the report (going with the move).
"""

ATR_BARS = 60          # A = typical one-minute bar size over the last 60 bars (see events.atr_m1)
FRESH_BARS = 10        # a touch counts only if the previous 10 bars stayed out of the zone
ZONE_ATR = 0.25        # the zone around a line is 0.25 A wide on the approach side
STOP_BUFFER_ATR = 0.5  # stop this far beyond the touch bar's wick
MIN_RISK_ATR = 1.5     # a closer stop is moved out to this
MAX_RISK_ATR = 8.0     # a wider stop: no trade
REWARD_RISK = 1.5
MAX_HOLD_MINUTES = 60
COST = 0.20            # USD per ounce, round trip (spread + commission) - an ASSUMPTION
PLACEBO_SHIFT = (0.0015, 0.0040)   # placebo lines sit 0.15%-0.40% away from the real ones

VENDOR_CLEAN_END = "2025-04-01"   # Twelve Data file: closes are a clean random walk only before this
WARMUP_END = "2024-07-01"      # bars before this only build indicator history
TRAIN_END = "2026-01-01"       # development period: WARMUP_END .. TRAIN_END
HOLDOUT_END = "2026-08-19"     # holdout: TRAIN_END .. HOLDOUT_END, used once.
                               # Bars from HOLDOUT_END on were looked at while the pipeline
                               # was being debugged, so they are reported apart as "seen".
