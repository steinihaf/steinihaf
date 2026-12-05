//+------------------------------------------------------------------+
//|                                                 SRTrend_EA.mq5   |
//| Trades the lines of the SRTrend_MT5_v2 indicator on H4, D1, W1   |
//| (and optionally MN1): the same ZigZag, the same support /        |
//| resistance lines and the same pair of trend lines per timeframe. |
//|                                                                  |
//|  BREAK  a candle closes through a trend line (and, if switched   |
//|         on, through a support/resistance line): trade WITH the   |
//|         break - sell below a rising line, buy above a falling    |
//|         one.                                                     |
//|  TOUCH  a candle reaches a line and closes back off it: trade    |
//|         AWAY from the line - buy at support, sell at resistance. |
//|                                                                  |
//| You choose, per timeframe, how many support/resistance lines are |
//| used (0 = none) and whether its trend lines are used.            |
//|                                                                  |
//| RSI DIVERGENCE FILTER (v1.10): a touch is traded only when the   |
//| RSI disagrees with price. Sell: price is at a new high but the   |
//| RSI is lower than at an earlier swing high. Buy: price is at a   |
//| new low but the RSI is higher than at an earlier swing low.      |
//|                                                                  |
//| v1.20: every timeframe from M5 to MN1 has its own on/off switch  |
//| for support/resistance (with a line count) and for trend lines.  |
//| Optional filters: RSI divergence (own timeframe), OBV, the       |
//| dollar index (USDX) and the previous day's value area. The stop  |
//| can sit beyond the line, a fixed number of pips away or just     |
//| beyond the signal candle; the target can be a multiple of the    |
//| risk, fixed pips or the next higher high / lower low; break-even |
//| and a trailing stop are optional.                                |
//|                                                                  |
//| Decisions are made once per closed candle of the signal          |
//| timeframe, against the lines that were already there when that   |
//| candle opened.                                                   |
//|                                                                  |
//| STATUS: new and untested. Nothing here has been shown to make    |
//| money. Strategy Tester and demo account first.                   |
//| ONE FILE: needs no include folder and no indicator files.        |
//| Needs a hedging account (one position per trade).                |
//+------------------------------------------------------------------+
#property copyright "Stein + Claude"
#property version   "1.20"
#property description "Trades breaks and touches of the SRTrend indicator's lines on H4 / D1 / W1."
#property description "New and untested: Strategy Tester and demo account first."

#include <Trade\Trade.mqh>

enum SRT_LOTMODE
  {
   SRT_LotFixed = 0,   // Fixed lot
   SRT_LotRisk  = 1    // Risk % of balance over the stop distance
  };

enum SRT_DIVMODE
  {
   SRT_DivOff   = 0,   // Off: no RSI filter
   SRT_DivTouch = 1,   // Touch trades need RSI divergence
   SRT_DivAll   = 2    // Every trade needs RSI divergence (breaks too)
  };

enum SRT_STOPMODE
  {
   SRT_StopLineATR = 0,   // Beyond the line, by a multiple of the ATR
   SRT_StopPips    = 1,   // Fixed number of pips from the entry
   SRT_StopCandle  = 2    // Just beyond the signal candle (above its high / below its low)
  };

enum SRT_TPMODE
  {
   SRT_TPNone  = 0,       // No target (trailing or time exit closes the trade)
   SRT_TPRisk  = 1,       // A multiple of the risk
   SRT_TPPips  = 2,       // Fixed number of pips
   SRT_TPSwing = 3        // The next higher high (buy) / lower low (sell)
  };

enum SRT_TRAILMODE
  {
   SRT_TrailOff     = 0,  // Off
   SRT_TrailPips    = 1,  // Follow the price at a fixed distance in pips
   SRT_TrailCandles = 2   // Behind the low / high of the last candles
  };

enum SRT_SIDES
  {
   SRT_Both     = 0,   // Buy and sell
   SRT_BuyOnly  = 1,   // Buy only
   SRT_SellOnly = 2    // Sell only
  };

//+------------------------------------------------------------------+
//| Inputs                                                            |
//+------------------------------------------------------------------+
input group "=== Support / resistance lines: each timeframe on/off and how many lines ==="
input bool   InpM5_SR          = false;  // M5 support/resistance: use
input int    InpM5_Lines       = 2;      // M5: how many lines
input bool   InpM15_SR         = false;  // M15 support/resistance: use
input int    InpM15_Lines      = 2;      // M15: how many lines
input bool   InpH1_SR          = false;  // H1 support/resistance: use
input int    InpH1_Lines       = 2;      // H1: how many lines
input bool   InpH4_SR          = true;   // H4 support/resistance: use
input int    InpH4_Lines       = 2;      // H4: how many lines
input bool   InpD1_SR          = true;   // D1 support/resistance: use
input int    InpD1_Lines       = 2;      // D1: how many lines
input bool   InpW1_SR          = true;   // W1 support/resistance: use
input int    InpW1_Lines       = 2;      // W1: how many lines
input bool   InpMN1_SR         = false;  // MN1 support/resistance: use
input int    InpMN1_Lines      = 2;      // MN1: how many lines

input group "=== Trend lines: each timeframe on/off ==="
input bool   InpM5_Trend       = false;  // M5 trend lines
input bool   InpM15_Trend      = false;  // M15 trend lines
input bool   InpH1_Trend       = false;  // H1 trend lines
input bool   InpH4_Trend       = true;   // H4 trend lines
input bool   InpD1_Trend       = true;   // D1 trend lines
input bool   InpW1_Trend       = true;   // W1 trend lines
input bool   InpMN1_Trend      = false;  // MN1 trend lines

input group "=== What to trade ==="
input ENUM_TIMEFRAMES InpSignalTF = PERIOD_H4; // Candles that decide a break or a touch
input bool   InpTrendBreak     = true;   // BREAK of a trend line: trade with the break
input bool   InpSRBreak        = false;  // BREAK of a support/resistance line: trade with the break
input bool   InpTouchSR        = true;   // TOUCH of a support/resistance line: trade away from it
input bool   InpTouchTrend     = true;   // TOUCH of a trend line: trade away from it
input SRT_SIDES InpSides       = SRT_Both; // Allowed directions
input int    InpMaxPositions   = 2;      // Most trades open at the same time
input int    InpATRPeriod      = 14;     // Candles used for the average candle size (ATR)
input double InpZoneATR        = 0.15;   // Touch: price must come within this many ATR of the line
input double InpBreakATR       = 0.10;   // Break: the candle must close this many ATR beyond the line
input int    InpCooldownBars   = 5;      // After a trade on a line, leave that line alone for this many candles

input group "=== Filter 1: RSI divergence ==="
input SRT_DIVMODE InpDivFilter = SRT_DivTouch; // Which trades need RSI divergence
input ENUM_TIMEFRAMES InpRSI_TF = PERIOD_CURRENT; // RSI timeframe ("current" = same as the signal candles)
input int    InpRSIPeriod      = 14;     // RSI period
input int    InpDivRecentBars  = 5;      // The new high / low must be within this many last candles
input int    InpDivLookback    = 60;     // The earlier swing may be at most this many candles back
input int    InpDivSwing       = 3;      // Earlier swing: highest / lowest of this many candles on each side
input double InpDivMinRSI      = 2.0;    // The RSI must differ by at least this many points

input group "=== Filter 2: OBV (on-balance volume) ==="
input bool   InpOBV_On         = false;  // OBV filter: buy only when OBV is above its average, sell only below
input ENUM_TIMEFRAMES InpOBV_TF = PERIOD_CURRENT; // OBV timeframe ("current" = same as the signal candles)
input int    InpOBV_MAPeriod   = 20;     // OBV is compared with its average of this many candles

input group "=== Filter 3: USDX (dollar index) ==="
input bool   InpUSDX_On        = false;  // USDX filter: trade only with the dollar's trend
input string InpUSDX_Symbol    = "USDX"; // Your broker's name for the dollar index (USDX, DXY, DX ...)
input ENUM_TIMEFRAMES InpUSDX_TF = PERIOD_H4; // USDX timeframe
input int    InpUSDX_MAPeriod  = 50;     // Dollar is "up" when USDX closes above its average of this many candles

input group "=== Filter 4: value area (volume profile of the previous day / week) ==="
input bool   InpVA_Filter      = false;  // Value area filter (touch: buy below the POC, sell above; break: the opposite)
input bool   InpVA_Lines       = false;  // Also trade value area high / low like support & resistance lines
input ENUM_TIMEFRAMES InpVA_Period = PERIOD_D1; // Value area of the previous: D1 = day, W1 = week, MN1 = month
input double InpVA_Percent     = 70.0;   // Share of the volume inside the value area, %

input group "=== Stop loss ==="
input int    InpPipPoints      = 10;     // Points per pip (10 on 5- and 3-digit symbols)
input SRT_STOPMODE InpStopMode = SRT_StopLineATR; // Where the stop goes
input double InpStopATR        = 1.0;    // "Beyond the line": this many ATR beyond the line
input double InpStopPips       = 50.0;   // "Fixed pips": stop distance in pips
input double InpStopBufferPips = 0.0;    // "Signal candle": extra pips beyond the candle's high / low
input double InpMaxRiskATR     = 3.0;    // Skip the trade if the stop would be further than this many ATR away (0 = off)

input group "=== Take profit ==="
input SRT_TPMODE InpTargetMode = SRT_TPRisk; // How the target is set
input double InpTargetR        = 2.0;    // "Multiple of the risk": this many times the risk
input double InpTargetPips     = 100.0;  // "Fixed pips": target distance in pips
input int    InpTargetSwing    = 5;      // "Next high / low": a swing is the highest / lowest of this many candles each side
input int    InpTargetLookback = 200;    // "Next high / low": look this many signal candles back
input double InpTargetMinR     = 1.0;    // "Next high / low": the target must be at least this many times the risk away
input int    InpMaxHoldBars    = 0;      // Close the trade after this many signal candles (0 = off)

input group "=== Break-even and trailing stop ==="
input bool   InpBE_On          = false;  // Break-even: move the stop to the entry price
input double InpBE_TriggerPips = 30.0;   // Break-even: after this many pips of profit
input double InpBE_LockPips    = 2.0;    // Break-even: stop goes this many pips beyond the entry (in profit)
input SRT_TRAILMODE InpTrailMode = SRT_TrailOff; // Trailing stop
input double InpTrailStartPips = 30.0;   // "Pips" trailing: starts after this many pips of profit
input double InpTrailDistancePips = 30.0; // "Pips" trailing: distance behind the price
input int    InpTrailCandles   = 3;      // "Candles" trailing: behind the low / high of this many last signal candles
input double InpTrailStepPips  = 5.0;    // Move the stop only when it improves by at least this many pips

input group "=== Size and safety ==="
input SRT_LOTMODE InpLotMode   = SRT_LotRisk; // How the lot size is set
input double InpFixedLots      = 0.01;   // Fixed lot
input double InpRiskPercent    = 0.5;    // Risk per trade, % of balance
input int    InpMaxSpreadPoints = 0;     // Do not open a trade when the spread is above this (points, 0 = off)
input double InpDailyLossPercent = 2.0;  // Stop opening trades after losing this % of balance in a day (0 = off)
input bool   InpTradingOn      = true;   // false = signals are logged and drawn, no orders are sent
input ulong  InpMagic          = 20261207; // Magic number
input int    InpSlippagePoints = 30;     // Max slippage for market orders (points)

