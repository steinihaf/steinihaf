//+------------------------------------------------------------------+
//|                                               SRBreak60_EA.mq5   |
//| "60-minute break-through" Expert Advisor for XAUUSD.             |
//|                                                                  |
//| It draws the same support/resistance lines as the indicator      |
//| SRTrend_MT5_v2 (same ZigZag, same "skip the newest pivot" rule), |
//| by default the newest 2 lines of each timeframe and no trend     |
//| lines. When a one-minute candle touches one of those lines after |
//| price had stayed away from it for a while, the EA trades WITH    |
//| the move - it sells when price came down onto a line, buys when  |
//| price came up onto a line - and closes the trade 60 minutes      |
//| later. A wide protective stop guards against a runaway move.     |
//|                                                                  |
//| Decisions use closed one-minute candles only. A line counts only |
//| if it was already on the chart before the candle that touched it.|
//|                                                                  |
//| STATUS: research EA. The rule was measured on a data vendor's    |
//| one-minute prices, where it showed a small effect of about the   |
//| size of trading costs, and that data proved unreliable. It has   |
//| NOT been shown to make money. Strategy Tester and demo only.     |
//|                                                                  |
//| ONE FILE: needs no include folder and no indicator files.        |
//| Attach to an XAUUSD M1 chart.                                    |
//+------------------------------------------------------------------+
#property copyright "Stein + Claude"
#property version   "1.02"
#property description "Trades with the move through SRTrend support/resistance lines and exits after 60 minutes."
#property description "Research EA: Strategy Tester and demo account only."

#include <Trade\Trade.mqh>

enum B60_LOTMODE
  {
   B60_LotFixed = 0,   // Fixed lot
   B60_LotRisk  = 1    // Risk % of balance over the protective stop
  };

//+------------------------------------------------------------------+
//| Inputs                                                            |
//+------------------------------------------------------------------+
input group "=== Lines (same engine as the SRTrend_MT5_v2 indicator) ==="
input int    InpLinesPerTF     = 2;      // Support/resistance lines per timeframe (the indicator's "how many lines")
input bool   InpUseM5          = false;  // Use M5 lines
input bool   InpUseM15         = true;   // Use M15 lines
input bool   InpUseH1          = true;   // Use H1 lines
input bool   InpUseH4          = true;   // Use H4 lines
input bool   InpUseD1          = true;   // Use D1 lines
input bool   InpUseW1          = false;  // Use W1 lines (the Strategy Tester has too little weekly history for them)
input bool   InpUseMN1         = false;  // Use MN1 lines (same; a live chart has them, the tester does not)
input int    InpMinBars        = 200;    // A timeframe needs this many bars of history before its lines are used
input int    InpZZDepth        = 12;     // ZigZag depth (the indicator's y1)
input int    InpZZDeviation    = 6;      // ZigZag deviation, points (the indicator's y2)
input int    InpZZBackstep     = 3;      // ZigZag backstep (the indicator's y3)
input bool   InpDrawLines      = true;   // Draw the lines the EA is using

input group "=== Touch ==="
input int    InpSizeBars       = 60;     // Candles used to measure A, the size of a typical one-minute candle
input double InpZoneA          = 0.25;   // A line is touched when price comes within this many A of it
input int    InpFreshBars      = 10;     // Price must have stayed away from the line for this many candles first

input group "=== Trade ==="
input int    InpHoldMinutes    = 60;     // Close the trade this many minutes after it was opened
input double InpStopA          = 15.0;   // Protective stop, in A from the entry (0 = no stop - not advised)
input B60_LOTMODE InpLotMode   = B60_LotFixed; // How the lot size is set
input double InpFixedLots      = 0.01;   // Fixed lot
input double InpRiskPercent    = 0.25;   // Risk per trade, % of balance (needs the protective stop)
input int    InpMaxPositions   = 3;      // Most trades open at the same time
input int    InpMaxSpreadPoints = 40;    // Do not open a trade when the spread is above this (points, 0 = off)
input string InpFirstEntry     = "01:10"; // No new trades before this server time
input string InpLastEntry      = "22:50"; // No new trades after this server time (a trade needs its 60 minutes)
input string InpForceClose     = "23:50"; // Close everything still open at this server time
input double InpDailyLossPercent = 2.0;  // Stop opening trades after losing this % of balance in a day (0 = off)
input bool   InpTradingOn      = true;   // false = signals are logged and drawn, no orders are sent
input ulong  InpMagic          = 20261204; // Magic number
input int    InpSlippagePoints = 30;     // Max slippage for market orders (points)

