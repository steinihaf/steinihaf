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
//| Decisions are made once per closed candle of the signal          |
//| timeframe, against the lines that were already there when that   |
//| candle opened. The stop goes beyond the line; the target is a    |
//| multiple of the risk.                                            |
//|                                                                  |
//| STATUS: new and untested. Nothing here has been shown to make    |
//| money. Strategy Tester and demo account first.                   |
//| ONE FILE: needs no include folder and no indicator files.        |
//| Needs a hedging account (one position per trade).                |
//+------------------------------------------------------------------+
#property copyright "Stein + Claude"
#property version   "1.10"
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

enum SRT_SIDES
  {
   SRT_Both     = 0,   // Buy and sell
   SRT_BuyOnly  = 1,   // Buy only
   SRT_SellOnly = 2    // Sell only
  };

//+------------------------------------------------------------------+
//| Inputs                                                            |
//+------------------------------------------------------------------+
input group "=== Support / resistance lines: how many per timeframe (0 = none) ==="
input int    InpH4_Lines       = 2;      // H4: how many support/resistance lines
input int    InpD1_Lines       = 2;      // D1: how many support/resistance lines
input int    InpW1_Lines       = 2;      // W1: how many support/resistance lines
input int    InpMN1_Lines      = 0;      // MN1: how many support/resistance lines

input group "=== Trend lines: which timeframes ==="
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
input int    InpATRPeriod      = 14;     // Candles used for the average candle size (ATR)
input double InpZoneATR        = 0.15;   // Touch: price must come within this many ATR of the line
input double InpBreakATR       = 0.10;   // Break: the candle must close this many ATR beyond the line
input int    InpCooldownBars   = 5;      // After a trade on a line, leave that line alone for this many candles

input group "=== RSI divergence filter (measured on the signal candles) ==="
input SRT_DIVMODE InpDivFilter = SRT_DivTouch; // Which trades need RSI divergence
input int    InpRSIPeriod      = 14;     // RSI period
input int    InpDivRecentBars  = 5;      // The new high / low must be within this many last candles
input int    InpDivLookback    = 60;     // The earlier swing may be at most this many candles back
input int    InpDivSwing       = 3;      // Earlier swing: highest / lowest of this many candles on each side
input double InpDivMinRSI      = 2.0;    // The RSI must differ by at least this many points

input group "=== Stop, target, size ==="
input double InpStopATR        = 1.0;    // Stop: this many ATR beyond the line
input double InpMaxRiskATR     = 3.0;    // Skip the trade if the stop would be further than this many ATR from the entry
input double InpTargetR        = 2.0;    // Target: this many times the risk (0 = no target)
input int    InpMaxHoldBars    = 0;      // Close the trade after this many signal candles (0 = off)
input SRT_LOTMODE InpLotMode   = SRT_LotRisk; // How the lot size is set
input double InpFixedLots      = 0.01;   // Fixed lot
input double InpRiskPercent    = 0.5;    // Risk per trade, % of balance
input int    InpMaxPositions   = 2;      // Most trades open at the same time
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
//--- CORE END --------------------------------------------------------