input group "=== ZigZag (same as the indicator) and display ==="
input int    InpSR_Depth       = 12;     // S/R ZigZag depth (the indicator's y1)
input int    InpSR_Deviation   = 6;      // S/R ZigZag deviation, points (y2)
input int    InpSR_Backstep    = 3;      // S/R ZigZag backstep (y3)
input int    InpTL_Depth       = 9;      // Trend ZigZag depth (z1)
input int    InpTL_Deviation   = 0;      // Trend ZigZag deviation, points (z2)
input int    InpTL_Backstep    = 3;      // Trend ZigZag backstep (z3)
input bool   InpDrawLines      = true;   // Draw the lines the EA is using

//--- CORE BEGIN ------------------------------------------------------
// Pure arithmetic, no terminal calls. tools/ea_core_test/run_srtrend_ea.py
// compiles exactly this block and checks it against the Python port of the
// indicator (scanner/goldscalp/srtrend.py) and a Python reference of the rules.
#define SRT_ZBUF      2000     // the indicator scans at most this many bars per timeframe
#define SRT_MAXLINES  8        // most support/resistance lines per timeframe

double srt_hi_cand[SRT_ZBUF];
double srt_lo_cand[SRT_ZBUF];

//+------------------------------------------------------------------+
//| ZzInit() + ZzCompute() of SRTrend_MT5_v2, on arrays.             |
//| high[] / low[]: bars of one timeframe, index 0 = the bar still   |
//| forming, 1 = the last closed bar ... `bars` = how many there are.|
//| zz[] (size SRT_ZBUF) receives the indicator's zzMain.            |
//+------------------------------------------------------------------+
void SRT_ZigZag(const double &high[], const double &low[], const int bars, const int depth,
                const double deviation, const int backstep, double &zz[])
  {
   for(int i = 0; i < SRT_ZBUF; i++)
     {
      zz[i] = 0.0;
      srt_hi_cand[i] = 0.0;
      srt_lo_cand[i] = 0.0;
     }
   int start = bars - depth;
   if(start > SRT_ZBUF - backstep - 1)
      start = SRT_ZBUF - backstep - 1;
   if(start < 1)
      return;
   double last_low = 0.0, last_high = 0.0, v = 0.0;
   for(int i = start; i >= 0; i--)
     {
      double lo = low[i];
      for(int k = i + 1; k < i + depth; k++)
         if(low[k] < lo)
            lo = low[k];
      if(lo == last_low)
         lo = 0.0;
      else
        {
         last_low = lo;
         if(low[i] - lo > deviation)
            lo = 0.0;
         else
           {
            for(int b = 1; b <= backstep; b++)
              {
               v = srt_lo_cand[i + b];
               if(v != 0.0 && v > lo)
                  srt_lo_cand[i + b] = 0.0;
              }
           }
        }
      if(low[i] == lo)
         srt_lo_cand[i] = lo;
      else
         srt_lo_cand[i] = 0.0;

      double hi = high[i];
      for(int k = i + 1; k < i + depth; k++)
         if(high[k] > hi)
            hi = high[k];
      if(hi == last_high)
         hi = 0.0;
      else
        {
         last_high = hi;
         if(hi - high[i] > deviation)
            hi = 0.0;
         else
           {
            for(int b = 1; b <= backstep; b++)
              {
               v = srt_hi_cand[i + b];
               if(v != 0.0 && v < hi)
                  srt_hi_cand[i + b] = 0.0;
              }
           }
        }
      if(high[i] == hi)
         srt_hi_cand[i] = hi;
      else
         srt_hi_cand[i] = 0.0;
     }

   int look_for = 0, last_high_idx = -1, last_low_idx = -1;
   double cur_low = 0.0, cur_high = 0.0;
   for(int i = start; i >= 0; i--)
     {
      if(look_for == 0)
        {
         if(cur_low == 0.0 && cur_high == 0.0)
           {
            if(srt_hi_cand[i] != 0.0)
              { cur_high = high[i]; last_high_idx = i; look_for = -1; zz[i] = cur_high; }
            if(srt_lo_cand[i] != 0.0)
              { cur_low = low[i]; last_low_idx = i; look_for = 1; zz[i] = cur_low; }
           }
        }
      else if(look_for == 1)
        {
         if(srt_lo_cand[i] != 0.0 && srt_lo_cand[i] < cur_low && srt_hi_cand[i] == 0.0)
           { zz[last_low_idx] = 0.0; last_low_idx = i; cur_low = srt_lo_cand[i]; zz[i] = cur_low; }
         if(srt_hi_cand[i] != 0.0 && srt_lo_cand[i] == 0.0)
           { cur_high = srt_hi_cand[i]; last_high_idx = i; zz[i] = cur_high; look_for = -1; }
        }
      else
        {
         if(srt_hi_cand[i] != 0.0 && srt_hi_cand[i] > cur_high && srt_lo_cand[i] == 0.0)
           { zz[last_high_idx] = 0.0; last_high_idx = i; cur_high = srt_hi_cand[i]; zz[i] = cur_high; }
         if(srt_lo_cand[i] != 0.0 && srt_hi_cand[i] == 0.0)
           { cur_low = srt_lo_cand[i]; last_low_idx = i; zz[i] = cur_low; look_for = 1; }
        }
     }
  }

//+------------------------------------------------------------------+
//| DrawSR() selection: the newest pivot is skipped, the next        |
//| max_lines pivots are the lines. Returns how many were found.     |
//+------------------------------------------------------------------+
int SRT_SRLines(const double &zz[], const int max_lines, double &prices[])
  {
   int found = 0, seen = 0;
   for(int i = 0; i < SRT_ZBUF && found < max_lines; i++)
     {
      if(zz[i] > 0.0)
        {
         seen++;
         if(seen >= 2)
           {
            prices[found] = zz[i];
            found++;
           }
        }
     }
   return found;
  }

//+------------------------------------------------------------------+
//| DrawTrendPair() selection (FillZtZb + ZzFirstPoint + the two     |
//| searches). The pivots are dealt out alternately to a highs and a |
//| lows stream starting from the comparison of the two newest; the  |
//| newest pivot's value is never an anchor.                         |
//|   down line: newest high and the next older high that is >= it   |
//|   up line:   newest low  and the next older low  that is <= it   |
//| Out: for each line the shifts and prices of its older and newer  |
//| anchor. Returns 1 if the down line was found, +2 if the up line. |
//+------------------------------------------------------------------+
int SRT_TrendPair(const double &zz[],
                  int &dn_old, double &dn_old_p, int &dn_new, double &dn_new_p,
                  int &up_old, double &up_old_p, int &up_new, double &up_new_p)
  {
   dn_old = -1; dn_new = -1; up_old = -1; up_new = -1;
   dn_old_p = 0.0; dn_new_p = 0.0; up_old_p = 0.0; up_new_p = 0.0;
   double first = 0.0, second = 0.0;
   int count = 0;
   for(int i = 0; i < SRT_ZBUF && count < 2; i++)
     {
      if(zz[i] > 0.0)
        {
         if(count == 0)
            first = zz[i];
         else
            second = zz[i];
         count++;
        }
     }
   if(count == 0)
      return 0;
   int toggle = (first > second) ? 1 : 2;
   for(int i = 0; i < SRT_ZBUF; i++)
     {
      double zv = zz[i];
      if(zv <= 0.0)
         continue;
      if(toggle == 1)
        {
         toggle = 2;                                 // this pivot belongs to the highs
         if(zv != first && dn_old < 0)
           {
            if(dn_new < 0)
              { dn_new = i; dn_new_p = zv; }
            else if(zv >= dn_new_p)
              { dn_old = i; dn_old_p = zv; }
           }
        }
      else
        {
         toggle = 1;                                 // this pivot belongs to the lows
         if(zv != first && up_old < 0)
           {
            if(up_new < 0)
              { up_new = i; up_new_p = zv; }
            else if(zv <= up_new_p)
              { up_old = i; up_old_p = zv; }
           }
        }
     }
   int res = 0;
   if(dn_new >= 0 && dn_old >= 0)
      res += 1;
   if(up_new >= 0 && up_old >= 0)
      res += 2;
   return res;
  }

//+------------------------------------------------------------------+
//| Price of the straight line through (s_old, p_old) and            |
//| (s_new, p_new) at bar position `pos`. Positions are bar shifts   |
//| of the line's own timeframe (bigger = older) and may be          |
//| fractional. Needs s_old > s_new.                                 |
//+------------------------------------------------------------------+
double SRT_LineValue(const double p_old, const double s_old, const double p_new, const double s_new,
                     const double pos)
  {
   return p_new + (p_new - p_old) / (s_old - s_new) * (s_new - pos);
  }

//+------------------------------------------------------------------+
//| Average true range of n candles starting at index `first`        |
//| (arrays run newest to oldest; needs close[first + n]).           |
//+------------------------------------------------------------------+
double SRT_ATR(const double &high[], const double &low[], const double &close[], const int first, const int n)
  {
   if(n < 1)
      return 0.0;
   double sum = 0.0;
   for(int i = first; i < first + n; i++)
     {
      double tr = high[i] - low[i];
      double a = high[i] - close[i + 1];
      double b = close[i + 1] - low[i];
      if(a > tr) tr = a;
      if(b > tr) tr = b;
      sum += tr;
     }
   return sum / n;
  }

//+------------------------------------------------------------------+
//| What one closed candle did at one line.                          |
//| line_prev / line_now: the line's price at the previous candle    |
//| and at this candle (equal for a horizontal line).                |
//| prev_*: the candle before; high / low / close: the candle that   |
//| just closed.                                                     |
//|  The previous close tells which side price was on:               |
//|  above the line (it acts as support)                             |
//|    close < line - break_buf                      -> -2 break down|
//|    low reached line + zone, close back above the line, and the   |
//|    previous candle had not reached the zone      -> +1 touch, buy|
//|  below the line (it acts as resistance): the mirror image,       |
//|    +2 break up, -1 touch, sell.                                  |
//|  0 = nothing. A break has priority over a touch.                 |
//+------------------------------------------------------------------+
int SRT_LineSignal(const double line_prev, const double line_now,
                   const double prev_high, const double prev_low, const double prev_close,
                   const double high, const double low, const double close,
                   const double zone, const double break_buf,
                   const bool allow_touch, const bool allow_break)
  {
   if(prev_close > line_prev)
     {
      if(close < line_now - break_buf)
         return allow_break ? -2 : 0;
      if(allow_touch && low <= line_now + zone && close > line_now && prev_low > line_prev + zone)
         return 1;
      return 0;
     }
   if(prev_close < line_prev)
     {
      if(close > line_now + break_buf)
         return allow_break ? 2 : 0;
      if(allow_touch && high >= line_now - zone && close < line_now && prev_high < line_prev - zone)
         return -1;
      return 0;
     }
   return 0;
  }