//--- CORE BEGIN ------------------------------------------------------
// Pure arithmetic, no terminal calls. tools/ea_core_test compiles exactly
// this block and checks it against the Python study (scanner/goldscalp).
#define B60_ZBUF      2000     // the indicator scans at most this many bars per timeframe
#define B60_MAXLINES  8        // most lines per timeframe

double b60_hi_cand[B60_ZBUF];
double b60_lo_cand[B60_ZBUF];

//+------------------------------------------------------------------+
//| ZzInit() + ZzCompute() of SRTrend_MT5_v2, on arrays.             |
//| high[] / low[]: bars of one timeframe, index 0 = the bar still   |
//| forming, 1 = the last closed bar ... `bars` = how many there are.|
//| zz[] (size B60_ZBUF) receives the indicator's zzMain.            |
//+------------------------------------------------------------------+
void B60_ZigZag(const double &high[], const double &low[], const int bars, const int depth,
                const double deviation, const int backstep, double &zz[])
  {
   for(int i = 0; i < B60_ZBUF; i++)
     {
      zz[i] = 0.0;
      b60_hi_cand[i] = 0.0;
      b60_lo_cand[i] = 0.0;
     }
   int start = bars - depth;
   if(start > B60_ZBUF - backstep - 1)
      start = B60_ZBUF - backstep - 1;
   if(start < 1)
      return;
   double last_low = 0.0, last_high = 0.0, v = 0.0;
   for(int i = start; i >= 0; i--)
     {
      // lowest low of bars i .. i+depth-1  (iLow(iLowest(MODE_LOW, depth, i)))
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
               v = b60_lo_cand[i + b];
               if(v != 0.0 && v > lo)
                  b60_lo_cand[i + b] = 0.0;
              }
           }
        }
      if(low[i] == lo)
         b60_lo_cand[i] = lo;
      else
         b60_lo_cand[i] = 0.0;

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
               v = b60_hi_cand[i + b];
               if(v != 0.0 && v < hi)
                  b60_hi_cand[i + b] = 0.0;
              }
           }
        }
      if(high[i] == hi)
         b60_hi_cand[i] = hi;
      else
         b60_hi_cand[i] = 0.0;
     }

   int look_for = 0, last_high_idx = -1, last_low_idx = -1;
   double cur_low = 0.0, cur_high = 0.0;
   for(int i = start; i >= 0; i--)
     {
      if(look_for == 0)
        {
         if(cur_low == 0.0 && cur_high == 0.0)
           {
            if(b60_hi_cand[i] != 0.0)
              { cur_high = high[i]; last_high_idx = i; look_for = -1; zz[i] = cur_high; }
            if(b60_lo_cand[i] != 0.0)
              { cur_low = low[i]; last_low_idx = i; look_for = 1; zz[i] = cur_low; }
           }
        }
      else if(look_for == 1)
        {
         if(b60_lo_cand[i] != 0.0 && b60_lo_cand[i] < cur_low && b60_hi_cand[i] == 0.0)
           { zz[last_low_idx] = 0.0; last_low_idx = i; cur_low = b60_lo_cand[i]; zz[i] = cur_low; }
         if(b60_hi_cand[i] != 0.0 && b60_lo_cand[i] == 0.0)
           { cur_high = b60_hi_cand[i]; last_high_idx = i; zz[i] = cur_high; look_for = -1; }
        }
      else
        {
         if(b60_hi_cand[i] != 0.0 && b60_hi_cand[i] > cur_high && b60_lo_cand[i] == 0.0)
           { zz[last_high_idx] = 0.0; last_high_idx = i; cur_high = b60_hi_cand[i]; zz[i] = cur_high; }
         if(b60_lo_cand[i] != 0.0 && b60_hi_cand[i] == 0.0)
           { cur_low = b60_lo_cand[i]; last_low_idx = i; zz[i] = cur_low; look_for = 1; }
        }
     }
  }