//+------------------------------------------------------------------+
//| Globals                                                           |
//+------------------------------------------------------------------+
#define SRT_TFS    4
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
   g_saved_for = iTime(_Symbol, InpSignalTF, 0);
   SRT_DrawLines();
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
//| Open one trade. dir: +1 buy, -1 sell. `line` is the price of the |
//| line behind the signal: the stop goes InpStopATR x ATR beyond it,|
//| on the far side from the trade. True = an order was placed.      |
//+------------------------------------------------------------------+
bool SRT_Open(const int dir, const double line, const double atr, const string what)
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
   double sl = line - dir * InpStopATR * atr;
   double risk = (price - sl) * dir;
   long   stop_pts = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   if(stop_pts < 0)
      stop_pts = 0;
   double floor_dist = (ask - bid) + (double)stop_pts * _Point + _Point;
   if(risk < floor_dist)
     {
      PrintFormat("SRTrend EA: signal %s - %s skipped: price is already at or beyond where the stop would be.", side, what);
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
   double tp = (InpTargetR > 0.0) ? NormalizeDouble(price + dir * InpTargetR * risk, _Digits) : 0.0;
   trade.SetExpertMagicNumber(InpMagic);
   bool ok = (dir > 0) ? trade.Buy(lots, _Symbol, 0.0, sl, tp, "SRT " + what)
                       : trade.Sell(lots, _Symbol, 0.0, sl, tp, "SRT " + what);
   if(ok)
      PrintFormat("SRTrend EA: %s %.2f lots at %s, stop %s, target %s (%s).", side, lots, DoubleToString(price, _Digits),
                  DoubleToString(sl, _Digits), (tp > 0.0 ? DoubleToString(tp, _Digits) : "none"), what);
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
//| Test the signal candle that just closed against the lines that   |
//| were there when it opened. At most one buy and one sell come out |
//| of a candle; if both appear, neither is taken.                   |
//+------------------------------------------------------------------+
void SRT_CheckSignals()
  {
   int need = InpATRPeriod + 3;
   MqlRates r[];
   ArraySetAsSeries(r, true);
   if(CopyRates(_Symbol, InpSignalTF, 1, need, r) != need)
      return;                                        // index 0 = the candle that just closed
   double h[], l[], c[];
   ArrayResize(h, need); ArrayResize(l, need); ArrayResize(c, need);
   for(int i = 0; i < need; i++)
     { h[i] = r[i].high; l[i] = r[i].low; c[i] = r[i].close; }
   double atr = SRT_ATR(h, l, c, 0, InpATRPeriod);
   if(atr <= 0.0)
      return;
   double zone = InpZoneATR * atr, buf = InpBreakATR * atr;
   long cooldown = (long)InpCooldownBars * PeriodSeconds(InpSignalTF);

   // RSI divergence on the closed signal candles: bear_b / bull_b = how many candles back
   // the earlier swing is, -1 = no divergence.
   int bear_b = -1, bull_b = -1;
   datetime bear_t1 = 0, bear_t2 = 0, bull_t1 = 0, bull_t2 = 0;
   double   bear_p1 = 0.0, bear_p2 = 0.0, bull_p1 = 0.0, bull_p2 = 0.0;
   if(InpDivFilter != SRT_DivOff)
     {
      int want = InpDivLookback + InpDivSwing + 2 + 250;
      MqlRates d[];
      ArraySetAsSeries(d, true);
      int got = CopyRates(_Symbol, InpSignalTF, 1, want, d);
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
                        MathMax(got, 0), EnumToString(InpSignalTF));
         g_div_noted = true;
        }
      else
        {
         bear_b = SRT_Divergence(dh, dl, drsi, usable, -1, InpDivRecentBars, InpDivLookback, InpDivSwing, InpDivMinRSI);
         bull_b = SRT_Divergence(dh, dl, drsi, usable, +1, InpDivRecentBars, InpDivLookback, InpDivSwing, InpDivMinRSI);
         int hi_i = 0, lo_i = 0;
         for(int i = 1; i < InpDivRecentBars; i++)
           {
            if(dh[i] > dh[hi_i]) hi_i = i;
            if(dl[i] < dl[lo_i]) lo_i = i;
           }
         if(bear_b >= 0)
           { bear_t1 = d[bear_b].time; bear_p1 = dh[bear_b]; bear_t2 = d[hi_i].time; bear_p2 = dh[hi_i]; }
         if(bull_b >= 0)
           { bull_t1 = d[bull_b].time; bull_p1 = dl[bull_b]; bull_t2 = d[lo_i].time; bull_p2 = dl[lo_i]; }
        }
     }

   int    buy_k = -1, sell_k = -1, buy_slot = -1, sell_slot = -1;
   double buy_line = 0.0, sell_line = 0.0;
   string buy_what = "", sell_what = "";
   bool   buy_div = false, sell_div = false;

   for(int k = SRT_TFS - 1; k >= 0; k--)              // highest timeframe first
     {
      if(!g_tf[k].valid)
         continue;
      for(int slot = 0; slot < SRT_SLOTS; slot++)
        {
         double prev_v = 0.0, now_v = 0.0;
         bool touch = false, brk = false;
         string label = "";
         if(slot < SRT_MAXLINES)
           {
            if(slot >= g_tf[k].saved.n_sr)
               continue;
            prev_v = g_tf[k].saved.sr[slot];
            now_v  = prev_v;
            touch  = InpTouchSR;
            brk    = InpSRBreak;
            label  = g_tf[k].tag + " S/R line " + IntegerToString(slot + 1);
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
            touch = InpTouchTrend;
            brk   = InpTrendBreak;
            label = g_tf[k].tag + (is_dn ? " falling trend line" : " rising trend line");
           }
         if(!touch && !brk)
            continue;
         if(g_tf[k].last_trade[slot] != 0 && (long)(r[0].time - g_tf[k].last_trade[slot]) < cooldown)
            continue;                                // this line traded a moment ago
         int sig = SRT_LineSignal(prev_v, now_v, r[1].high, r[1].low, r[1].close,
                                  r[0].high, r[0].low, r[0].close, zone, buf, touch, brk);
         if(sig == 0)
            continue;
         bool is_touch = (sig == 1 || sig == -1);
         string what = (is_touch ? "touch of " : "break of ") + label;
         bool filtered = (InpDivFilter == SRT_DivAll || (InpDivFilter == SRT_DivTouch && is_touch));
         if(filtered && ((sig > 0) ? bull_b : bear_b) < 0)
           {
            PrintFormat("SRTrend EA: %s would be a %s, but there is no RSI divergence - not traded.",
                        what, (sig > 0 ? "buy" : "sell"));
            continue;
           }
         if(sig > 0 && buy_k < 0)
           { buy_k = k; buy_slot = slot; buy_line = now_v; buy_what = what; buy_div = filtered; }
         if(sig < 0 && sell_k < 0)
           { sell_k = k; sell_slot = slot; sell_line = now_v; sell_what = what; sell_div = filtered; }
        }
     }

   if(buy_k >= 0 && sell_k >= 0)
     {
      PrintFormat("SRTrend EA: one candle gave a buy (%s) and a sell (%s) - neither is taken.", buy_what, sell_what);
      return;
     }
   if(buy_k >= 0 && InpSides != SRT_SellOnly)
     {
      g_tf[buy_k].last_trade[buy_slot] = r[0].time;   // the line is used, whether or not the order goes through
      if(buy_div)
        {
         PrintFormat("SRTrend EA: RSI divergence - price made a lower low than %d candles ago, the RSI a higher low.", bull_b + 1);
         SRT_DrawDivergence(+1, bull_t1, bull_p1, bull_t2, bull_p2);
        }
      SRT_Open(+1, buy_line, atr, buy_what);
     }
   if(sell_k >= 0 && InpSides != SRT_BuyOnly)
     {
      g_tf[sell_k].last_trade[sell_slot] = r[0].time;
      if(sell_div)
        {
         PrintFormat("SRTrend EA: RSI divergence - price made a higher high than %d candles ago, the RSI a lower high.", bear_b + 1);
         SRT_DrawDivergence(-1, bear_t1, bear_p1, bear_t2, bear_p2);
        }
      SRT_Open(-1, sell_line, atr, sell_what);
     }
  }