//+------------------------------------------------------------------+
//| RSI as MetaTrader calculates it (Wilder smoothing, started from  |
//| a plain average). close[]: n values, index 0 = newest. rsi[]     |
//| (size n) is filled for indices 0 .. n - period - 1; the return   |
//| value is how many that is. The oldest few dozen values are still |
//| settling and should not be used.                                 |
//+------------------------------------------------------------------+
double SRT_RSIValue(const double gain, const double loss)
  {
   if(loss != 0.0)
      return 100.0 - 100.0 / (1.0 + gain / loss);
   return (gain != 0.0) ? 100.0 : 50.0;
  }

int SRT_RSI(const double &close[], const int n, const int period, double &rsi[])
  {
   if(period < 1 || n < period + 1)
      return 0;
   double gain = 0.0, loss = 0.0;
   int start = n - 1 - period;
   for(int i = n - 2; i >= start; i--)
     {
      double d = close[i] - close[i + 1];
      if(d > 0.0)
         gain += d;
      else
         loss -= d;
     }
   gain /= period;
   loss /= period;
   rsi[start] = SRT_RSIValue(gain, loss);
   for(int i = start - 1; i >= 0; i--)
     {
      double d = close[i] - close[i + 1];
      gain = (gain * (period - 1) + (d > 0.0 ? d : 0.0)) / period;
      loss = (loss * (period - 1) + (d < 0.0 ? -d : 0.0)) / period;
      rsi[i] = SRT_RSIValue(gain, loss);
     }
   return start + 1;
  }

//+------------------------------------------------------------------+
//| RSI divergence at the newest candle (index 0 = newest).          |
//| dir = -1, bearish: the highest high of the last `recent` candles |
//| is the highest high all the way back to an earlier swing high    |
//| (a candle whose high is the highest of `swing` candles on each   |
//| side, at most `lookback` candles back), and the RSI peaked at    |
//| least min_rsi points higher around that swing than it has in the |
//| last `recent` candles: price higher, RSI lower.                  |
//| dir = +1, bullish: the mirror image with lows and RSI troughs.   |
//| n_valid: indices 0 .. n_valid - 1 of all three arrays are usable.|
//| Returns the index of the earlier swing, or -1 = no divergence.   |
//+------------------------------------------------------------------+
int SRT_Divergence(const double &high[], const double &low[], const double &rsi[], const int n_valid,
                   const int dir, const int recent, const int lookback, const int swing, const double min_rsi)
  {
   if(recent < 1 || swing < 1 || n_valid < recent + 2 * swing + 1)
      return -1;
   double price_ext = (dir < 0) ? high[0] : low[0];
   double rsi_ext = rsi[0];
   for(int i = 1; i < recent; i++)
     {
      if(dir < 0)
        {
         if(high[i] > price_ext) price_ext = high[i];
         if(rsi[i] > rsi_ext) rsi_ext = rsi[i];
        }
      else
        {
         if(low[i] < price_ext) price_ext = low[i];
         if(rsi[i] < rsi_ext) rsi_ext = rsi[i];
        }
     }
   int last = lookback;
   if(last > n_valid - 1 - swing)
      last = n_valid - 1 - swing;
   for(int b = recent; b <= last; b++)
     {
      if(dir < 0 && high[b] > price_ext)
         return -1;                                  // price was higher in between: not a new high
      if(dir > 0 && low[b] < price_ext)
         return -1;
      if(b < recent + swing)
         continue;                                   // the swing must lie clear of the recent candles
      bool is_swing = true;
      double rsi_swing = rsi[b];
      for(int j = b - swing; j <= b + swing; j++)
        {
         if(dir < 0)
           {
            if(high[j] > high[b]) is_swing = false;
            if(rsi[j] > rsi_swing) rsi_swing = rsi[j];
           }
         else
           {
            if(low[j] < low[b]) is_swing = false;
            if(rsi[j] < rsi_swing) rsi_swing = rsi[j];
           }
        }
      if(!is_swing)
         continue;
      if(dir < 0 && rsi_swing - rsi_ext >= min_rsi)
         return b;
      if(dir > 0 && rsi_ext - rsi_swing >= min_rsi)
         return b;
     }
   return -1;
  }

//+------------------------------------------------------------------+
//| On-balance volume against its own average. Arrays run newest to  |
//| oldest; needs close[ma]. The OBV rises by a candle's volume when |
//| it closes higher and falls by it when it closes lower.           |
//| +1 = OBV above its average of the last `ma` candles (volume is   |
//| behind rising prices), -1 = below, 0 = equal or too little data. |
//+------------------------------------------------------------------+
int SRT_OBVState(const double &close[], const double &volume[], const int n, const int ma)
  {
   if(ma < 2 || n < ma + 1)
      return 0;
   double obv = 0.0, sum = 0.0;                      // OBV counted from the oldest candle of the window
   for(int i = ma - 1; i >= 0; i--)
     {
      if(close[i] > close[i + 1])
         obv += volume[i];
      else if(close[i] < close[i + 1])
         obv -= volume[i];
      sum += obv;
     }
   double mean = sum / ma;
   if(obv > mean)
      return 1;
   if(obv < mean)
      return -1;
   return 0;
  }

//+------------------------------------------------------------------+
//| Newest close against the plain average of the last `period`      |
//| closes: +1 above, -1 below, 0 equal or too little data.          |
//+------------------------------------------------------------------+
int SRT_MAState(const double &close[], const int n, const int period)
  {
   if(period < 2 || n < period)
      return 0;
   double sum = 0.0;
   for(int i = 0; i < period; i++)
      sum += close[i];
   double mean = sum / period;
   if(close[0] > mean)
      return 1;
   if(close[0] < mean)
      return -1;
   return 0;
  }

//+------------------------------------------------------------------+
//| Value area of a set of candles (any order): each candle's volume |
//| is spread evenly over the price rows it covers. POC = the row    |
//| with the most volume; the value area grows from the POC, one row |
//| at a time towards the side with more volume, until it holds      |
//| `percent` % of all volume. False = no usable data.               |
//+------------------------------------------------------------------+
#define SRT_VABINS 120
double srt_va_rows[SRT_VABINS];

bool SRT_ValueArea(const double &high[], const double &low[], const double &volume[], const int n,
                   const double percent, double &va_high, double &va_low, double &poc)
  {
   if(n < 1)
      return false;
   double lo = low[0], hi = high[0];
   for(int i = 1; i < n; i++)
     {
      if(low[i] < lo) lo = low[i];
      if(high[i] > hi) hi = high[i];
     }
   if(hi <= lo)
      return false;
   double step = (hi - lo) / SRT_VABINS;
   for(int b = 0; b < SRT_VABINS; b++)
      srt_va_rows[b] = 0.0;
   double total = 0.0;
   for(int i = 0; i < n; i++)
     {
      int first = (int)((low[i] - lo) / step);
      int last  = (int)((high[i] - lo) / step);
      if(first < 0) first = 0;
      if(last > SRT_VABINS - 1) last = SRT_VABINS - 1;
      if(first > last) first = last;
      double share = volume[i] / (last - first + 1);
      for(int b = first; b <= last; b++)
         srt_va_rows[b] += share;
      total += volume[i];
     }
   if(total <= 0.0)
      return false;
   int poc_row = 0;
   for(int b = 1; b < SRT_VABINS; b++)
      if(srt_va_rows[b] > srt_va_rows[poc_row])
         poc_row = b;
   int top = poc_row, bottom = poc_row;
   double inside = srt_va_rows[poc_row];
   double wanted = total * percent / 100.0;
   while(inside < wanted)
     {
      double up = (top + 1 < SRT_VABINS) ? srt_va_rows[top + 1] : -1.0;
      double dn = (bottom - 1 >= 0) ? srt_va_rows[bottom - 1] : -1.0;
      if(up < 0.0 && dn < 0.0)
         break;
      if(up >= dn)
        { top++; inside += up; }
      else
        { bottom--; inside += dn; }
     }
   va_high = lo + (top + 1) * step;
   va_low  = lo + bottom * step;
   poc     = lo + (poc_row + 0.5) * step;
   return true;
  }

//+------------------------------------------------------------------+
//| The nearest earlier swing in the trade's direction, for a target.|
//| dir +1: the most recent candle whose high is the highest of      |
//| `swing` candles on each side and at least min_price. dir -1: the |
//| most recent swing low at or below min_price. Arrays run newest   |
//| to oldest. Returns the price, or 0 when there is none.           |
//+------------------------------------------------------------------+
double SRT_SwingTarget(const double &high[], const double &low[], const int n, const int dir,
                       const int swing, const double min_price)
  {
   if(swing < 1)
      return 0.0;
   for(int b = swing; b + swing < n; b++)
     {
      bool is_swing = true;
      for(int j = b - swing; j <= b + swing && is_swing; j++)
        {
         if(dir > 0 && high[j] > high[b]) is_swing = false;
         if(dir < 0 && low[j] < low[b]) is_swing = false;
        }
      if(!is_swing)
         continue;
      if(dir > 0 && high[b] >= min_price)
         return high[b];
      if(dir < 0 && low[b] <= min_price)
         return low[b];
     }
   return 0.0;
  }

//+------------------------------------------------------------------+
//| Where the stop goes. mode 0: atr_dist beyond the line;           |
//| 1: pips_dist from the entry price; 2: just beyond the signal     |
//| candle (above its high for a sell, below its low for a buy),     |
//| plus `buffer`.                                                   |
//+------------------------------------------------------------------+
double SRT_StopPrice(const int mode, const int dir, const double entry, const double line,
                     const double atr_dist, const double pips_dist,
                     const double candle_high, const double candle_low, const double buffer)
  {
   if(mode == 1)
      return entry - dir * pips_dist;
   if(mode == 2)
      return (dir > 0) ? candle_low - buffer : candle_high + buffer;
   return line - dir * atr_dist;
  }

//+------------------------------------------------------------------+
//| Break-even and trailing: the new stop for an open trade, or 0    |
//| for "leave it". price = the price the trade would close at now.  |
//|   break-even  (be_trigger > 0): once the trade is be_trigger in  |
//|     profit, the stop goes to entry plus be_lock.                 |
//|   trailing    (trail_dist > 0): once the trade is trail_start in |
//|     profit, the stop follows trail_dist behind the price.        |
//|   candle stop (candle_stop > 0): a stop price behind the last    |
//|     candles, worked out by the caller.                           |
//| The best of these is taken if it is at least min_dist away from  |
//| the price and improves the present stop by at least `step`.      |
//| A stop is never moved backwards.                                 |
//+------------------------------------------------------------------+
double SRT_NewStop(const int dir, const double entry, const double cur_sl, const double price,
                   const double be_trigger, const double be_lock,
                   const double trail_start, const double trail_dist,
                   const double candle_stop, const double min_dist, const double step)
  {
   double profit = (price - entry) * dir;
   double best = 0.0;
   bool have = false;
   for(int c = 0; c < 3; c++)
     {
      double cand = 0.0;
      if(c == 0)
        {
         if(be_trigger <= 0.0 || profit < be_trigger) continue;
         cand = entry + dir * be_lock;
        }
      else if(c == 1)
        {
         if(trail_dist <= 0.0 || profit < trail_start) continue;
         cand = price - dir * trail_dist;
        }
      else
        {
         if(candle_stop <= 0.0) continue;
         cand = candle_stop;
        }
      if((price - cand) * dir < min_dist)
         continue;                                   // too close to the price for the broker
      if(!have || (cand - best) * dir > 0.0)
        { best = cand; have = true; }
     }
   if(!have)
      return 0.0;
   if(cur_sl > 0.0 && (best - cur_sl) * dir < step)
      return 0.0;
   return best;
  }