//+------------------------------------------------------------------+
//| DrawSR() selection: the newest pivot is skipped, the next        |
//| max_lines pivots are the lines. Returns how many were found.     |
//+------------------------------------------------------------------+
int B60_SRLines(const double &zz[], const int max_lines, double &prices[])
  {
   int found = 0, seen = 0;
   for(int i = 0; i < B60_ZBUF && found < max_lines; i++)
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
//| A = twice the average absolute close-to-close change over n      |
//| candles, starting at close[first] (arrays run newest to oldest). |
//| Needs close[first .. first+n]. Returns 0 when n < 1.             |
//+------------------------------------------------------------------+
double B60_CandleSize(const double &close[], const int first, const int n)
  {
   if(n < 1)
      return 0.0;
   double sum = 0.0;
   for(int i = first; i < first + n; i++)
     {
      double d = close[i] - close[i + 1];
      if(d < 0.0)
         d = -d;
      sum += d;
     }
   return 2.0 * sum / n;
  }

//+------------------------------------------------------------------+
//| Did the candle that just closed freshly touch `price`?           |
//| high[] / low[]: index 0 = the candle that just closed, 1.. = the |
//| candles before it. Fresh = the previous fresh_bars candles all   |
//| stayed outside the zone on one side.                             |
//|  +1  price came DOWN onto the line (it was above)                |
//|  -1  price came UP onto the line (it was below)                  |
//|   0  no fresh touch                                              |
//+------------------------------------------------------------------+
int B60_Touch(const double &high[], const double &low[], const int fresh_bars,
              const double price, const double zone)
  {
   double min_low = low[1], max_high = high[1];
   for(int i = 2; i <= fresh_bars; i++)
     {
      if(low[i] < min_low)
         min_low = low[i];
      if(high[i] > max_high)
         max_high = high[i];
     }
   if(min_low > price + zone && low[0] <= price + zone)
      return 1;
   if(max_high < price - zone && high[0] >= price - zone)
      return -1;
   return 0;
  }

//+------------------------------------------------------------------+
//| Lines of several timeframes often sit at the same price: count   |
//| the touched prices as groups whose neighbours are within `zone`. |
//| Sorts prices[0..n-1] in place and returns the number of groups.  |
//+------------------------------------------------------------------+
int B60_Clusters(double &prices[], const int n, const double zone)
  {
   if(n <= 0)
      return 0;
   for(int i = 1; i < n; i++)
     {
      double key = prices[i];
      int j = i - 1;
      while(j >= 0 && prices[j] > key)
        {
         prices[j + 1] = prices[j];
         j--;
        }
      prices[j + 1] = key;
     }
   int groups = 1;
   for(int i = 1; i < n; i++)
      if(prices[i] - prices[i - 1] > zone)
         groups++;
   return groups;
  }

//+------------------------------------------------------------------+
//| The whole decision for one candle that has just closed.          |
//| high[] / low[] / close[]: index 0 = that candle, 1.. = the ones  |
//| before it; they must hold at least max(fresh_bars + 1,           |
//| size_bars + 2) values. lines[] / line_tf[]: the lines that were  |
//| on the chart when the candle opened, and the timeframe index of  |
//| each. work_down[] / work_up[] are scratch space for n_lines      |
//| values each.                                                     |
//| Out: sells = groups of lines price came DOWN onto (sell with the |
//| move), buys = groups it came UP onto, the highest timeframe      |
//| index behind each side (-1 if none), and a_now = A including the |
//| candle (used to size the protective stop).                       |
//| False = A could not be measured (flat prices): no decision.      |
//+------------------------------------------------------------------+
bool B60_Evaluate(const double &high[], const double &low[], const double &close[],
                  const int size_bars, const int fresh_bars, const double zone_a,
                  const double &lines[], const int &line_tf[], const int n_lines,
                  double &work_down[], double &work_up[],
                  int &sells, int &buys, int &top_down, int &top_up, double &a_now)
  {
   sells = 0; buys = 0; top_down = -1; top_up = -1;
   double a_before = B60_CandleSize(close, 1, size_bars);   // A as it stood before the candle
   a_now = B60_CandleSize(close, 0, size_bars);
   if(a_before <= 0.0 || a_now <= 0.0)
      return false;
   double zone = zone_a * a_before;
   int n_down = 0, n_up = 0;
   for(int i = 0; i < n_lines; i++)
     {
      int side = B60_Touch(high, low, fresh_bars, lines[i], zone);
      if(side > 0)
        {
         work_down[n_down] = lines[i];
         n_down++;
         if(line_tf[i] > top_down)
            top_down = line_tf[i];
        }
      if(side < 0)
        {
         work_up[n_up] = lines[i];
         n_up++;
         if(line_tf[i] > top_up)
            top_up = line_tf[i];
        }
     }
   sells = B60_Clusters(work_down, n_down, zone);
   buys  = B60_Clusters(work_up, n_up, zone);
   return true;
  }
//--- CORE END --------------------------------------------------------

//+------------------------------------------------------------------+
//| Globals                                                           |
//+------------------------------------------------------------------+
#define B60_TFS 7

struct B60Frame
  {
   ENUM_TIMEFRAMES tf;
   string          tag;
   bool            use;
   color           clr;
   bool            valid;       // lines[] holds a completed calculation
   bool            short_noted; // the "too little history" note has been printed
   datetime        bar_time;    // forming bar the calculation belongs to
   double          bar_high;    // ... and its high / low at that moment
   double          bar_low;
   int             bar_count;   // bars of this timeframe when the calculation was made (-1 = do it again)
   int             count;
   double          lines[B60_MAXLINES];
  };

CTrade   trade;
B60Frame g_tf[B60_TFS];
double   g_zz[];               // B60_ZBUF values, sized in OnInit

// The lines as they stood when the current one-minute candle opened: these
// are what the candle is tested against once it has closed.
double   g_line[];             // B60_TFS * B60_MAXLINES values, sized in OnInit
int      g_line_tf[];
int      g_line_count = 0;
datetime g_lines_for  = 0;      // open time of the candle those lines belong to

datetime g_last_m1    = 0;
int      g_first_min  = 0, g_last_min = 0, g_close_min = 0;
string   g_status     = "starting";
string   g_last_signal = "none yet";
bool     g_loss_noted = false;
int      g_open_before = 0, g_sent_now = 0;   // trades open before this tick's signals, and sent during it

//+------------------------------------------------------------------+
//| Small helpers                                                     |
//+------------------------------------------------------------------+
int B60_ParseHHMM(const string text, const int fallback)
  {
   string parts[];
   if(StringSplit(text, ':', parts) != 2)
      return fallback;
   int hh = (int)StringToInteger(parts[0]);
   int mm = (int)StringToInteger(parts[1]);
   if(hh < 0 || hh > 23 || mm < 0 || mm > 59)
      return fallback;
   return hh * 60 + mm;
  }

int B60_MinuteOfDay(const datetime t)
  {
   MqlDateTime dt;
   TimeToStruct(t, dt);
   return dt.hour * 60 + dt.min;
  }

datetime B60_DayStart(const datetime t)
  {
   MqlDateTime dt;
   TimeToStruct(t, dt);
   dt.hour = 0; dt.min = 0; dt.sec = 0;
   return StructToTime(dt);
  }

double B60_NormalizeVolume(const double volume)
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

int B60_OwnPositions()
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
//+------------------------------------------------------------------+
double B60_TodayResult()
  {
   double total = 0.0;
   datetime now = TimeCurrent();
   datetime day = B60_DayStart(now);
   // A deal is this EA's when the POSITION it belongs to was opened by this EA. The closing
   // deal's own magic number cannot decide that: it is 0 when the position is closed by hand
   // and may be 0 when the server closes it at the protective stop. A week of history finds
   // the opening deal of a position that was held over a weekend or a holiday.
   if(HistorySelect(day - 7 * 86400, now + 60))
     {
      long own[];
      int  n_own = 0;
      int  deals = HistoryDealsTotal();
      for(int i = 0; i < deals; i++)                  // 1. the positions this EA opened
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
      for(int i = 0; i < deals; i++)                  // 2. today's deals of those positions, whoever closed them
        {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0) continue;
         if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
         if((datetime)HistoryDealGetInteger(d, DEAL_TIME) < day) continue;   // only today's money counts
         bool mine = ((ulong)HistoryDealGetInteger(d, DEAL_MAGIC) == InpMagic); // the EA's own entry or close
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
//| Lot size: fixed, or sized so the protective stop loses the set % |
//+------------------------------------------------------------------+
double B60_Lots(const double stop_dist, bool &ok)
  {
   ok = true;
   if(InpLotMode == B60_LotFixed || stop_dist <= 0.0 || InpRiskPercent <= 0.0)
      return B60_NormalizeVolume(InpFixedLots);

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
      PrintFormat("SRBreak60: lot size cannot be worked out (balance %.2f, loss per lot %.2f) - trade skipped.", balance, loss_per_lot);
      ok = false;
      return 0.0;
     }
   double min_vol = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double raw = risk_money / loss_per_lot;
   if(raw < min_vol)
     {
      PrintFormat("SRBreak60: risk %.2f%% (%.2f) is too small for the smallest lot %.2f, which would risk %.2f - trade skipped.",
                  InpRiskPercent, risk_money, min_vol, min_vol * loss_per_lot);
      ok = false;
      return 0.0;
     }
   return B60_NormalizeVolume(raw);
  }

//+------------------------------------------------------------------+
//| Lines of one timeframe, recalculated only when its forming bar   |
//| has changed (a new bar, or a new high or low). False = the data  |
//| was not ready; the previous lines are kept.                      |
//+------------------------------------------------------------------+
bool B60_UpdateFrame(const int k)
  {
   ENUM_TIMEFRAMES tf = g_tf[k].tf;
   datetime t0 = iTime(_Symbol, tf, 0);
   double h0[1], l0[1];
   if(t0 == 0 || CopyHigh(_Symbol, tf, 0, 1, h0) != 1 || CopyLow(_Symbol, tf, 0, 1, l0) != 1)
      return false;
   // Still downloading or building this timeframe: wait, rather than work from part of it.
   if(!MQLInfoInteger(MQL_TESTER) && !SeriesInfoInteger(_Symbol, tf, SERIES_SYNCHRONIZED))
      return false;
   int total = Bars(_Symbol, tf);
   if(total <= 0)
      return false;
   if(g_tf[k].valid && t0 == g_tf[k].bar_time && total == g_tf[k].bar_count
      && h0[0] == g_tf[k].bar_high && l0[0] == g_tf[k].bar_low)
      return true;                                   // nothing that could move a line has happened

   int want = MathMin(total, B60_ZBUF + 40);
   if(want < MathMax(InpMinBars, InpZZDepth + InpZZBackstep + 2))
     {
      // Too little history: lines from a short stretch of bars are not the lines a full
      // chart shows, so this timeframe has none. It is checked again every minute
      // (bar_count stays -1), so its lines appear once the history is there.
      if(!g_tf[k].short_noted)
        {
         PrintFormat("SRBreak60: %s has only %d bars of history, %d are needed - NO lines from this timeframe until then%s",
                     g_tf[k].tag, want, MathMax(InpMinBars, InpZZDepth + InpZZBackstep + 2),
                     (MQLInfoInteger(MQL_TESTER) ? " (the tester loads history only from the start of the year before the test)." : "."));
         g_tf[k].short_noted = true;
        }
      g_tf[k].count     = 0;
      g_tf[k].valid     = true;
      g_tf[k].bar_time  = t0;
      g_tf[k].bar_count = -1;
      return true;
     }
   double hi[], lo[];
   ArraySetAsSeries(hi, true);
   ArraySetAsSeries(lo, true);
   int got = CopyHigh(_Symbol, tf, 0, want, hi);
   if(got != want || CopyLow(_Symbol, tf, 0, want, lo) != want)
      return false;                                  // a short read: try again next minute

   B60_ZigZag(hi, lo, got, InpZZDepth, InpZZDeviation * _Point, InpZZBackstep, g_zz);
   double found[];
   ArrayResize(found, B60_MAXLINES);
   int n = B60_SRLines(g_zz, MathMin(InpLinesPerTF, B60_MAXLINES), found);
   g_tf[k].count = n;
   for(int i = 0; i < n; i++)
      g_tf[k].lines[i] = found[i];
   g_tf[k].valid    = true;
   g_tf[k].bar_time = t0;
   g_tf[k].bar_high = hi[0];
   g_tf[k].bar_low  = lo[0];
   g_tf[k].bar_count = total;
   return true;
  }

void B60_DrawLines()
  {
   if(!InpDrawLines)
      return;
   for(int k = 0; k < B60_TFS; k++)
     {
      for(int i = 0; i < B60_MAXLINES; i++)
        {
         string name = "B60_" + g_tf[k].tag + "_" + IntegerToString(i + 1);
         bool want = (g_tf[k].use && g_tf[k].valid && i < g_tf[k].count);
         if(!want)
           {
            if(ObjectFind(0, name) >= 0)
               ObjectDelete(0, name);
            continue;
           }
         if(ObjectFind(0, name) < 0)
           {
            ObjectCreate(0, name, OBJ_HLINE, 0, 0, g_tf[k].lines[i]);
            ObjectSetInteger(0, name, OBJPROP_COLOR, g_tf[k].clr);
            ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DOT);
            ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
            ObjectSetInteger(0, name, OBJPROP_BACK, true);
            ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
            ObjectSetString(0, name, OBJPROP_TEXT, "B60 " + g_tf[k].tag + " line " + IntegerToString(i + 1));
           }
         else
            ObjectSetDouble(0, name, OBJPROP_PRICE, g_tf[k].lines[i]);
        }
     }
  }

//+------------------------------------------------------------------+
//| Recalculate every timeframe and remember the result as "the      |
//| lines that were on the chart when this candle opened".           |
//+------------------------------------------------------------------+
void B60_UpdateLines()
  {
   bool all_ready = true;
   for(int k = 0; k < B60_TFS; k++)
     {
      if(!g_tf[k].use)
         continue;
      if(!B60_UpdateFrame(k) && !g_tf[k].valid)
         all_ready = false;                          // this timeframe has never been calculated
     }
   g_line_count = 0;
   if(all_ready)
     {
      for(int k = 0; k < B60_TFS; k++)
        {
         if(!g_tf[k].use)
            continue;
         for(int i = 0; i < g_tf[k].count; i++)
           {
            g_line[g_line_count]    = g_tf[k].lines[i];
            g_line_tf[g_line_count] = k;
            g_line_count++;
           }
        }
      g_status = "watching " + IntegerToString(g_line_count) + " lines";
     }
   else
     {
      if(g_status != "waiting for price history of every timeframe")
         Print("SRBreak60: waiting for the price history of every timeframe to load - no signals until then.");
      g_status = "waiting for price history of every timeframe";
     }
   g_lines_for = iTime(_Symbol, PERIOD_M1, 0);
   B60_DrawLines();
  }

//+------------------------------------------------------------------+
//| Every reason not to open a trade right now. "" = go ahead.       |
//+------------------------------------------------------------------+
string B60_EntryBlock()
  {
   if((ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
      return "this is not a hedging account (the EA needs one position per trade)";
   int minute = B60_MinuteOfDay(TimeCurrent());
   if(minute < g_first_min)
      return "before the first entry time";
   if(minute > g_last_min)
      return "after the last entry time";
   if(InpMaxSpreadPoints > 0 && SymbolInfoInteger(_Symbol, SYMBOL_SPREAD) > InpMaxSpreadPoints)
      return StringFormat("spread %d points is over the %d limit", (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD), InpMaxSpreadPoints);
   // the terminal's position list can lag behind an order sent a moment ago on this same tick
   if(MathMax(B60_OwnPositions(), g_open_before + g_sent_now) >= InpMaxPositions)
      return StringFormat("%d trades already open", InpMaxPositions);
   if(InpDailyLossPercent > 0.0)
     {
      double limit = AccountInfoDouble(ACCOUNT_BALANCE) * InpDailyLossPercent / 100.0;
      if(B60_TodayResult() <= -limit)
        {
         if(!g_loss_noted)
           {
            PrintFormat("SRBreak60: today's loss has reached %.2f%% of balance - no more new trades today.", InpDailyLossPercent);
            g_loss_noted = true;
           }
         return "daily loss limit reached";
        }
      g_loss_noted = false;
     }
   return "";
  }

//+------------------------------------------------------------------+
//| Open one trade with the move. dir: +1 buy, -1 sell.              |
//| a_now = A measured up to the candle that touched the line.       |
//+------------------------------------------------------------------+
void B60_Open(const int dir, const double a_now, const string what)
  {
   string side = (dir > 0) ? "BUY" : "SELL";
   g_last_signal = TimeToString(TimeCurrent(), TIME_DATE | TIME_MINUTES) + " " + side + " " + what;
   if(!InpTradingOn)
     {
      PrintFormat("SRBreak60: signal %s %s (trading is switched off, no order sent).", side, what);
      return;
     }
   string block = B60_EntryBlock();
   if(block != "")
     {
      PrintFormat("SRBreak60: signal %s %s skipped - %s.", side, what, block);
      return;
     }
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double price = (dir > 0) ? ask : bid;
   double stop_dist = InpStopA * a_now;
   double sl = 0.0;
   if(stop_dist > 0.0)
     {
      // never closer than the broker allows, and never inside the spread
      long   stop_pts = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
      if(stop_pts < 0)
         stop_pts = 0;
      double floor_dist = (ask - bid) + (double)stop_pts * _Point + _Point;
      if(stop_dist < floor_dist)
         stop_dist = floor_dist;
      sl = NormalizeDouble(price - dir * stop_dist, _Digits);
     }
   bool lots_ok = true;
   double lots = B60_Lots(stop_dist, lots_ok);
   if(!lots_ok)
      return;
   trade.SetExpertMagicNumber(InpMagic);
   bool ok = (dir > 0) ? trade.Buy(lots, _Symbol, 0.0, sl, 0.0, "B60 " + what)
                       : trade.Sell(lots, _Symbol, 0.0, sl, 0.0, "B60 " + what);
   if(ok)
     {
      g_sent_now++;
      PrintFormat("SRBreak60: %s %.2f lots at %s, protective stop %s, closes in %d minutes (%s).", side, lots,
                  DoubleToString(price, _Digits), (sl > 0.0 ? DoubleToString(sl, _Digits) : "none"), InpHoldMinutes, what);
     }
   else
      PrintFormat("SRBreak60: %s order FAILED, retcode=%u %s.", side, trade.ResultRetcode(), trade.ResultRetcodeDescription());
  }

//+------------------------------------------------------------------+
//| Test the candle that just closed against the lines that were on  |
//| the chart when it opened.                                        |
//+------------------------------------------------------------------+
void B60_CheckTouches()
  {
   int need = MathMax(InpFreshBars + 1, InpSizeBars + 2);
   double h[], l[], c[];
   ArraySetAsSeries(h, true);
   ArraySetAsSeries(l, true);
   ArraySetAsSeries(c, true);
   // start at shift 1: index 0 of these arrays is the candle that just closed
   if(CopyHigh(_Symbol, PERIOD_M1, 1, need, h) != need || CopyLow(_Symbol, PERIOD_M1, 1, need, l) != need
      || CopyClose(_Symbol, PERIOD_M1, 1, need, c) != need)
      return;                                        // not enough one-minute history yet

   double down[], up[];
   ArrayResize(down, g_line_count);
   ArrayResize(up, g_line_count);
   int sells = 0, buys = 0, top_down = -1, top_up = -1;
   double a_now = 0.0;
   if(!B60_Evaluate(h, l, c, InpSizeBars, InpFreshBars, InpZoneA, g_line, g_line_tf, g_line_count,
                    down, up, sells, buys, top_down, top_up, a_now))
      return;                                        // flat prices: A cannot be measured
   g_open_before = B60_OwnPositions();
   g_sent_now    = 0;
   // price came DOWN onto a line -> sell with the move; came UP onto a line -> buy with the move
   for(int i = 0; i < sells; i++)
      B60_Open(-1, a_now, "down through " + g_tf[top_down].tag + " line");
   for(int i = 0; i < buys; i++)
      B60_Open(+1, a_now, "up through " + g_tf[top_up].tag + " line");
  }

//+------------------------------------------------------------------+
//| Close trades that have had their time, and everything at the     |
//| force-close time. Runs on every tick.                            |
//+------------------------------------------------------------------+
void B60_ManageExits()
  {
   datetime now = TimeCurrent();
   bool force = (B60_MinuteOfDay(now) >= g_close_min);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      datetime opened = (datetime)PositionGetInteger(POSITION_TIME);
      bool timed = (now - opened >= (long)InpHoldMinutes * 60);
      if(!timed && !force)
         continue;
      double profit = PositionGetDouble(POSITION_PROFIT);
      trade.SetExpertMagicNumber(InpMagic);
      if(trade.PositionClose(ticket))
         PrintFormat("SRBreak60: closed #%I64u %s, result %.2f.", ticket,
                     (timed ? "after its holding time" : "at the force-close time"), profit);
      else
         PrintFormat("SRBreak60: closing #%I64u FAILED, retcode=%u %s - will try again on the next tick.",
                     ticket, trade.ResultRetcode(), trade.ResultRetcodeDescription());
     }
  }

void B60_ShowStatus()
  {
   if(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))
      return;
   Comment(StringFormat("SRBreak60  |  %s  |  open trades %d of %d  |  trading %s\nlast signal: %s",
                        g_status, B60_OwnPositions(), InpMaxPositions, (InpTradingOn ? "ON" : "OFF (signals only)"),
                        g_last_signal));
  }

//+------------------------------------------------------------------+
//| Expert initialization                                             |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(InpLinesPerTF < 1 || InpLinesPerTF > B60_MAXLINES)
     {
      PrintFormat("SRBreak60: InpLinesPerTF must be between 1 and %d.", B60_MAXLINES);
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpZZDepth < 2 || InpZZBackstep < 1 || InpZZBackstep >= InpZZDepth || InpZZDeviation < 0)
     {
      Print("SRBreak60: ZigZag settings are not valid (depth >= 2, 1 <= backstep < depth, deviation >= 0).");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpMinBars < 0)
     {
      Print("SRBreak60: InpMinBars cannot be negative.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpSizeBars < 5 || InpFreshBars < 1 || InpZoneA <= 0.0 || InpHoldMinutes < 1 || InpMaxPositions < 1 || InpStopA < 0.0)
     {
      Print("SRBreak60: touch / trade settings are not valid.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpLotMode == B60_LotRisk && InpStopA <= 0.0)
     {
      Print("SRBreak60: risk-% lot sizing needs the protective stop (InpStopA > 0).");
      return INIT_PARAMETERS_INCORRECT;
     }
   g_first_min = B60_ParseHHMM(InpFirstEntry, -1);
   g_last_min  = B60_ParseHHMM(InpLastEntry, -1);
   g_close_min = B60_ParseHHMM(InpForceClose, -1);
   if(g_first_min < 0 || g_last_min < 0 || g_close_min < 0 || g_first_min >= g_last_min || g_last_min >= g_close_min)
     {
      Print("SRBreak60: the three times must be HH:MM with first entry < last entry < force close.");
      return INIT_PARAMETERS_INCORRECT;
     }

   ENUM_TIMEFRAMES tfs[B60_TFS] = {PERIOD_M5, PERIOD_M15, PERIOD_H1, PERIOD_H4, PERIOD_D1, PERIOD_W1, PERIOD_MN1};
   string tags[B60_TFS]         = {"M5", "M15", "H1", "H4", "D1", "W1", "MN1"};
   bool   use[B60_TFS];        // inputs are not compile-time constants, so no initialiser list
   use[0] = InpUseM5; use[1] = InpUseM15; use[2] = InpUseH1; use[3] = InpUseH4;
   use[4] = InpUseD1; use[5] = InpUseW1;  use[6] = InpUseMN1;
   color  clrs[B60_TFS]         = {clrTeal, clrChocolate, clrRoyalBlue, clrBrown, clrRed, clrPurple, clrMaroon};
   int used = 0;
   for(int k = 0; k < B60_TFS; k++)
     {
      g_tf[k].tf = tfs[k]; g_tf[k].tag = tags[k]; g_tf[k].use = use[k]; g_tf[k].clr = clrs[k];
      g_tf[k].valid = false; g_tf[k].short_noted = false; g_tf[k].bar_time = 0; g_tf[k].bar_high = 0.0; g_tf[k].bar_low = 0.0; g_tf[k].bar_count = 0; g_tf[k].count = 0;
      if(use[k])
         used++;
     }
   if(used == 0)
     {
      Print("SRBreak60: switch on at least one timeframe.");
      return INIT_PARAMETERS_INCORRECT;
     }

   if(ArrayResize(g_zz, B60_ZBUF) != B60_ZBUF || ArrayResize(g_line, B60_TFS * B60_MAXLINES) < 0
      || ArrayResize(g_line_tf, B60_TFS * B60_MAXLINES) < 0)
     {
      Print("SRBreak60: out of memory.");
      return INIT_FAILED;
     }
   trade.SetExpertMagicNumber(InpMagic);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(InpSlippagePoints);

   g_line_count = 0;
   g_lines_for  = 0;
   g_last_m1    = 0;
   if(AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_DEMO && !MQLInfoInteger(MQL_TESTER))
      Print("SRBreak60: WARNING - this is not a demo account. This EA is a research tool that has not been shown to be profitable.");
   if(MQLInfoInteger(MQL_TESTER) && _Period != PERIOD_M1)
      Print("SRBreak60: the tester chart is not M1. That works with 'Every tick', real ticks and '1 minute OHLC', but NOT with 'Open prices only': one-minute candles are not available there and the EA will never trade.");
   PrintFormat("SRBreak60: started on %s. %d lines per timeframe, hold %d minutes, protective stop %.1f A, trading %s.",
               _Symbol, InpLinesPerTF, InpHoldMinutes, InpStopA, (InpTradingOn ? "ON" : "OFF"));
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0, "B60_");
   Comment("");
  }

//+------------------------------------------------------------------+
//| Expert tick                                                       |
//+------------------------------------------------------------------+
void OnTick()
  {
   B60_ManageExits();                                // every tick

   datetime cur = iTime(_Symbol, PERIOD_M1, 0);
   if(cur == 0 || cur == g_last_m1)
      return;
   bool first_run = (g_last_m1 == 0);
   g_last_m1 = cur;

   // 1. The candle that just closed, against the lines saved when it opened.
   //    After a start or a gap in the EA's own running there is no such set: skip.
   //    The candle must also be the minute just before this one (one missing minute is
   //    allowed): after a quiet spell or a data gap a touch is old news and is not traded.
   datetime closed = iTime(_Symbol, PERIOD_M1, 1);
   bool in_step = (closed != 0 && cur - closed <= 120);
   if(!first_run && in_step && g_line_count > 0 && g_lines_for == closed)
      B60_CheckTouches();

   // 2. The lines as they stand now, for the candle that has just opened.
   B60_UpdateLines();
   if(first_run)
      g_lines_for = 0;                               // worked out part-way through a candle: never test that candle
   B60_ShowStatus();
  }
//+------------------------------------------------------------------+