//+------------------------------------------------------------------+
//| Optional time exit. Runs on every tick.                          |
//+------------------------------------------------------------------+
void SRT_ManageExits()
  {
   if(InpMaxHoldBars <= 0)
      return;
   datetime now = TimeCurrent();
   long limit = (long)InpMaxHoldBars * PeriodSeconds(InpSignalTF);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      datetime opened = (datetime)PositionGetInteger(POSITION_TIME);
      if((long)(now - opened) < limit)
         continue;
      double profit = PositionGetDouble(POSITION_PROFIT);
      trade.SetExpertMagicNumber(InpMagic);
      if(trade.PositionClose(ticket))
         PrintFormat("SRTrend EA: closed #%I64u after its holding time, result %.2f.", ticket, profit);
      else
         PrintFormat("SRTrend EA: closing #%I64u FAILED, retcode=%u %s - will try again on the next tick.",
                     ticket, trade.ResultRetcode(), trade.ResultRetcodeDescription());
     }
  }

void SRT_ShowStatus()
  {
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))
      return;
   Comment(StringFormat("SRTrend EA  |  %s  |  open trades %d of %d  |  trading %s\nlast signal: %s",
                        g_status, SRT_OwnPositions(), InpMaxPositions, (InpTradingOn ? "ON" : "OFF (signals only)"),
                        g_last_signal));
  }