//--- CORE END --------------------------------------------------------

//+------------------------------------------------------------------+
//| Globals                                                           |
//+------------------------------------------------------------------+
#define SRT_TFS    7
#define SRT_SLOTS  10          // per timeframe: 8 S/R lines, slot 8 = down line, slot 9 = up line

// The lines of one timeframe at one moment.
struct SRTLines
  {
   int      n_sr;
   double   sr[SRT_MAXLINES];
   bool     has_dn;             // falling line through two highs (resistance)
   datetime dn_t_old;
   double   dn_p_old;
   datetime dn_t_new;
   double   dn_p_new;
   bool     has_up;             // rising line through two lows (support)
   datetime up_t_old;
   double   up_p_old;
   datetime up_t_new;
   double   up_p_new;
  };

struct SRTFrame
  {
   ENUM_TIMEFRAMES tf;
   string          tag;
   int             want_sr;     // how many S/R lines the user asked for
   bool            want_trend;
   color           clr;
   bool            valid;       // `now` holds a completed calculation
   bool            short_noted;
   datetime        bar_time;    // forming bar the calculation belongs to
   double          bar_high;
   double          bar_low;
   int             bar_count;
   SRTLines        now;         // the lines as they stand
   SRTLines        saved;       // the lines when the current signal candle opened
   datetime        last_trade[SRT_SLOTS];   // signal candle of the last trade on each line
  };

CTrade   trade;
SRTFrame g_tf[SRT_TFS];
double   g_zz[];                // SRT_ZBUF values, sized in OnInit

datetime g_last_bar   = 0;      // last signal candle seen
datetime g_saved_for  = 0;      // open time of the candle the saved lines belong to
bool     g_saved_ok   = false;
string   g_status     = "starting";
string   g_last_signal = "none yet";
bool     g_loss_noted = false;
bool     g_div_noted  = false;

ENUM_TIMEFRAMES g_sig_tf = PERIOD_H4;   // InpSignalTF, with "current" turned into the chart's timeframe
ENUM_TIMEFRAMES g_rsi_tf = PERIOD_H4;
ENUM_TIMEFRAMES g_obv_tf = PERIOD_H4;
double   g_pip        = 0.0;            // price size of one pip
int      g_usd_role   = 0;              // +1 = the dollar is this symbol's base currency, -1 = its quote, 0 = neither
string   g_filters    = "";

// value area of the previous day / week
bool     g_va_ok      = false;          // as it stands
double   g_va_high    = 0.0;
double   g_va_low     = 0.0;
double   g_va_poc     = 0.0;
datetime g_va_for     = 0;
bool     g_va_noted   = false;
bool     g_va_s_ok    = false;          // as when the current signal candle opened
double   g_va_s_high  = 0.0;
double   g_va_s_low   = 0.0;
double   g_va_s_poc   = 0.0;
datetime g_va_last[2];                  // last trade on value area high / low

// the filters' readings for the candle being tested
int      g_f_bear_b   = -1;             // RSI divergence: candles back to the earlier swing, -1 = none
int      g_f_bull_b   = -1;
int      g_f_obv      = 0;
bool     g_f_obv_ready = false;
int      g_f_usd      = 0;              // direction the dollar index allows: +1 buy, -1 sell, 0 either
bool     g_f_usd_ready = false;
datetime g_modify_fail = 0;

//+------------------------------------------------------------------+
//| Small helpers                                                     |
//+------------------------------------------------------------------+
datetime SRT_DayStart(const datetime t)
  {
   MqlDateTime dt;
   TimeToStruct(t, dt);
   dt.hour = 0; dt.min = 0; dt.sec = 0;
   return StructToTime(dt);
  }

double SRT_NormalizeVolume(const double volume)
  {
   double min_vol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double max_vol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step    = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0)
      step = 0.01;
   double v = MathMax(min_vol, MathMin(max_vol, volume));
   v = MathFloor((v / step) + 0.0000001) * step;
   int digits = 0;
   double s = step;
   while(s < 1.0 && digits < 8) { s *= 10.0; digits++; }
   v = NormalizeDouble(v, digits);
   if(v < min_vol)
      v = min_vol;
   return v;
  }

int SRT_OwnPositions()
  {
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      n++;
     }
   return n;
  }

//+------------------------------------------------------------------+
//| Today's result of this EA: closed trades plus what is open now.  |
//| A deal is this EA's when the POSITION it belongs to was opened   |
//| by this EA (a stop-loss or manual close may carry magic 0).      |
//+------------------------------------------------------------------+
double SRT_TodayResult()
  {
   double total = 0.0;
   datetime now = TimeCurrent();
   datetime day = SRT_DayStart(now);
   if(HistorySelect(day - 30 * 86400, now + 60))    // a month back: swing trades are held for days
     {
      long own[];
      int  n_own = 0;
      int  deals = HistoryDealsTotal();
      for(int i = 0; i < deals; i++)
        {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0) continue;
         if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
         if((ulong)HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagic) continue;
         if((ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
         ArrayResize(own, n_own + 1, 64);
         own[n_own] = HistoryDealGetInteger(d, DEAL_POSITION_ID);
         n_own++;
        }
      for(int i = 0; i < deals; i++)
        {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0) continue;
         if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
         if((datetime)HistoryDealGetInteger(d, DEAL_TIME) < day) continue;
         bool mine = ((ulong)HistoryDealGetInteger(d, DEAL_MAGIC) == InpMagic);
         long pos_id = HistoryDealGetInteger(d, DEAL_POSITION_ID);
         for(int j = n_own - 1; j >= 0 && !mine; j--)
            mine = (own[j] == pos_id);
         if(mine)
            total += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP)
                     + HistoryDealGetDouble(d, DEAL_COMMISSION);
        }
     }
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      total += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
     }
   return total;
  }

//+------------------------------------------------------------------+
//| Lot size: fixed, or sized so the stop loses the set %            |
//+------------------------------------------------------------------+
double SRT_Lots(const double stop_dist, bool &ok)
  {
   ok = true;
   if(InpLotMode == SRT_LotFixed)
      return SRT_NormalizeVolume(InpFixedLots);

   double balance    = AccountInfoDouble(ACCOUNT_BALANCE);
   double risk_money = balance * InpRiskPercent / 100.0;
   double loss_per_lot = 0.0, profit = 0.0;
   double price = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(price - stop_dist > 0.0 && OrderCalcProfit(ORDER_TYPE_BUY, _Symbol, 1.0, price, price - stop_dist, profit) && profit < 0.0)
      loss_per_lot = -profit;
   else
     {
      double tick_size  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      double tick_value = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
      if(tick_value <= 0.0)
         tick_value = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
      if(tick_size > 0.0)
         loss_per_lot = stop_dist / tick_size * tick_value;
     }
   if(loss_per_lot <= 0.0 || risk_money <= 0.0)
     {
      PrintFormat("SRTrend EA: lot size cannot be worked out (balance %.2f, loss per lot %.2f) - trade skipped.", balance, loss_per_lot);
      ok = false;
      return 0.0;
     }
   double min_vol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double raw = risk_money / loss_per_lot;
   if(raw < min_vol)
     {
      PrintFormat("SRTrend EA: risk %.2f%% (%.2f) is too small for the smallest lot %.2f, which would risk %.2f - trade skipped.",
                  InpRiskPercent, risk_money, min_vol, min_vol * loss_per_lot);
      ok = false;
      return 0.0;
     }
   return SRT_NormalizeVolume(raw);
  }

//+------------------------------------------------------------------+
//| Lines of one timeframe, recalculated only when its forming bar   |
//| or its history has changed. False = data not ready; the previous |
//| lines are kept.                                                  |
//+------------------------------------------------------------------+
bool SRT_UpdateFrame(const int k)
  {
   ENUM_TIMEFRAMES tf = g_tf[k].tf;
   datetime t0 = iTime(_Symbol, tf, 0);
   double h0[1], l0[1];
   if(t0 == 0 || CopyHigh(_Symbol, tf, 0, 1, h0) != 1 || CopyLow(_Symbol, tf, 0, 1, l0) != 1)
      return false;
   if(!MQLInfoInteger(MQL_TESTER) && !SeriesInfoInteger(_Symbol, tf, SERIES_SYNCHRONIZED))
      return false;                                  // still downloading this timeframe
   int total = Bars(_Symbol, tf);
   if(total <= 0)
      return false;
   if(g_tf[k].valid && t0 == g_tf[k].bar_time && total == g_tf[k].bar_count
      && h0[0] == g_tf[k].bar_high && l0[0] == g_tf[k].bar_low)
      return true;                                   // nothing that could move a line has happened

   int want = MathMin(total, SRT_ZBUF + 40);
   double hi[], lo[];
   datetime tm[];
   ArraySetAsSeries(hi, true);
   ArraySetAsSeries(lo, true);
   ArraySetAsSeries(tm, true);
   if(CopyHigh(_Symbol, tf, 0, want, hi) != want || CopyLow(_Symbol, tf, 0, want, lo) != want
      || CopyTime(_Symbol, tf, 0, want, tm) != want)
      return false;                                  // a short read: try again next candle

   if(!g_tf[k].short_noted && want < 200)
     {
      PrintFormat("SRTrend EA: %s has only %d bars of history, so its lines can differ from a chart with full history%s",
                  g_tf[k].tag, want,
                  (MQLInfoInteger(MQL_TESTER) ? " (the Strategy Tester loads history only from the start of the year before the test)." : "."));
      g_tf[k].short_noted = true;
     }

   if(g_tf[k].want_sr > 0)
     {
      SRT_ZigZag(hi, lo, want, InpSR_Depth, InpSR_Deviation * _Point, InpSR_Backstep, g_zz);
      double found[];
      ArrayResize(found, SRT_MAXLINES);
      int n = SRT_SRLines(g_zz, MathMin(g_tf[k].want_sr, SRT_MAXLINES), found);
      g_tf[k].now.n_sr = n;
      for(int i = 0; i < n; i++)
         g_tf[k].now.sr[i] = found[i];
     }
   else
      g_tf[k].now.n_sr = 0;

   if(g_tf[k].want_trend)
     {
      SRT_ZigZag(hi, lo, want, InpTL_Depth, InpTL_Deviation * _Point, InpTL_Backstep, g_zz);
      int dn_old, dn_new, up_old, up_new;
      double dn_old_p, dn_new_p, up_old_p, up_new_p;
      int res = SRT_TrendPair(g_zz, dn_old, dn_old_p, dn_new, dn_new_p, up_old, up_old_p, up_new, up_new_p);
      // like the indicator: a line that is not found stays where it was
      if((res & 1) != 0)
        {
         g_tf[k].now.has_dn = true;
         g_tf[k].now.dn_t_old = tm[dn_old]; g_tf[k].now.dn_p_old = dn_old_p;
         g_tf[k].now.dn_t_new = tm[dn_new]; g_tf[k].now.dn_p_new = dn_new_p;
        }
      if((res & 2) != 0)
        {
         g_tf[k].now.has_up = true;
         g_tf[k].now.up_t_old = tm[up_old]; g_tf[k].now.up_p_old = up_old_p;
         g_tf[k].now.up_t_new = tm[up_new]; g_tf[k].now.up_p_new = up_new_p;
        }
     }

   g_tf[k].valid     = true;
   g_tf[k].bar_time  = t0;
   g_tf[k].bar_high  = hi[0];
   g_tf[k].bar_low   = lo[0];
   g_tf[k].bar_count = total;
   return true;
  }

//+------------------------------------------------------------------+
//| Price of a trend line of timeframe tf at time t. The line runs   |
//| in bars of its own timeframe, as the indicator anchors it; a     |
//| moment inside a bar is placed by how far through the bar it is.  |
//| False when the anchors cannot be found or t is before the newer  |
//| anchor (the line is only traded to the right of it).             |
//+------------------------------------------------------------------+
bool SRT_TrendValueAt(const ENUM_TIMEFRAMES tf, const datetime t_old, const double p_old,
                      const datetime t_new, const double p_new, const datetime t, double &value)
  {
   int s_old = iBarShift(_Symbol, tf, t_old, false);
   int s_new = iBarShift(_Symbol, tf, t_new, false);
   int s_t   = iBarShift(_Symbol, tf, t, false);
   if(s_old < 0 || s_new < 0 || s_t < 0 || s_old <= s_new)
      return false;
   int span = PeriodSeconds(tf);
   double frac = (span > 0) ? (double)(t - iTime(_Symbol, tf, s_t)) / span : 0.0;
   if(frac < 0.0) frac = 0.0;
   if(frac > 1.0) frac = 1.0;
   double pos = s_t - frac;
   if(pos >= s_new)
      return false;
   value = SRT_LineValue(p_old, s_old, p_new, s_new, pos);
   return (value > 0.0);
  }

void SRT_DrawLines()
  {
   if(!InpDrawLines)
      return;
   for(int k = 0; k < SRT_TFS; k++)
     {
      for(int i = 0; i < SRT_MAXLINES; i++)
        {
         string name = "SRT_" + g_tf[k].tag + "_SR" + IntegerToString(i + 1);
         bool want = (g_tf[k].valid && i < g_tf[k].now.n_sr);
         if(!want)
           {
            if(ObjectFind(0, name) >= 0)
               ObjectDelete(0, name);
            continue;
           }
         if(ObjectFind(0, name) < 0)
           {
            ObjectCreate(0, name, OBJ_HLINE, 0, 0, g_tf[k].now.sr[i]);
            ObjectSetInteger(0, name, OBJPROP_COLOR, g_tf[k].clr);
            ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DOT);
            ObjectSetInteger(0, name, OBJPROP_BACK, true);
            ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
            ObjectSetString(0, name, OBJPROP_TEXT, "EA " + g_tf[k].tag + " S/R " + IntegerToString(i + 1));
           }
         else
            ObjectSetDouble(0, name, OBJPROP_PRICE, g_tf[k].now.sr[i]);
        }
      for(int side = 0; side < 2; side++)
        {
         string name = "SRT_" + g_tf[k].tag + ((side == 0) ? "_Down" : "_Up");
         bool has = (g_tf[k].valid && g_tf[k].want_trend && ((side == 0) ? g_tf[k].now.has_dn : g_tf[k].now.has_up));
         if(!has)
           {
            if(ObjectFind(0, name) >= 0)
               ObjectDelete(0, name);
            continue;
           }
         datetime t1 = (side == 0) ? g_tf[k].now.dn_t_old : g_tf[k].now.up_t_old;
         double   p1 = (side == 0) ? g_tf[k].now.dn_p_old : g_tf[k].now.up_p_old;
         datetime t2 = (side == 0) ? g_tf[k].now.dn_t_new : g_tf[k].now.up_t_new;
         double   p2 = (side == 0) ? g_tf[k].now.dn_p_new : g_tf[k].now.up_p_new;
         if(ObjectFind(0, name) < 0)
           {
            ObjectCreate(0, name, OBJ_TREND, 0, t1, p1, t2, p2);
            ObjectSetInteger(0, name, OBJPROP_COLOR, g_tf[k].clr);
            ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DASH);
            ObjectSetInteger(0, name, OBJPROP_BACK, true);
            ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
            ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, true);
           }
         else
           {
            ObjectMove(0, name, 0, t1, p1);
            ObjectMove(0, name, 1, t2, p2);
           }
        }
     }
  }

//+------------------------------------------------------------------+
//| Value area of the previous day / week / month, from the tick     |
//| volume of smaller candles. Worked out once per period.           |
//+------------------------------------------------------------------+
void SRT_UpdateValueArea()
  {
   if(!InpVA_Filter && !InpVA_Lines)
      return;
   datetime cur  = iTime(_Symbol, InpVA_Period, 0);
   datetime prev = iTime(_Symbol, InpVA_Period, 1);
   if(cur == 0 || prev == 0)
     {
      g_va_ok = false;
      return;
     }
   if(g_va_ok && g_va_for == cur)
      return;
   g_va_ok = false;
   ENUM_TIMEFRAMES sub = (InpVA_Period == PERIOD_D1) ? PERIOD_M15 : ((InpVA_Period == PERIOD_W1) ? PERIOD_H1 : PERIOD_H4);
   MqlRates q[];
   int got = CopyRates(_Symbol, sub, prev, (datetime)(cur - 1), q);
   if(got < 4)
     {
      if(!g_va_noted)
         PrintFormat("SRTrend EA: the value area cannot be worked out yet (%d %s candles for the previous period).",
                     MathMax(got, 0), EnumToString(sub));
      g_va_noted = true;
      return;
     }
   double h[], l[], v[];
   ArrayResize(h, got); ArrayResize(l, got); ArrayResize(v, got);
   for(int i = 0; i < got; i++)
     { h[i] = q[i].high; l[i] = q[i].low; v[i] = (double)q[i].tick_volume; }
   double vh = 0.0, vl = 0.0, pc = 0.0;
   if(!SRT_ValueArea(h, l, v, got, InpVA_Percent, vh, vl, pc))
      return;
   g_va_ok = true; g_va_high = vh; g_va_low = vl; g_va_poc = pc; g_va_for = cur;
   g_va_noted = false;
  }

void SRT_DrawValueArea()
  {
   if(!InpDrawLines || (!InpVA_Filter && !InpVA_Lines))
      return;
   string names[3] = {"SRT_VA_High", "SRT_VA_POC", "SRT_VA_Low"};
   string texts[3] = {"EA value area high", "EA value area POC", "EA value area low"};
   double prices[3];
   prices[0] = g_va_high; prices[1] = g_va_poc; prices[2] = g_va_low;
   for(int i = 0; i < 3; i++)
     {
      if(!g_va_ok)
        {
         if(ObjectFind(0, names[i]) >= 0)
            ObjectDelete(0, names[i]);
         continue;
        }
      if(ObjectFind(0, names[i]) < 0)
        {
         ObjectCreate(0, names[i], OBJ_HLINE, 0, 0, prices[i]);
         ObjectSetInteger(0, names[i], OBJPROP_COLOR, (i == 1) ? clrGold : clrDodgerBlue);
         ObjectSetInteger(0, names[i], OBJPROP_STYLE, STYLE_DASHDOT);
         ObjectSetInteger(0, names[i], OBJPROP_BACK, true);
         ObjectSetInteger(0, names[i], OBJPROP_SELECTABLE, false);
         ObjectSetString(0, names[i], OBJPROP_TEXT, texts[i]);
        }
      else
         ObjectSetDouble(0, names[i], OBJPROP_PRICE, prices[i]);
     }
  }

//+------------------------------------------------------------------+
//| Recalculate every timeframe and remember the result as "the      |
//| lines that were there when this signal candle opened".           |
//+------------------------------------------------------------------+
void SRT_UpdateLines()
  {
   bool all_ready = true;
   int lines = 0;
   for(int k = 0; k < SRT_TFS; k++)
     {
      if(g_tf[k].want_sr <= 0 && !g_tf[k].want_trend)
         continue;
      if(!SRT_UpdateFrame(k) && !g_tf[k].valid)
         all_ready = false;
      if(g_tf[k].valid)
        {
         g_tf[k].saved = g_tf[k].now;
         lines += g_tf[k].now.n_sr + (g_tf[k].now.has_dn ? 1 : 0) + (g_tf[k].now.has_up ? 1 : 0);
        }
     }
   g_saved_ok = all_ready;
   if(all_ready)
      g_status = "watching " + IntegerToString(lines) + " lines";
   else
     {
      if(g_status != "waiting for price history")
         Print("SRTrend EA: waiting for the price history of every timeframe to load - no signals until then.");
      g_status = "waiting for price history";
     }
   SRT_UpdateValueArea();
   g_va_s_ok = g_va_ok; g_va_s_high = g_va_high; g_va_s_low = g_va_low; g_va_s_poc = g_va_poc;
   g_saved_for = iTime(_Symbol, g_sig_tf, 0);
   SRT_DrawLines();
   SRT_DrawValueArea();
  }

//+------------------------------------------------------------------+
//| Every reason not to open a trade right now. "" = go ahead.       |
//+------------------------------------------------------------------+
string SRT_EntryBlock()
  {
   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
      return "this is not a hedging account (the EA needs one position per trade)";
   if(InpMaxSpreadPoints > 0 && SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPoints)
      return StringFormat("spread %d points is over the %d limit", (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD), InpMaxSpreadPoints);
   if(SRT_OwnPositions() >= InpMaxPositions)
      return StringFormat("%d trades already open", InpMaxPositions);
   if(InpDailyLossPercent > 0.0)
     {
      double limit = AccountInfoDouble(ACCOUNT_BALANCE) * InpDailyLossPercent / 100.0;
      if(SRT_TodayResult() <= -limit)
        {
         if(!g_loss_noted)
           {
            PrintFormat("SRTrend EA: today's loss has reached %.2f%% of balance - no more new trades today.", InpDailyLossPercent);
            g_loss_noted = true;
           }
         return "daily loss limit reached";
        }
      g_loss_noted = false;
     }
   return "";
  }

//+------------------------------------------------------------------+
//| "Next higher high / lower low" target: the nearest earlier swing |
//| of the signal candles that is at least min_price. 0 = none.      |
//+------------------------------------------------------------------+
double SRT_FindSwingTarget(const int dir, const double min_price)
  {
   MqlRates q[];
   ArraySetAsSeries(q, true);
   int got = CopyRates(_Symbol, g_sig_tf, 1, InpTargetLookback, q);
   if(got < 2 * InpTargetSwing + 1)
      return 0.0;
   double h[], l[];
   ArrayResize(h, got); ArrayResize(l, got);
   for(int i = 0; i < got; i++)
     { h[i] = q[i].high; l[i] = q[i].low; }
   return SRT_SwingTarget(h, l, got, dir, InpTargetSwing, min_price);
  }