//+------------------------------------------------------------------+
//| Expert initialization                                             |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpH4_Lines < 0 || InpH4_Lines > SRT_MAXLINES || InpD1_Lines < 0 || InpD1_Lines > SRT_MAXLINES
      || InpW1_Lines < 0 || InpW1_Lines > SRT_MAXLINES || InpMN1_Lines < 0 || InpMN1_Lines > SRT_MAXLINES)
     {
      PrintFormat("SRTrend EA: the number of lines per timeframe must be between 0 and %d.", SRT_MAXLINES);
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpSR_Depth < 2 || InpSR_Backstep < 1 || InpSR_Backstep >= InpSR_Depth || InpSR_Deviation < 0
      || InpTL_Depth < 2 || InpTL_Backstep < 1 || InpTL_Backstep >= InpTL_Depth || InpTL_Deviation < 0)
     {
      Print("SRTrend EA: ZigZag settings are not valid (depth >= 2, 1 <= backstep < depth, deviation >= 0).");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpATRPeriod < 2 || InpZoneATR < 0.0 || InpBreakATR < 0.0 || InpStopATR <= 0.0 || InpTargetR < 0.0
      || InpMaxPositions < 1 || InpCooldownBars < 0 || InpMaxHoldBars < 0 || InpMaxRiskATR < 0.0)
     {
      Print("SRTrend EA: signal / stop / target settings are not valid.");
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
   if(!InpTrendBreak && !InpSRBreak && !InpTouchSR && !InpTouchTrend)
     {
      Print("SRTrend EA: switch on at least one of the four things to trade.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(PeriodSeconds(InpSignalTF) < 60)
     {
      Print("SRTrend EA: choose a signal timeframe.");
      return INIT_PARAMETERS_INCORRECT;
     }

   ENUM_TIMEFRAMES tfs[SRT_TFS] = {PERIOD_H4, PERIOD_D1, PERIOD_W1, PERIOD_MN1};
   string tags[SRT_TFS]         = {"H4", "D1", "W1", "MN1"};
   color  clrs[SRT_TFS]         = {clrBrown, clrRed, clrPurple, clrMaroon};
   int    lines[SRT_TFS];
   bool   trend[SRT_TFS];
   lines[0] = InpH4_Lines; lines[1] = InpD1_Lines; lines[2] = InpW1_Lines; lines[3] = InpMN1_Lines;
   trend[0] = InpH4_Trend; trend[1] = InpD1_Trend; trend[2] = InpW1_Trend; trend[3] = InpMN1_Trend;
   int used = 0;
   for(int k = 0; k < SRT_TFS; k++)
     {
      g_tf[k].tf = tfs[k]; g_tf[k].tag = tags[k]; g_tf[k].clr = clrs[k];
      g_tf[k].want_sr = lines[k]; g_tf[k].want_trend = trend[k];
      g_tf[k].valid = false; g_tf[k].short_noted = false;
      g_tf[k].bar_time = 0; g_tf[k].bar_high = 0.0; g_tf[k].bar_low = 0.0; g_tf[k].bar_count = 0;
      g_tf[k].now.n_sr = 0; g_tf[k].now.has_dn = false; g_tf[k].now.has_up = false;
      g_tf[k].saved.n_sr = 0; g_tf[k].saved.has_dn = false; g_tf[k].saved.has_up = false;
      for(int s = 0; s < SRT_SLOTS; s++)
         g_tf[k].last_trade[s] = 0;
      if(lines[k] > 0 || trend[k])
         used++;
     }
   if(used == 0)
     {
      Print("SRTrend EA: every timeframe is switched off.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(ArrayResize(g_zz, SRT_ZBUF) != SRT_ZBUF)
     {
      Print("SRTrend EA: out of memory.");
      return INIT_FAILED;
     }
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(InpSlippagePoints);

   g_last_bar = 0; g_saved_for = 0; g_saved_ok = false; g_div_noted = false;
   if(AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_DEMO && !MQLInfoInteger(MQL_TESTER))
      Print("SRTrend EA: WARNING - this is not a demo account. This EA is new and has not been shown to be profitable.");
   PrintFormat("SRTrend EA: started on %s, signal candles %s. Trend break %s, S/R break %s, S/R touch %s, trend touch %s. RSI divergence filter: %s. Trading %s.",
               _Symbol, EnumToString(InpSignalTF), (InpTrendBreak ? "on" : "off"), (InpSRBreak ? "on" : "off"),
               (InpTouchSR ? "on" : "off"), (InpTouchTrend ? "on" : "off"),
               (InpDivFilter == SRT_DivOff ? "off" : (InpDivFilter == SRT_DivTouch ? "touch trades" : "all trades")),
               (InpTradingOn ? "ON" : "OFF"));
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

   datetime cur = iTime(_Symbol, InpSignalTF, 0);
   if(cur == 0 || cur == g_last_bar)
      return;
   bool first_run = (g_last_bar == 0);
   g_last_bar = cur;

   // 1. The signal candle that just closed, against the lines saved when it opened.
   //    It must be the candle directly before this one: a weekend or holiday gap is
   //    fine (up to 4 days), a longer silence means the signal is old news.
   datetime closed = iTime(_Symbol, InpSignalTF, 1);
   bool in_step = (closed != 0 && (long)(cur - closed) <= (long)PeriodSeconds(InpSignalTF) + 4 * 86400);
   if(!first_run && in_step && g_saved_ok && g_saved_for == closed)
      SRT_CheckSignals();

   // 2. The lines as they stand now, for the candle that has just opened.
   SRT_UpdateLines();
   if(first_run)
      g_saved_for = 0;                               // worked out part-way through a candle: never test that candle
   SRT_ShowStatus();
  }
//+------------------------------------------------------------------+