//+------------------------------------------------------------------+
//| Open one trade. dir: +1 buy, -1 sell. `line` is the price of the |
//| line behind the signal; candle_high / candle_low belong to the   |
//| signal candle. Stop and target follow the chosen modes.          |
//| True = an order was placed.                                      |
//+------------------------------------------------------------------+
bool SRT_Open(const int dir, const double line, const double atr, const string what,
              const double candle_high, const double candle_low)
  {
   string side = (dir > 0) ? "BUY" : "SELL";
   g_last_signal = TimeToString(TimeCurrent(), TIME_DATE | TIME_MINUTES) + " " + side + " - " + what;
   if(!InpTradingOn)
     {
      PrintFormat("SRTrend EA: signal %s - %s (trading is switched off, no order sent).", side, what);
      return false;
     }
   string block = SRT_EntryBlock();
   if(block != "")
     {
      PrintFormat("SRTrend EA: signal %s - %s skipped: %s.", side, what, block);
      return false;
     }
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double price = (dir > 0) ? ask : bid;
   double sl = SRT_StopPrice((int)InpStopMode, dir, price, line, InpStopATR * atr, InpStopPips * g_pip,
                             candle_high, candle_low, InpStopBufferPips * g_pip);
   double risk = (price - sl) * dir;
   long   stop_pts = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   if(stop_pts < 0)
      stop_pts = 0;
   double floor_dist = (ask - bid) + (double)stop_pts * _Point + _Point;
   if(risk < floor_dist)
     {
      PrintFormat("SRTrend EA: signal %s - %s skipped: the stop at %s would be on the wrong side of the price or closer than the broker allows.",
                  side, what, DoubleToString(sl, _Digits));
      return false;
     }
   if(InpMaxRiskATR > 0.0 && risk > InpMaxRiskATR * atr)
     {
      PrintFormat("SRTrend EA: signal %s - %s skipped: the stop would be %.1f ATR away (limit %.1f).", side, what, risk / atr, InpMaxRiskATR);
      return false;
     }
   bool lots_ok = true;
   double lots = SRT_Lots(risk, lots_ok);
   if(!lots_ok)
      return false;
   sl = NormalizeDouble(sl, _Digits);

   double tp = 0.0;
   if(InpTargetMode == SRT_TPRisk)
      tp = price + dir * InpTargetR * risk;
   else if(InpTargetMode == SRT_TPPips)
      tp = price + dir * InpTargetPips * g_pip;
   else if(InpTargetMode == SRT_TPSwing)
     {
      tp = SRT_FindSwingTarget(dir, price + dir * InpTargetMinR * risk);
      if(tp <= 0.0)
        {
         tp = (InpTargetR > 0.0) ? price + dir * InpTargetR * risk : 0.0;
         PrintFormat("SRTrend EA: no earlier %s far enough away for the target - using %.1f times the risk instead (0 = no target).",
                     (dir > 0 ? "high" : "low"), InpTargetR);
        }
     }
   if(tp != 0.0 && (tp - price) * dir < floor_dist)
     {
      PrintFormat("SRTrend EA: signal %s - %s skipped: the target would be closer than the broker allows.", side, what);
      return false;
     }
   if(tp != 0.0)
      tp = NormalizeDouble(tp, _Digits);

   trade.SetExpertMagicNumber(InpMagic);
   bool ok = (dir > 0) ? trade.Buy(lots, _Symbol, 0.0, sl, tp, "SRT " + what)
                       : trade.Sell(lots, _Symbol, 0.0, sl, tp, "SRT " + what);
   if(ok)
      PrintFormat("SRTrend EA: %s %.2f lots at %s, stop %s (%.1f pips), target %s (%s).", side, lots, DoubleToString(price, _Digits),
                  DoubleToString(sl, _Digits), risk / g_pip, (tp > 0.0 ? DoubleToString(tp, _Digits) : "none"), what);
   else
      PrintFormat("SRTrend EA: %s order FAILED, retcode=%u %s.", side, trade.ResultRetcode(), trade.ResultRetcodeDescription());
   return ok;
  }

//+------------------------------------------------------------------+
//| Mark a divergence that was traded: a line over the two highs     |
//| (sell) or under the two lows (buy) that the RSI disagreed with.  |
//+------------------------------------------------------------------+
void SRT_DrawDivergence(const int dir, const datetime t1, const double p1, const datetime t2, const double p2)
  {
   if(!InpDrawLines || t1 == 0 || t2 == 0)
      return;
   string name = "SRT_Div_" + IntegerToString((long)t2) + ((dir > 0) ? "_buy" : "_sell");
   if(ObjectFind(0, name) >= 0)
      return;
   ObjectCreate(0, name, OBJ_TREND, 0, t1, p1, t2, p2);
   ObjectSetInteger(0, name, OBJPROP_COLOR, (dir > 0) ? clrLime : clrOrangeRed);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, name, OBJPROP_TEXT, (dir > 0) ? "RSI divergence: buy" : "RSI divergence: sell");
  }

//+------------------------------------------------------------------+
//| Readings of the filters for the candle being tested.             |
//+------------------------------------------------------------------+
// A timeframe other than the signal candles' may be part-way through a bar: that bar
// counts as it stands. A bar that has only just opened does not.
int SRT_FirstBar(const ENUM_TIMEFRAMES tf)
  {
   return (iTime(_Symbol, tf, 0) >= iTime(_Symbol, g_sig_tf, 0)) ? 1 : 0;
  }

void SRT_ReadDivergence(datetime &bear_t1, double &bear_p1, datetime &bear_t2, double &bear_p2,
                        datetime &bull_t1, double &bull_p1, datetime &bull_t2, double &bull_p2)
  {
   g_f_bear_b = -1; g_f_bull_b = -1;
   if(InpDivFilter == SRT_DivOff)
      return;
   int want = InpDivLookback + InpDivSwing + 2 + 250;
   MqlRates d[];
   ArraySetAsSeries(d, true);
   int got = CopyRates(_Symbol, g_rsi_tf, SRT_FirstBar(g_rsi_tf), want, d);
   int usable = 0;
   double dh[], dl[], dc[], drsi[];
   if(got > InpRSIPeriod + 1)
     {
      ArrayResize(dh, got); ArrayResize(dl, got); ArrayResize(dc, got); ArrayResize(drsi, got);
      for(int i = 0; i < got; i++)
        { dh[i] = d[i].high; dl[i] = d[i].low; dc[i] = d[i].close; drsi[i] = 0.0; }
      usable = SRT_RSI(dc, got, InpRSIPeriod, drsi) - 4 * InpRSIPeriod;   // drop the values still settling
     }
   if(usable < InpDivRecentBars + 2 * InpDivSwing + 1)
     {
      if(!g_div_noted)
         PrintFormat("SRTrend EA: only %d %s candles of history - too few for the RSI divergence filter, so filtered trades are not taken yet.",
                     MathMax(got, 0), EnumToString(g_rsi_tf));
      g_div_noted = true;
      return;
     }
   g_f_bear_b = SRT_Divergence(dh, dl, drsi, usable, -1, InpDivRecentBars, InpDivLookback, InpDivSwing, InpDivMinRSI);
   g_f_bull_b = SRT_Divergence(dh, dl, drsi, usable, +1, InpDivRecentBars, InpDivLookback, InpDivSwing, InpDivMinRSI);
   int hi_i = 0, lo_i = 0;
   for(int i = 1; i < InpDivRecentBars; i++)
     {
      if(dh[i] > dh[hi_i]) hi_i = i;
      if(dl[i] < dl[lo_i]) lo_i = i;
     }
   if(g_f_bear_b >= 0)
     { bear_t1 = d[g_f_bear_b].time; bear_p1 = dh[g_f_bear_b]; bear_t2 = d[hi_i].time; bear_p2 = dh[hi_i]; }
   if(g_f_bull_b >= 0)
     { bull_t1 = d[g_f_bull_b].time; bull_p1 = dl[g_f_bull_b]; bull_t2 = d[lo_i].time; bull_p2 = dl[lo_i]; }
  }

void SRT_ReadOBV()
  {
   g_f_obv = 0; g_f_obv_ready = false;
   if(!InpOBV_On)
      return;
   int want = InpOBV_MAPeriod + 1;
   MqlRates q[];
   ArraySetAsSeries(q, true);
   if(CopyRates(_Symbol, g_obv_tf, SRT_FirstBar(g_obv_tf), want, q) != want)
      return;
   double c[], v[];
   ArrayResize(c, want); ArrayResize(v, want);
   for(int i = 0; i < want; i++)
     { c[i] = q[i].close; v[i] = (double)q[i].tick_volume; }
   g_f_obv = SRT_OBVState(c, v, want, InpOBV_MAPeriod);
   g_f_obv_ready = true;
  }

void SRT_ReadDollar()
  {
   g_f_usd = 0; g_f_usd_ready = false;
   if(!InpUSDX_On || g_usd_role == 0)
      return;
   double c[];
   ArraySetAsSeries(c, true);
   if(CopyClose(InpUSDX_Symbol, InpUSDX_TF, 1, InpUSDX_MAPeriod, c) != InpUSDX_MAPeriod)
      return;
   // dollar up: buy a pair that starts with USD, sell one that ends with USD
   g_f_usd = SRT_MAState(c, InpUSDX_MAPeriod, InpUSDX_MAPeriod) * g_usd_role;
   g_f_usd_ready = true;
  }

//+------------------------------------------------------------------+
//| "" = the signal passes every filter that is switched on;         |
//| otherwise the reason it is refused. sig: +-1 touch, +-2 break.   |
//+------------------------------------------------------------------+
string SRT_FilterBlock(const int sig, const double close)
  {
   int  dir = (sig > 0) ? 1 : -1;
   bool is_touch = (sig == 1 || sig == -1);
   if(InpDivFilter == SRT_DivAll || (InpDivFilter == SRT_DivTouch && is_touch))
     {
      if(((dir > 0) ? g_f_bull_b : g_f_bear_b) < 0)
         return "there is no RSI divergence";
     }
   if(InpOBV_On)
     {
      if(!g_f_obv_ready)
         return "the OBV could not be read";
      if(g_f_obv != dir)
         return (dir > 0) ? "the OBV is not above its average" : "the OBV is not below its average";
     }
   if(InpUSDX_On && g_usd_role != 0)
     {
      if(!g_f_usd_ready)
         return "the dollar index (" + InpUSDX_Symbol + ") could not be read";
      if(g_f_usd != 0 && g_f_usd != dir)
         return "the dollar index points the other way";
     }
   if(InpVA_Filter)
     {
      if(!g_va_s_ok)
         return "the value area is not ready";
      bool want_below = (is_touch == (dir > 0));     // touch-buy and break-sell belong below the POC
      if(want_below && close >= g_va_s_poc)
         return "price is not below the value area's POC";
      if(!want_below && close <= g_va_s_poc)
         return "price is not above the value area's POC";
     }
   return "";
  }

//+------------------------------------------------------------------+
//| Test the signal candle that just closed against the lines that   |
//| were there when it opened. At most one buy and one sell come out |
//| of a candle; if both appear, neither is taken.                   |
//+------------------------------------------------------------------+
void SRT_CheckSignals()
  {
   int need = InpATRPeriod + 3;
   MqlRates r[];
   ArraySetAsSeries(r, true);
   if(CopyRates(_Symbol, g_sig_tf, 1, need, r) != need)
      return;                                        // index 0 = the candle that just closed
   double h[], l[], c[];
   ArrayResize(h, need); ArrayResize(l, need); ArrayResize(c, need);
   for(int i = 0; i < need; i++)
     { h[i] = r[i].high; l[i] = r[i].low; c[i] = r[i].close; }
   double atr = SRT_ATR(h, l, c, 0, InpATRPeriod);
   if(atr <= 0.0)
      return;
   double zone = InpZoneATR * atr, buf = InpBreakATR * atr;
   long cooldown = (long)InpCooldownBars * PeriodSeconds(g_sig_tf);

   //--- the filters, read once for this candle
   datetime bear_t1 = 0, bear_t2 = 0, bull_t1 = 0, bull_t2 = 0;
   double   bear_p1 = 0.0, bear_p2 = 0.0, bull_p1 = 0.0, bull_p2 = 0.0;
   SRT_ReadDivergence(bear_t1, bear_p1, bear_t2, bear_p2, bull_t1, bull_p1, bull_t2, bull_p2);
   SRT_ReadOBV();
   SRT_ReadDollar();

   //--- every line that can give a signal: frame SRT_TFS = the value area
   int max_c = SRT_TFS * SRT_SLOTS + 2, n_c = 0;
   int    c_k[], c_slot[];
   double c_prev[], c_now[];
   bool   c_touch[], c_brk[];
   string c_label[];
   ArrayResize(c_k, max_c); ArrayResize(c_slot, max_c); ArrayResize(c_prev, max_c); ArrayResize(c_now, max_c);
   ArrayResize(c_touch, max_c); ArrayResize(c_brk, max_c); ArrayResize(c_label, max_c);
   for(int k = SRT_TFS - 1; k >= 0; k--)              // highest timeframe first
     {
      if(!g_tf[k].valid)
         continue;
      for(int slot = 0; slot < SRT_SLOTS; slot++)
        {
         double prev_v = 0.0, now_v = 0.0;
         if(slot < SRT_MAXLINES)
           {
            if(slot >= g_tf[k].saved.n_sr)
               continue;
            prev_v = g_tf[k].saved.sr[slot];
            now_v  = prev_v;
            c_touch[n_c] = InpTouchSR;
            c_brk[n_c]   = InpSRBreak;
            c_label[n_c] = g_tf[k].tag + " S/R line " + IntegerToString(slot + 1);
           }
         else
           {
            bool is_dn = (slot == SRT_MAXLINES);
            if(!g_tf[k].want_trend || !(is_dn ? g_tf[k].saved.has_dn : g_tf[k].saved.has_up))
               continue;
            datetime t_old = is_dn ? g_tf[k].saved.dn_t_old : g_tf[k].saved.up_t_old;
            double   p_old = is_dn ? g_tf[k].saved.dn_p_old : g_tf[k].saved.up_p_old;
            datetime t_new = is_dn ? g_tf[k].saved.dn_t_new : g_tf[k].saved.up_t_new;
            double   p_new = is_dn ? g_tf[k].saved.dn_p_new : g_tf[k].saved.up_p_new;
            if(!SRT_TrendValueAt(g_tf[k].tf, t_old, p_old, t_new, p_new, r[1].time, prev_v)
               || !SRT_TrendValueAt(g_tf[k].tf, t_old, p_old, t_new, p_new, r[0].time, now_v))
               continue;
            c_touch[n_c] = InpTouchTrend;
            c_brk[n_c]   = InpTrendBreak;
            c_label[n_c] = g_tf[k].tag + (is_dn ? " falling trend line" : " rising trend line");
           }
         c_k[n_c] = k; c_slot[n_c] = slot; c_prev[n_c] = prev_v; c_now[n_c] = now_v;
         n_c++;
        }
     }
   if(InpVA_Lines && g_va_s_ok)
     {
      for(int v = 0; v < 2; v++)
        {
         c_k[n_c] = SRT_TFS; c_slot[n_c] = v;
         c_prev[n_c] = (v == 0) ? g_va_s_high : g_va_s_low;
         c_now[n_c]  = c_prev[n_c];
         c_touch[n_c] = InpTouchSR; c_brk[n_c] = InpSRBreak;
         c_label[n_c] = (v == 0) ? "value area high" : "value area low";
         n_c++;
        }
     }

   int    buy_i = -1, sell_i = -1;
   string buy_what = "", sell_what = "";
   bool   buy_div = false, sell_div = false;
   for(int i = 0; i < n_c; i++)
     {
      if(!c_touch[i] && !c_brk[i])
         continue;
      datetime last = (c_k[i] < SRT_TFS) ? g_tf[c_k[i]].last_trade[c_slot[i]] : g_va_last[c_slot[i]];
      if(last != 0 && (long)(r[0].time - last) < cooldown)
         continue;                                   // this line traded a moment ago
      int sig = SRT_LineSignal(c_prev[i], c_now[i], r[1].high, r[1].low, r[1].close,
                               r[0].high, r[0].low, r[0].close, zone, buf, c_touch[i], c_brk[i]);
      if(sig == 0)
         continue;
      if((sig > 0 && InpSides == SRT_SellOnly) || (sig < 0 && InpSides == SRT_BuyOnly))
         continue;
      bool is_touch = (sig == 1 || sig == -1);
      string what = (is_touch ? "touch of " : "break of ") + c_label[i];
      string refused = SRT_FilterBlock(sig, r[0].close);
      if(refused != "")
        {
         PrintFormat("SRTrend EA: %s would be a %s, but %s - not traded.", what, (sig > 0 ? "buy" : "sell"), refused);
         continue;
        }
      bool with_div = (InpDivFilter == SRT_DivAll || (InpDivFilter == SRT_DivTouch && is_touch));
      if(sig > 0 && buy_i < 0)
        { buy_i = i; buy_what = what; buy_div = with_div; }
      if(sig < 0 && sell_i < 0)
        { sell_i = i; sell_what = what; sell_div = with_div; }
     }

   if(buy_i >= 0 && sell_i >= 0)
     {
      PrintFormat("SRTrend EA: one candle gave a buy (%s) and a sell (%s) - neither is taken.", buy_what, sell_what);
      return;
     }
   int pick = (buy_i >= 0) ? buy_i : sell_i;
   if(pick < 0)
      return;
   int dir = (buy_i >= 0) ? 1 : -1;
   // the line is used, whether or not the order goes through
   if(c_k[pick] < SRT_TFS)
      g_tf[c_k[pick]].last_trade[c_slot[pick]] = r[0].time;
   else
      g_va_last[c_slot[pick]] = r[0].time;
   if(dir > 0 && buy_div)
     {
      PrintFormat("SRTrend EA: RSI divergence (%s) - price made a lower low than an earlier swing, the RSI a higher low.", EnumToString(g_rsi_tf));
      SRT_DrawDivergence(+1, bull_t1, bull_p1, bull_t2, bull_p2);
     }
   if(dir < 0 && sell_div)
     {
      PrintFormat("SRTrend EA: RSI divergence (%s) - price made a higher high than an earlier swing, the RSI a lower high.", EnumToString(g_rsi_tf));
      SRT_DrawDivergence(-1, bear_t1, bear_p1, bear_t2, bear_p2);
     }
   SRT_Open(dir, c_now[pick], atr, (dir > 0) ? buy_what : sell_what, r[0].high, r[0].low);
  }

//+------------------------------------------------------------------+
//| Open trades: time exit, break-even and trailing stop.            |
//| Runs on every tick.                                              |
//+------------------------------------------------------------------+
void SRT_ManageExits()
  {
   bool stops_on = (InpBE_On || InpTrailMode != SRT_TrailOff);
   if((InpMaxHoldBars <= 0 && !stops_on) || PositionsTotal() == 0)
      return;
   datetime now = TimeCurrent();
   long limit = (long)InpMaxHoldBars * PeriodSeconds(g_sig_tf);
   long stop_pts = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long freeze_pts = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   if(freeze_pts > stop_pts)
      stop_pts = freeze_pts;
   if(stop_pts < 0)
      stop_pts = 0;
   double min_dist = (double)stop_pts * _Point + _Point;
   double step = MathMax(InpTrailStepPips * g_pip, _Point);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   bool   candles_read = false;
   double candles_low = 0.0, candles_high = 0.0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      datetime opened = (datetime)PositionGetInteger(POSITION_TIME);
      int    dir   = ((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      double entry = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl    = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      double profit = PositionGetDouble(POSITION_PROFIT);

      if(InpMaxHoldBars > 0 && (long)(now - opened) >= limit)
        {
         trade.SetExpertMagicNumber(InpMagic);
         if(trade.PositionClose(ticket))
            PrintFormat("SRTrend EA: closed #%I64u after its holding time, result %.2f.", ticket, profit);
         else
            PrintFormat("SRTrend EA: closing #%I64u FAILED, retcode=%u %s - will try again on the next tick.",
                        ticket, trade.ResultRetcode(), trade.ResultRetcodeDescription());
         continue;
        }
      if(!stops_on)
         continue;

      double candle_stop = 0.0;
      if(InpTrailMode == SRT_TrailCandles)
        {
         if(!candles_read)
           {
            candles_read = true;
            double ch[], cl[];
            if(CopyHigh(_Symbol, g_sig_tf, 1, InpTrailCandles, ch) == InpTrailCandles
               && CopyLow(_Symbol, g_sig_tf, 1, InpTrailCandles, cl) == InpTrailCandles)
              {
               candles_high = ch[0]; candles_low = cl[0];
               for(int j = 1; j < InpTrailCandles; j++)
                 {
                  if(ch[j] > candles_high) candles_high = ch[j];
                  if(cl[j] < candles_low) candles_low = cl[j];
                 }
              }
           }
         if(candles_low > 0.0)
            candle_stop = (dir > 0) ? candles_low - InpStopBufferPips * g_pip : candles_high + InpStopBufferPips * g_pip;
        }
      double price = (dir > 0) ? bid : ask;          // the price the trade would close at
      double new_sl = SRT_NewStop(dir, entry, sl, price,
                                  (InpBE_On ? InpBE_TriggerPips * g_pip : 0.0), InpBE_LockPips * g_pip,
                                  InpTrailStartPips * g_pip,
                                  ((InpTrailMode == SRT_TrailPips) ? InpTrailDistancePips * g_pip : 0.0),
                                  candle_stop, min_dist, step);
      if(new_sl <= 0.0)
         continue;
      new_sl = NormalizeDouble(new_sl, _Digits);
      if(sl > 0.0 && (new_sl - sl) * dir < _Point)
         continue;
      trade.SetExpertMagicNumber(InpMagic);
      if(trade.PositionModify(ticket, new_sl, tp))
         PrintFormat("SRTrend EA: stop of #%I64u moved from %s to %s.", ticket, DoubleToString(sl, _Digits), DoubleToString(new_sl, _Digits));
      else if(now - g_modify_fail >= 60)
        {
         g_modify_fail = now;
         PrintFormat("SRTrend EA: moving the stop of #%I64u FAILED, retcode=%u %s.",
                     ticket, trade.ResultRetcode(), trade.ResultRetcodeDescription());
        }
     }
  }

void SRT_ShowStatus()
  {
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))
      return;
   Comment(StringFormat("SRTrend EA  |  %s  |  open trades %d of %d  |  trading %s\nfilters: %s\nlast signal: %s",
                        g_status, SRT_OwnPositions(), InpMaxPositions, (InpTradingOn ? "ON" : "OFF (signals only)"),
                        g_filters, g_last_signal));
  }

//+------------------------------------------------------------------+
//| Expert initialization                                             |
//+------------------------------------------------------------------+
int OnInit()
  {
   bool   sr_on[SRT_TFS];
   int    lines[SRT_TFS];
   bool   trend[SRT_TFS];
   sr_on[0] = InpM5_SR;  lines[0] = InpM5_Lines;  trend[0] = InpM5_Trend;
   sr_on[1] = InpM15_SR; lines[1] = InpM15_Lines; trend[1] = InpM15_Trend;
   sr_on[2] = InpH1_SR;  lines[2] = InpH1_Lines;  trend[2] = InpH1_Trend;
   sr_on[3] = InpH4_SR;  lines[3] = InpH4_Lines;  trend[3] = InpH4_Trend;
   sr_on[4] = InpD1_SR;  lines[4] = InpD1_Lines;  trend[4] = InpD1_Trend;
   sr_on[5] = InpW1_SR;  lines[5] = InpW1_Lines;  trend[5] = InpW1_Trend;
   sr_on[6] = InpMN1_SR; lines[6] = InpMN1_Lines; trend[6] = InpMN1_Trend;
   ENUM_TIMEFRAMES tfs[SRT_TFS] = {PERIOD_M5, PERIOD_M15, PERIOD_H1, PERIOD_H4, PERIOD_D1, PERIOD_W1, PERIOD_MN1};
   string tags[SRT_TFS]         = {"M5", "M15", "H1", "H4", "D1", "W1", "MN1"};
   color  clrs[SRT_TFS]         = {clrTeal, clrChocolate, clrRoyalBlue, clrBrown, clrRed, clrPurple, clrMaroon};

   for(int k = 0; k < SRT_TFS; k++)
     {
      if(sr_on[k] && (lines[k] < 1 || lines[k] > SRT_MAXLINES))
        {
         PrintFormat("SRTrend EA: %s is switched on, so its number of lines must be between 1 and %d.", tags[k], SRT_MAXLINES);
         return INIT_PARAMETERS_INCORRECT;
        }
     }
   if(InpSR_Depth < 2 || InpSR_Backstep < 1 || InpSR_Backstep >= InpSR_Depth || InpSR_Deviation < 0
      || InpTL_Depth < 2 || InpTL_Backstep < 1 || InpTL_Backstep >= InpTL_Depth || InpTL_Deviation < 0)
     {
      Print("SRTrend EA: ZigZag settings are not valid (depth >= 2, 1 <= backstep < depth, deviation >= 0).");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpATRPeriod < 2 || InpZoneATR < 0.0 || InpBreakATR < 0.0 || InpMaxPositions < 1 || InpCooldownBars < 0
      || InpMaxHoldBars < 0 || InpMaxRiskATR < 0.0 || InpPipPoints < 1)
     {
      Print("SRTrend EA: signal settings are not valid.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if((InpStopMode == SRT_StopLineATR && InpStopATR <= 0.0) || (InpStopMode == SRT_StopPips && InpStopPips <= 0.0)
      || InpStopBufferPips < 0.0)
     {
      Print("SRTrend EA: the stop-loss setting for the chosen stop mode must be above 0.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpTargetR < 0.0 || (InpTargetMode == SRT_TPRisk && InpTargetR <= 0.0) || (InpTargetMode == SRT_TPPips && InpTargetPips <= 0.0)
      || (InpTargetMode == SRT_TPSwing && (InpTargetSwing < 1 || InpTargetLookback < 2 * InpTargetSwing + 1 || InpTargetMinR < 0.0)))
     {
      Print("SRTrend EA: the take-profit setting for the chosen target mode is not valid.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpTargetMode == SRT_TPNone && InpTrailMode == SRT_TrailOff && InpMaxHoldBars <= 0)
      Print("SRTrend EA: NOTE - no target, no trailing stop and no time exit: a trade can only end at its stop-loss or by hand.");
   if((InpBE_On && (InpBE_TriggerPips <= 0.0 || InpBE_LockPips < 0.0 || InpBE_LockPips >= InpBE_TriggerPips))
      || (InpTrailMode == SRT_TrailPips && (InpTrailDistancePips <= 0.0 || InpTrailStartPips < 0.0))
      || (InpTrailMode == SRT_TrailCandles && InpTrailCandles < 1) || InpTrailStepPips < 0.0)
     {
      Print("SRTrend EA: break-even / trailing settings are not valid (the break-even lock must be smaller than its trigger).");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpLotMode == SRT_LotRisk && InpRiskPercent <= 0.0)
     {
      Print("SRTrend EA: the risk % must be above 0.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpDivFilter != SRT_DivOff && (InpRSIPeriod < 2 || InpDivRecentBars < 1 || InpDivSwing < 1
      || InpDivLookback < InpDivRecentBars + InpDivSwing || InpDivMinRSI < 0.0))
     {
      Print("SRTrend EA: RSI divergence settings are not valid (the lookback must reach past the recent candles plus the swing size).");
      return INIT_PARAMETERS_INCORRECT;
     }
   if((InpOBV_On && InpOBV_MAPeriod < 2) || (InpUSDX_On && InpUSDX_MAPeriod < 2))
     {
      Print("SRTrend EA: the OBV and USDX averages need at least 2 candles.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if((InpVA_Filter || InpVA_Lines) && ((InpVA_Period != PERIOD_D1 && InpVA_Period != PERIOD_W1 && InpVA_Period != PERIOD_MN1)
      || InpVA_Percent <= 0.0 || InpVA_Percent > 100.0))
     {
      Print("SRTrend EA: the value area period must be D1, W1 or MN1 and its share between 0 and 100 %.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(!InpTrendBreak && !InpSRBreak && !InpTouchSR && !InpTouchTrend)
     {
      Print("SRTrend EA: switch on at least one of the four things to trade.");
      return INIT_PARAMETERS_INCORRECT;
     }

   g_sig_tf = (InpSignalTF == PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)_Period : InpSignalTF;
   g_rsi_tf = (InpRSI_TF == PERIOD_CURRENT) ? g_sig_tf : InpRSI_TF;
   g_obv_tf = (InpOBV_TF == PERIOD_CURRENT) ? g_sig_tf : InpOBV_TF;
   g_pip    = _Point * InpPipPoints;

   int used = 0;
   for(int k = 0; k < SRT_TFS; k++)
     {
      g_tf[k].tf = tfs[k]; g_tf[k].tag = tags[k]; g_tf[k].clr = clrs[k];
      g_tf[k].want_sr = sr_on[k] ? lines[k] : 0; g_tf[k].want_trend = trend[k];
      g_tf[k].valid = false; g_tf[k].short_noted = false;
      g_tf[k].bar_time = 0; g_tf[k].bar_high = 0.0; g_tf[k].bar_low = 0.0; g_tf[k].bar_count = 0;
      g_tf[k].now.n_sr = 0; g_tf[k].now.has_dn = false; g_tf[k].now.has_up = false;
      g_tf[k].saved.n_sr = 0; g_tf[k].saved.has_dn = false; g_tf[k].saved.has_up = false;
      for(int n = 0; n < SRT_SLOTS; n++)
         g_tf[k].last_trade[n] = 0;
      if(sr_on[k] || trend[k])
         used++;
     }
   if(used == 0 && !InpVA_Lines)
     {
      Print("SRTrend EA: every timeframe is switched off.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(ArrayResize(g_zz, SRT_ZBUF) != SRT_ZBUF)
     {
      Print("SRTrend EA: out of memory.");
      return INIT_FAILED;
     }

   //--- dollar index: which way does a rising dollar push this symbol?
   g_usd_role = 0;
   if(InpUSDX_On)
     {
      if(!SymbolSelect(InpUSDX_Symbol, true))
        {
         PrintFormat("SRTrend EA: this broker has no symbol called \"%s\". Put your broker's name for the dollar index in InpUSDX_Symbol, or switch the USDX filter off.",
                     InpUSDX_Symbol);
         return INIT_PARAMETERS_INCORRECT;
        }
      if(SymbolInfoString(_Symbol, SYMBOL_CURRENCY_BASE) == "USD")
         g_usd_role = 1;
      else if(SymbolInfoString(_Symbol, SYMBOL_CURRENCY_PROFIT) == "USD")
         g_usd_role = -1;
      if(g_usd_role == 0)
         PrintFormat("SRTrend EA: NOTE - %s has no US dollar in it, so the USDX filter does nothing on this chart.", _Symbol);
     }

   g_filters = "RSI divergence " + ((InpDivFilter == SRT_DivOff) ? "off" : ((InpDivFilter == SRT_DivTouch) ? "touches " : "all ")
               + ((InpDivFilter == SRT_DivOff) ? "" : EnumToString(g_rsi_tf)))
               + "  |  OBV " + (InpOBV_On ? "on" : "off")
               + "  |  USDX " + (InpUSDX_On ? ((g_usd_role == 0) ? "on (no dollar in this symbol)" : "on") : "off")
               + "  |  value area " + (InpVA_Filter ? "filter" : (InpVA_Lines ? "lines" : "off"));

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(InpSlippagePoints);

   g_last_bar = 0; g_saved_for = 0; g_saved_ok = false; g_div_noted = false;
   g_va_ok = false; g_va_for = 0; g_va_noted = false; g_va_s_ok = false;
   g_va_last[0] = 0; g_va_last[1] = 0;
   g_modify_fail = 0;
   if(AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_DEMO && !MQLInfoInteger(MQL_TESTER))
      Print("SRTrend EA: WARNING - this is not a demo account. This EA is new and has not been shown to be profitable.");
   PrintFormat("SRTrend EA: started on %s, signal candles %s. Trend break %s, S/R break %s, S/R touch %s, trend touch %s. Filters: %s. Trading %s.",
               _Symbol, EnumToString(g_sig_tf), (InpTrendBreak ? "on" : "off"), (InpSRBreak ? "on" : "off"),
               (InpTouchSR ? "on" : "off"), (InpTouchTrend ? "on" : "off"), g_filters, (InpTradingOn ? "ON" : "OFF"));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0, "SRT_");
   Comment("");
  }

//+------------------------------------------------------------------+
//| Expert tick                                                       |
//+------------------------------------------------------------------+
void OnTick()
  {
   SRT_ManageExits();

   datetime cur = iTime(_Symbol, g_sig_tf, 0);
   if(cur == 0 || cur == g_last_bar)
      return;
   bool first_run = (g_last_bar == 0);
   g_last_bar = cur;

   // 1. The signal candle that just closed, against the lines saved when it opened.
   //    It must be the candle directly before this one: a weekend or holiday gap is
   //    fine (up to 4 days), a longer silence means the signal is old news.
   datetime closed = iTime(_Symbol, g_sig_tf, 1);
   bool in_step = (closed != 0 && (long)(cur - closed) <= (long)PeriodSeconds(g_sig_tf) + 4 * 86400);
   if(!first_run && in_step && g_saved_ok && g_saved_for == closed)
      SRT_CheckSignals();

   // 2. The lines as they stand now, for the candle that has just opened.
   SRT_UpdateLines();
   if(first_run)
      g_saved_for = 0;                               // worked out part-way through a candle: never test that candle
   SRT_ShowStatus();
  }
//+------------------------------------------------------------------+
