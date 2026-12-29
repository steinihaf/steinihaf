//+------------------------------------------------------------------+
//|                                            AtasPinReversalEA.mq5 |
//|      Same-bar entries when ATAS reversal volume meets a pin bar  |
//|                                                                  |
//|  Data flow:                                                      |
//|   ATAS chart -> Mt5BridgeExporter indicator (ATAS/ folder of the |
//|   repository) -> CSV in the MetaTrader "Common\Files" folder ->   |
//|   this EA. The file carries the bar that is still FORMING, with  |
//|   its volume, bid / ask volume, delta, delta extremes and the    |
//|   volume traded inside each wick.                                |
//|                                                                  |
//|  Signal (both on the bar that is still open):                    |
//|   1. Reversal volume - volume spike against the recent average,  |
//|      a share of that volume traded in the rejection wick, and a  |
//|      delta rule (turn / confirm / absorption).                   |
//|   2. Pin bar - long rejection wick, small body, small nose.      |
//|  When both point the same way the EA sends a market order at     |
//|  once, inside that bar. It never waits for the next bar's open.  |
//+------------------------------------------------------------------+
#property copyright   "steinihaf"
#property link        "https://github.com/steinihaf/steinihaf"
#property version     "1.10"
#property description "Trades the forming bar when ATAS reversal volume and a pin bar line up."
#property description "Needs the Mt5BridgeExporter indicator running on an ATAS chart of the same timeframe."

#include <Trade/Trade.mqh>

#define APR_NAME     "AtasPinReversalEA"
#define APR_PREFIX   "APREA_"          // prefix of every chart object this EA creates
#define APR_MAGIC_ID "ATASBRIDGE"      // first field of the bridge file header
#define APR_HIST_ID  "ATASHIST"        // first field of the history file header
#define APR_MIN_COLS 15                // columns of a bar row the EA needs

//+------------------------------------------------------------------+
//| Enumerations                                                     |
//+------------------------------------------------------------------+
enum ENUM_APR_TRADE_MODE
  {
   APR_MODE_LIVE   = 0,          // Live: send orders
   APR_MODE_SIGNAL = 1           // Signal only: arrows and alerts, no orders
  };

enum ENUM_APR_PERMIT
  {
   APR_PERMIT_BOTH = 0,          // Buy and sell
   APR_PERMIT_BUY  = 1,          // Buy only
   APR_PERMIT_SELL = 2           // Sell only
  };

enum ENUM_APR_PIN_SOURCE
  {
   APR_PIN_ATAS = 0,             // ATAS candle (the bar the volume belongs to)
   APR_PIN_MT5  = 1,             // MetaTrader candle
   APR_PIN_BOTH = 2              // Both candles must be pin bars
  };

enum ENUM_APR_DELTA_MODE
  {
   APR_DELTA_OFF     = 0,        // Off: volume spike and wick volume only
   APR_DELTA_TURN    = 1,        // Turn: delta came back from its extreme inside the bar
   APR_DELTA_CONFIRM = 2,        // Confirm: bar delta points in the trade direction
   APR_DELTA_ABSORB  = 3         // Absorption: aggressive flow inside the wick was against the trade
  };

enum ENUM_APR_TIME_MODE
  {
   APR_TIME_AUTO   = 0,          // Auto: ATAS times are UTC, server offset detected
   APR_TIME_MANUAL = 1           // Manual: add the shift below to ATAS times
  };

enum ENUM_APR_TESTER_ZONE
  {
   APR_TZ_US    = 0,             // UTC+2, UTC+3 in US summer time (most forex brokers)
   APR_TZ_EU    = 1,             // UTC+2, UTC+3 in European summer time
   APR_TZ_FIXED = 2              // Fixed: the manual shift from the ATAS bridge group
  };

//+------------------------------------------------------------------+
//| Inputs                                                           |
//+------------------------------------------------------------------+
input group "=== ATAS bridge ==="
input string InpAtasFile             = "atas_bridge.csv"; // Bridge file in Common\Files (same name as in the ATAS exporter)
input int    InpPollMs               = 200;           // Re-read the file every N milliseconds
input int    InpMaxDataAgeSec        = 15;            // Ignore ATAS data older than N seconds (0 = off)
input ENUM_APR_TIME_MODE InpTimeMode = APR_TIME_AUTO; // How ATAS bar times map to server time
input int    InpManualShiftMinutes   = 0;             // Manual: server time minus ATAS time (minutes)

input group "=== Strategy Tester ==="
input string InpHistoryFile          = "atas_history.csv"; // History file in Common\Files (written by the ATAS exporter)
input ENUM_APR_TESTER_ZONE InpTesterZone = APR_TZ_US; // Broker server time zone during the test
input int    InpTesterMinElapsedPct  = 90;            // Tester: earliest entry, N% of the bar (the file holds finished bars)

input group "=== Same-bar entry ==="
input int    InpMinBarElapsedPct     = 50;            // Earliest entry: N% of the bar's time has passed (0 = immediately)
input int    InpMaxAttemptsPerBar    = 3;             // Order attempts per bar when the broker rejects

input group "=== Reversal volume (ATAS) ==="
input int    InpVolAvgBars           = 20;            // Average volume over N completed ATAS bars
input double InpVolSpikeMult         = 1.5;           // Bar volume >= N x that average (0 = off)
input double InpWickVolMinPct        = 30.0;          // Rejection wick holds >= N% of the bar volume (0 = off)
input ENUM_APR_DELTA_MODE InpDeltaMode = APR_DELTA_TURN; // Delta rule
input double InpDeltaMinPct          = 10.0;          // Delta rule threshold (% of volume)

input group "=== Pin bar ==="
input ENUM_APR_PIN_SOURCE InpPinSource = APR_PIN_ATAS; // Candle used for the pin-bar shape
input double InpPinWickMinPct        = 60.0;          // Rejection wick >= N% of the bar range
input double InpPinBodyMaxPct        = 35.0;          // Body <= N% of the bar range
input double InpPinNoseMaxPct        = 25.0;          // Opposite wick <= N% of the bar range
input double InpPinMinRangeATR       = 0.5;           // Bar range >= N x ATR (0 = off)
input int    InpATRPeriod            = 14;            // ATR period
input int    InpPinSweepBars         = 0;             // Wick must exceed the previous N bars' extreme (0 = off)

input group "=== Orders ==="
input ENUM_APR_TRADE_MODE InpTradeMode = APR_MODE_LIVE; // Trade mode
input ENUM_APR_PERMIT InpPermit      = APR_PERMIT_BOTH; // Allowed direction
input long   InpMagic                = 20261229;      // Magic number
input double InpRiskPercent          = 0.5;           // Risk per trade (% of balance)
input double InpFixedLots            = 0.0;           // Fixed lot size (> 0 replaces the risk sizing)
input int    InpSLBufferPoints       = 50;            // Stop-loss buffer beyond the wick (points)
input int    InpMaxSLPoints          = 0;             // Skip when the stop is wider than N points (0 = off)
input double InpTPRiskReward         = 2.0;           // Take-profit = N x risk (0 = none)
input double InpBreakEvenR           = 0.0;           // Move the stop to entry after N x risk (0 = off)
input int    InpMaxSpreadPoints      = 0;             // Max spread (points, 0 = off)
input int    InpMaxOpenPositions     = 1;             // Open positions of this EA on this symbol
input int    InpMaxTradesPerDay      = 0;             // New trades per day (0 = off)
input int    InpDeviationPoints      = 30;            // Max slippage (points)

input group "=== Display ==="
input bool   InpDashboard            = true;          // Show the status panel
input bool   InpDrawMarkers          = true;          // Draw an arrow at every signal
input bool   InpAlerts               = true;          // Alert on signals
input bool   InpPush                 = false;         // Push notification on signals

//+------------------------------------------------------------------+
//| Types and state                                                  |
//+------------------------------------------------------------------+
struct SAtasBar
  {
   long              t;          // bar open time as written by ATAS (unix seconds)
   double            open;
   double            high;
   double            low;
   double            close;
   double            volume;
   double            bid;        // volume traded at the bid (aggressive sells)
   double            ask;        // volume traded at the ask (aggressive buys)
   double            delta;      // ask - bid
   double            minDelta;   // lowest running delta inside the bar
   double            maxDelta;   // highest running delta inside the bar
   double            lowWickVol; // volume traded below the body
   double            lowWickDelta;
   double            upWickVol;  // volume traded above the body
   double            upWickDelta;
  };

struct SSide
  {
   bool              volSpike;
   bool              wickVol;
   bool              deltaOK;
   bool              pin;
   double            wickVolPct;
   double            deltaPct;
  };

CTrade    g_trade;
SAtasBar  g_bars[];              // rows of the bridge file, oldest first
int       g_count        = 0;
long      g_writeUtc     = 0;    // UTC second the exporter wrote the file
int       g_barSeconds   = 0;    // bar duration of the ATAS chart
string    g_instrument   = "";
bool      g_loaded       = false;
string    g_fileStatus   = "waiting for the bridge file";
bool      g_histTried    = false; // tester: the history file was already looked for
string    g_status       = "";
string    g_lastSkip     = "";
ulong     g_lastLoadMs   = 0;
int       g_atr          = INVALID_HANDLE;
bool      g_tester       = false;
datetime  g_tradedBar    = 0;    // bar that already produced a trade
datetime  g_signalBar[2];        // bar that already produced a signal marker, per direction
datetime  g_attemptBar   = 0;
int       g_attempts     = 0;
ulong     g_retryAfterMs = 0;
datetime  g_statBar      = 0;    // tester statistics: last bar counted
int       g_statBars     = 0;    // bars seen
int       g_statMatched  = 0;    // bars that had an ATAS row
int       g_statSignals  = 0;    // bars with a complete signal
int       g_statTrades   = 0;    // positions opened

//+------------------------------------------------------------------+
//| Helpers                                                          |
//+------------------------------------------------------------------+
void Log(const string msg)
  {
   Print(APR_NAME, ": ", msg);
  }

void Skip(const string why)
  {
   if(why != g_lastSkip)
     {
      g_lastSkip = why;
      Log("skipped - " + why);
     }
  }

string DirName(const int dir)
  {
   return dir > 0 ? "BUY" : "SELL";
  }

double NormalizeLots(double lots)
  {
   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0)
      step = 0.01;
   lots = MathFloor(lots / step + 1e-9) * step;
   if(lots > maxLot)
      lots = maxLot;
   if(lots < minLot)
      return 0.0;
   return NormalizeDouble(lots, 8);
  }

double RoundToTick(const double price)
  {
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0.0)
      return NormalizeDouble(price, _Digits);
   return NormalizeDouble(MathRound(price / tick) * tick, _Digits);
  }

//--- n-th Sunday of a month at 00:00 (n = 0: the last one)
datetime NthSunday(const int year, const int month, const int n)
  {
   MqlDateTime d;
   ZeroMemory(d);
   d.year = year;
   d.mon  = month;
   d.day  = 1;
   datetime first = StructToTime(d);
   MqlDateTime f;
   TimeToStruct(first, f);
   datetime sunday = first + ((7 - f.day_of_week) % 7) * 86400;
   if(n > 0)
      return sunday + (n - 1) * 7 * 86400;
   for(int i = 0; i < 5; i++)
     {
      MqlDateTime x;
      TimeToStruct(sunday + 7 * 86400, x);
      if(x.mon != month)
         break;
      sunday += 7 * 86400;
     }
   return sunday;
  }

//--- is the broker's server on summer time at this UTC moment (tester only)
bool TesterSummerTime(const datetime utc)
  {
   MqlDateTime d;
   TimeToStruct(utc, d);
   if(InpTesterZone == APR_TZ_US)     // second Sunday of March 02:00 EST .. first Sunday of November 02:00 EDT
      return utc >= NthSunday(d.year, 3, 2) + 7 * 3600 && utc < NthSunday(d.year, 11, 1) + 6 * 3600;
   // Europe: last Sunday of March 01:00 UTC .. last Sunday of October 01:00 UTC
   return utc >= NthSunday(d.year, 3, 0) + 3600 && utc < NthSunday(d.year, 10, 0) + 3600;
  }

//--- seconds to add to an ATAS bar time (UTC) to get the server time of that bar
long ShiftSeconds(const datetime serverTime)
  {
   if(g_tester)
     {
      // TimeGMT() is simulated in the tester, so the offset comes from the chosen zone rule
      if(InpTesterZone == APR_TZ_FIXED)
         return (long)InpManualShiftMinutes * 60;
      return TesterSummerTime(serverTime - 2 * 3600) ? 3 * 3600 : 2 * 3600;
     }
   if(InpTimeMode == APR_TIME_MANUAL)
      return (long)InpManualShiftMinutes * 60;
   double diff = (double)(TimeTradeServer() - TimeGMT());
   return (long)MathRound(diff / 900.0) * 900;
  }

//+------------------------------------------------------------------+
//| Bridge file                                                      |
//+------------------------------------------------------------------+
//--- one CSV row -> one bar; false when the row is incomplete
bool ParseRow(const string line, SAtasBar &b)
  {
   string f[];
   if(StringSplit(line, ',', f) < APR_MIN_COLS)
      return false;
   b.t            = StringToInteger(f[0]);
   b.open         = StringToDouble(f[1]);
   b.high         = StringToDouble(f[2]);
   b.low          = StringToDouble(f[3]);
   b.close        = StringToDouble(f[4]);
   b.volume       = StringToDouble(f[5]);
   b.bid          = StringToDouble(f[6]);
   b.ask          = StringToDouble(f[7]);
   b.delta        = StringToDouble(f[8]);
   b.minDelta     = StringToDouble(f[9]);
   b.maxDelta     = StringToDouble(f[10]);
   b.lowWickVol   = StringToDouble(f[11]);
   b.lowWickDelta = StringToDouble(f[12]);
   b.upWickVol    = StringToDouble(f[13]);
   b.upWickDelta  = StringToDouble(f[14]);
   return b.t > 0;
  }

//--- Strategy Tester: the whole history the ATAS exporter wrote (finished bars only), read once
bool LoadHistoryFile()
  {
   ResetLastError();
   int h = FileOpen(InpHistoryFile, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h == INVALID_HANDLE)
     {
      g_fileStatus = "cannot open Common\\Files\\" + InpHistoryFile + " (error " + IntegerToString(GetLastError()) + ")";
      return false;
     }
   string head[];
   string first = FileIsEnding(h) ? "" : FileReadString(h);
   if(StringSplit(first, ',', head) < 5 || head[0] != APR_HIST_ID)
     {
      FileClose(h);
      g_fileStatus = InpHistoryFile + " is not a history file";
      return false;
     }
   int n = 0;
   SAtasBar b;
   while(!FileIsEnding(h))
     {
      string s = FileReadString(h);
      if(StringLen(s) == 0 || !ParseRow(s, b))
         continue;                                   // a cut-off last line
      if(n > 0 && b.t <= g_bars[n - 1].t)
         continue;                                   // rows must move forward in time
      if(n >= ArraySize(g_bars))
         ArrayResize(g_bars, n + 1, 100000);
      g_bars[n++] = b;
     }
   FileClose(h);
   if(n == 0)
     {
      g_fileStatus = InpHistoryFile + " holds no bars";
      return false;
     }
   ArrayResize(g_bars, n);
   g_count      = n;
   g_instrument = head[2];
   g_barSeconds = (int)StringToInteger(head[4]);
   g_writeUtc   = 0;
   g_loaded     = true;
   g_fileStatus = "ok (history)";
   datetime from = (datetime)(g_bars[0].t + ShiftSeconds((datetime)(g_bars[0].t + 2 * 3600)));
   datetime to   = (datetime)(g_bars[n - 1].t + ShiftSeconds((datetime)(g_bars[n - 1].t + 2 * 3600)));
   Log("history: " + IntegerToString(n) + " ATAS bars of " + IntegerToString(g_barSeconds) + " s for " + g_instrument +
       ", server time " + TimeToString(from, TIME_DATE | TIME_MINUTES) + " .. " + TimeToString(to, TIME_DATE | TIME_MINUTES));
   return true;
  }

bool LoadAtasFile()
  {
   g_lastLoadMs = GetTickCount64();
   if(g_tester)
     {
      if(!g_loaded && !g_histTried)
        {
         g_histTried = true;                         // one attempt per test, not one per tick
         if(!LoadHistoryFile())
            Log("no usable history file - " + g_fileStatus + ". Add the MT5 Bridge Exporter to an ATAS chart that has the whole test period loaded.");
        }
      return g_loaded;
     }

   ResetLastError();
   int h = FileOpen(InpAtasFile, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h == INVALID_HANDLE)
     {
      if(!g_loaded)
         g_fileStatus = "cannot open Common\\Files\\" + InpAtasFile + " (error " + IntegerToString(GetLastError()) + ")";
      return false;
     }
   string lines[];
   int n = 0;
   while(!FileIsEnding(h))
     {
      string s = FileReadString(h);
      if(StringLen(s) == 0)
         continue;
      ArrayResize(lines, n + 1, 512);
      lines[n++] = s;
     }
   FileClose(h);

   // A read can land in the middle of a write. The trailer tells a whole file from half a file;
   // on half a file the previous data stays in use until the next poll.
   if(n < 3)
      return false;
   string head[];
   if(StringSplit(lines[0], ',', head) < 7 || head[0] != APR_MAGIC_ID)
     {
      if(!g_loaded)
         g_fileStatus = InpAtasFile + " is not a bridge file";
      return false;
     }
   string tail[];
   if(StringSplit(lines[n - 1], ',', tail) < 2 || tail[0] != "END" || (int)StringToInteger(tail[1]) != n - 2)
      return false;

   SAtasBar tmp[];
   ArrayResize(tmp, n - 2);
   for(int i = 1; i < n - 1; i++)
     {
      int k = i - 1;
      if(!ParseRow(lines[i], tmp[k]) || (k > 0 && tmp[k].t <= tmp[k - 1].t))
         return false;
     }

   g_count = n - 2;
   ArrayResize(g_bars, g_count);
   for(int i = 0; i < g_count; i++)
      g_bars[i] = tmp[i];
   g_instrument = head[2];
   g_barSeconds = (int)StringToInteger(head[4]);
   g_writeUtc   = StringToInteger(head[5]);
   g_loaded     = true;
   g_fileStatus = "ok";
   return true;
  }

//--- index of the ATAS row whose bar opens at the given server time, -1 when missing
int FindRow(const datetime serverBarTime)
  {
   long want = (long)serverBarTime - ShiftSeconds(serverBarTime);
   int lo = 0;
   int hi = g_count - 1;
   while(lo <= hi)
     {
      int mid = (lo + hi) / 2;
      if(g_bars[mid].t == want)
         return mid;
      if(g_bars[mid].t < want)
         lo = mid + 1;
      else
         hi = mid - 1;
     }
   return -1;
  }

//+------------------------------------------------------------------+
//| Signal parts                                                     |
//+------------------------------------------------------------------+
bool IsPinBar(const int dir, const double o, const double h, const double l, const double c, const double atr)
  {
   double range = h - l;
   if(range <= 0.0)
      return false;
   if(InpPinMinRangeATR > 0.0 && atr > 0.0 && range < InpPinMinRangeATR * atr)
      return false;
   double bodyHi = MathMax(o, c);
   double bodyLo = MathMin(o, c);
   double lower  = bodyLo - l;
   double upper  = h - bodyHi;
   double wick   = dir > 0 ? lower : upper;     // the rejection wick
   double nose   = dir > 0 ? upper : lower;
   if(wick / range * 100.0 < InpPinWickMinPct)
      return false;
   if((bodyHi - bodyLo) / range * 100.0 > InpPinBodyMaxPct)
      return false;
   if(nose / range * 100.0 > InpPinNoseMaxPct)
      return false;
   return true;
  }

//--- the forming bar's wick must take out the previous N bars (stop run)
bool SweepOK(const int dir, const MqlRates &cur)
  {
   if(InpPinSweepBars <= 0)
      return true;
   MqlRates prev[];
   int got = CopyRates(_Symbol, _Period, 1, InpPinSweepBars, prev);
   if(got < InpPinSweepBars)
      return false;
   for(int i = 0; i < got; i++)
     {
      if(dir > 0 && prev[i].low <= cur.low)
         return false;
      if(dir < 0 && prev[i].high >= cur.high)
         return false;
     }
   return true;
  }

void EvaluateSide(const int dir, const SAtasBar &a, const double avgVol, const MqlRates &cur, const double atr, SSide &s)
  {
   // --- reversal volume
   s.volSpike = (InpVolSpikeMult <= 0.0) || (avgVol > 0.0 && a.volume >= InpVolSpikeMult * avgVol);

   double wickVol   = dir > 0 ? a.lowWickVol : a.upWickVol;
   double wickDelta = dir > 0 ? a.lowWickDelta : a.upWickDelta;
   s.wickVolPct = a.volume > 0.0 ? wickVol / a.volume * 100.0 : 0.0;
   s.wickVol    = (InpWickVolMinPct <= 0.0) || s.wickVolPct >= InpWickVolMinPct;

   s.deltaPct = 0.0;
   s.deltaOK  = true;
   if(a.volume > 0.0)
     {
      switch(InpDeltaMode)
        {
         case APR_DELTA_TURN:
            // buyers took the bar back from its most negative delta (mirror for sells)
            s.deltaPct = (dir > 0 ? a.delta - a.minDelta : a.maxDelta - a.delta) / a.volume * 100.0;
            s.deltaOK  = s.deltaPct >= InpDeltaMinPct;
            break;
         case APR_DELTA_CONFIRM:
            s.deltaPct = dir * a.delta / a.volume * 100.0;
            s.deltaOK  = s.deltaPct >= InpDeltaMinPct;
            break;
         case APR_DELTA_ABSORB:
            // sellers hit the lower wick and price still closed above it (mirror for sells)
            s.deltaPct = wickVol > 0.0 ? -dir * wickDelta / wickVol * 100.0 : 0.0;
            s.deltaOK  = wickVol > 0.0 && s.deltaPct >= InpDeltaMinPct;
            break;
         default:
            break;
        }
     }
   else
      s.deltaOK = (InpDeltaMode == APR_DELTA_OFF);

   // --- pin bar
   bool pinAtas = IsPinBar(dir, a.open, a.high, a.low, a.close, 0.0);
   bool pinMt5  = IsPinBar(dir, cur.open, cur.high, cur.low, cur.close, atr);
   // the ATR is in MetaTrader prices, so the range test always runs on the MetaTrader candle
   bool rangeOK = (InpPinMinRangeATR <= 0.0) || atr <= 0.0 || (cur.high - cur.low) >= InpPinMinRangeATR * atr;
   switch(InpPinSource)
     {
      case APR_PIN_ATAS: s.pin = pinAtas && rangeOK; break;
      case APR_PIN_MT5:  s.pin = pinMt5;             break;
      default:           s.pin = pinAtas && pinMt5;  break;
     }
   if(s.pin && !SweepOK(dir, cur))
      s.pin = false;
  }

//+------------------------------------------------------------------+
//| Positions and history                                            |
//+------------------------------------------------------------------+
void CountPositions(int &buys, int &sells)
  {
   buys = 0;
   sells = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY)
         buys++;
      else
         sells++;
     }
  }

//--- entries of this EA since "from": count, and the time of the newest one
int EntriesSince(const datetime from, datetime &newest)
  {
   newest = 0;
   int count = 0;
   if(!HistorySelect(from, TimeCurrent() + 86400))
      return 0;
   for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
     {
      ulong deal = HistoryDealGetTicket(i);
      if(deal == 0)
         continue;
      if(HistoryDealGetString(deal, DEAL_SYMBOL) != _Symbol || HistoryDealGetInteger(deal, DEAL_MAGIC) != InpMagic)
         continue;
      if(HistoryDealGetInteger(deal, DEAL_ENTRY) != DEAL_ENTRY_IN)
         continue;
      count++;
      datetime t = (datetime)HistoryDealGetInteger(deal, DEAL_TIME);
      if(t > newest)
         newest = t;
     }
   return count;
  }

datetime StartOfDay(const datetime t)
  {
   return t - (t % 86400);
  }

void ManagePositions()
  {
   if(InpBreakEvenR <= 0.0)
      return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl   = PositionGetDouble(POSITION_SL);
      double tp   = PositionGetDouble(POSITION_TP);
      bool   buy  = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY;
      if(sl <= 0.0)
         continue;
      double risk = buy ? open - sl : sl - open;
      if(risk <= 0.0)
         continue;                                   // already at or beyond entry
      double price = buy ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK);
      double gain  = buy ? price - open : open - price;
      if(gain < InpBreakEvenR * risk)
         continue;
      double minDist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
      double newSL   = RoundToTick(open);
      if(MathAbs(price - newSL) < minDist)
         continue;
      if(!g_trade.PositionModify(ticket, newSL, tp))
         Log("break-even failed for #" + IntegerToString((long)ticket) + ": " + g_trade.ResultRetcodeDescription());
     }
  }

//+------------------------------------------------------------------+
//| Signal output                                                    |
//+------------------------------------------------------------------+
void DrawMarker(const int dir, const datetime barTime, const double price, const string text)
  {
   if(!InpDrawMarkers)
      return;
   string name = APR_PREFIX + (dir > 0 ? "B_" : "S_") + IntegerToString((long)barTime);
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, dir > 0 ? OBJ_ARROW_BUY : OBJ_ARROW_SELL, 0, barTime, price);
   ObjectSetInteger(0, name, OBJPROP_COLOR, dir > 0 ? clrDodgerBlue : clrOrangeRed);
   ObjectSetString(0, name, OBJPROP_TOOLTIP, text);
  }

void Notify(const string msg)
  {
   Log(msg);
   if(g_tester)
      return;
   if(InpAlerts)
      Alert(APR_NAME, " ", _Symbol, ": ", msg);
   if(InpPush)
      SendNotification(APR_NAME + " " + _Symbol + ": " + msg);
  }

//--- sends the market order for the forming bar
//--- returns 1 = position opened, 0 = held back by a filter, -1 = rejected by the broker
int TryOpen(const int dir, const datetime barTime, const MqlRates &cur, const string reason)
  {
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0)
      return 0;
   double spread = ask - bid;
   if(InpMaxSpreadPoints > 0 && spread > InpMaxSpreadPoints * _Point)
     {
      Skip("spread " + DoubleToString(spread / _Point, 0) + " points");
      return 0;
     }

   int buys, sells;
   CountPositions(buys, sells);
   if(buys + sells >= InpMaxOpenPositions)
     {
      Skip("position limit reached");
      return 0;
     }
   if((dir > 0 && sells > 0) || (dir < 0 && buys > 0))
     {
      Skip("opposite position is open");
      return 0;
     }
   if(InpMaxTradesPerDay > 0)
     {
      datetime newest;
      if(EntriesSince(StartOfDay(TimeCurrent()), newest) >= InpMaxTradesPerDay)
        {
         Skip("daily trade limit reached");
         return 0;
        }
     }

   // stop beyond the pin bar's wick; a short is closed at the Ask, so its stop carries the spread
   double entry = dir > 0 ? ask : bid;
   double sl    = dir > 0 ? cur.low - InpSLBufferPoints * _Point
                          : cur.high + InpSLBufferPoints * _Point + spread;
   double minDist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point + spread;
   double dist = dir > 0 ? entry - sl : sl - entry;
   if(dist < minDist)
      dist = minDist;
   if(dist <= 0.0)
      return 0;
   if(InpMaxSLPoints > 0 && dist > InpMaxSLPoints * _Point)
     {
      Skip("stop " + DoubleToString(dist / _Point, 0) + " points is wider than the limit");
      return 0;
     }
   sl = RoundToTick(dir > 0 ? entry - dist : entry + dist);
   double tp = 0.0;
   if(InpTPRiskReward > 0.0)
      tp = RoundToTick(dir > 0 ? entry + InpTPRiskReward * dist : entry - InpTPRiskReward * dist);

   ENUM_ORDER_TYPE type = dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double lots = InpFixedLots;
   if(lots <= 0.0)
     {
      double lossPerLot = 0.0;
      if(!OrderCalcProfit(type, _Symbol, 1.0, entry, sl, lossPerLot) || lossPerLot >= 0.0)
        {
         Skip("cannot value the stop distance");
         return 0;
        }
      lots = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0 / MathAbs(lossPerLot);
     }
   lots = NormalizeLots(lots);
   if(lots <= 0.0)
     {
      Skip("risk is too small for the minimum lot");
      return 0;
     }
   double margin = 0.0;
   if(OrderCalcMargin(type, _Symbol, lots, entry, margin) && margin > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
     {
      Skip("not enough free margin");
      return 0;
     }

   string comment = "APR " + reason;
   bool ok = dir > 0 ? g_trade.Buy(lots, _Symbol, 0.0, sl, tp, comment)
                     : g_trade.Sell(lots, _Symbol, 0.0, sl, tp, comment);
   uint rc = g_trade.ResultRetcode();
   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED && rc != TRADE_RETCODE_DONE_PARTIAL))
     {
      Log(DirName(dir) + " rejected: " + g_trade.ResultRetcodeDescription());
      return -1;
     }
   Notify(DirName(dir) + " " + DoubleToString(lots, 2) + " inside the " + TimeToString(barTime, TIME_MINUTES) +
          " bar, sl " + DoubleToString(sl, _Digits) + (tp > 0.0 ? ", tp " + DoubleToString(tp, _Digits) : "") + " (" + reason + ")");
   return 1;
  }

//+------------------------------------------------------------------+
//| Main evaluation - runs on every tick and on the timer            |
//+------------------------------------------------------------------+
string Flag(const bool ok)
  {
   return ok ? "yes" : "no ";
  }

void Dashboard(const string body)
  {
   if(!InpDashboard)
      return;
   Comment(APR_NAME, "  ", (InpTradeMode == APR_MODE_LIVE ? "LIVE" : "SIGNAL ONLY"),
           "\nATAS file: ", g_fileStatus, (g_loaded ? "  (" + g_instrument + ", " + IntegerToString(g_count) + " bars)" : ""),
           "\n", body,
           (g_lastSkip != "" ? "\nLast skip: " + g_lastSkip : ""));
  }

void Process()
  {
   if(GetTickCount64() - g_lastLoadMs >= (ulong)MathMax(InpPollMs, 50) || !g_loaded)
      LoadAtasFile();
   if(!g_loaded)
     {
      Dashboard(g_tester ? "No history file. Add the MT5 Bridge Exporter to an ATAS chart that has the test period loaded."
                         : "No data yet. Start the Mt5BridgeExporter indicator on the ATAS chart.");
      return;
     }

   MqlRates r[];
   if(CopyRates(_Symbol, _Period, 0, 1, r) != 1)
      return;
   MqlRates cur = r[0];
   datetime barTime = cur.time;
   int periodSec = PeriodSeconds(_Period);
   bool firstLook = (barTime != g_statBar);          // first tick of this bar
   if(firstLook)
     {
      g_statBar = barTime;
      g_statBars++;
     }

   if(g_barSeconds > 0 && g_barSeconds != periodSec)
     {
      string mismatch = "TIMEFRAME MISMATCH: the ATAS chart has " + IntegerToString(g_barSeconds) + " s bars, this chart " +
                        IntegerToString(periodSec) + " s. Use the same timeframe on both.";
      if(g_tester && g_statBars == 1 && firstLook)
         Log(mismatch);
      Dashboard(mismatch);
      return;
     }
   if(!g_tester && InpMaxDataAgeSec > 0)
     {
      long age = (long)TimeGMT() - g_writeUtc;
      if(age > InpMaxDataAgeSec || age < -InpMaxDataAgeSec)
        {
         Dashboard("ATAS data is " + IntegerToString(age) + " s old - waiting (limit " + IntegerToString(InpMaxDataAgeSec) + " s).");
         return;
        }
     }
   int idx = FindRow(barTime);
   if(idx < 0)
     {
      long lastSrv = g_bars[g_count - 1].t + ShiftSeconds(barTime);
      Dashboard("No ATAS row for the bar that opened " + TimeToString(barTime, TIME_DATE | TIME_MINUTES) +
                ".\nNewest ATAS bar maps to " + TimeToString((datetime)lastSrv, TIME_DATE | TIME_MINUTES) +
                " server time (shift " + IntegerToString(ShiftSeconds(barTime) / 60) + " min)." +
                "\nIf this never matches, set the time mode to Manual and enter the difference.");
      return;
     }
   if(firstLook)
      g_statMatched++;
   if(idx < InpVolAvgBars)
     {
      Dashboard("Only " + IntegerToString(idx) + " ATAS bars before the current one; " + IntegerToString(InpVolAvgBars) + " needed.");
      return;
     }

   double avgVol = 0.0;
   for(int i = idx - InpVolAvgBars; i < idx; i++)
      avgVol += g_bars[i].volume;
   if(InpVolAvgBars > 0)
      avgVol /= InpVolAvgBars;

   double atr = 0.0;
   double buf[];
   if(g_atr != INVALID_HANDLE && CopyBuffer(g_atr, 0, 1, 1, buf) == 1)
      atr = buf[0];

   SAtasBar a = g_bars[idx];
   SSide side[2];
   EvaluateSide(+1, a, avgVol, cur, atr, side[0]);
   EvaluateSide(-1, a, avgVol, cur, atr, side[1]);

   double elapsedPct = periodSec > 0 ? (double)(TimeCurrent() - barTime) / periodSec * 100.0 : 100.0;
   // In the tester the file already holds the finished bar, so the volume side would look ahead.
   // Holding the entry to the last part of the bar keeps that small; see the documentation.
   double minElapsed = g_tester ? MathMax((double)InpMinBarElapsedPct, (double)InpTesterMinElapsedPct) : (double)InpMinBarElapsedPct;
   bool   timeOK     = elapsedPct >= minElapsed;

   string body = StringFormat("Bar %s  elapsed %.0f%% (entry from %.0f%%)  vol %.0f = %.2f x avg %.0f  delta %.0f [%.0f .. %.0f]",
                              TimeToString(barTime, TIME_MINUTES), elapsedPct, minElapsed, a.volume,
                              (avgVol > 0.0 ? a.volume / avgVol : 0.0), avgVol, a.delta, a.minDelta, a.maxDelta);
   for(int k = 0; k < 2; k++)
      body += StringFormat("\n%-4s  spike %s  wick vol %s (%.0f%%)  delta %s (%.0f%%)  pin bar %s",
                           DirName(k == 0 ? 1 : -1), Flag(side[k].volSpike), Flag(side[k].wickVol), side[k].wickVolPct,
                           Flag(side[k].deltaOK), side[k].deltaPct, Flag(side[k].pin));
   if(barTime == g_tradedBar)
      body += "\nThis bar has its trade.";
   Dashboard(body);

   if(!timeOK || barTime == g_tradedBar)
      return;

   for(int k = 0; k < 2; k++)
     {
      int dir = (k == 0) ? 1 : -1;
      if(!(side[k].volSpike && side[k].wickVol && side[k].deltaOK && side[k].pin))
         continue;
      if((dir > 0 && InpPermit == APR_PERMIT_SELL) || (dir < 0 && InpPermit == APR_PERMIT_BUY))
         continue;

      string reason = StringFormat("vol x%.1f wick %.0f%%", (avgVol > 0.0 ? a.volume / avgVol : 0.0), side[k].wickVolPct);
      if(g_signalBar[k] != barTime)
        {
         g_signalBar[k] = barTime;
         g_statSignals++;
         DrawMarker(dir, barTime, dir > 0 ? cur.low : cur.high, reason);
         if(InpTradeMode == APR_MODE_SIGNAL)
            Notify(DirName(dir) + " signal inside the " + TimeToString(barTime, TIME_MINUTES) + " bar (" + reason + ")");
        }
      if(InpTradeMode != APR_MODE_LIVE)
         continue;
      if(!g_tester && (!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED)))
        {
         Skip("algo trading is disabled");
         continue;
        }

      if(g_attemptBar != barTime)
        {
         g_attemptBar = barTime;
         g_attempts = 0;
         g_retryAfterMs = 0;
        }
      if(g_attempts >= InpMaxAttemptsPerBar || GetTickCount64() < g_retryAfterMs)
         continue;
      int res = TryOpen(dir, barTime, cur, reason);
      if(res > 0)
        {
         g_statTrades++;
         g_tradedBar = barTime;
         g_lastSkip = "";
         break;
        }
      // a rejected order counts as an attempt; a filter (spread, limits) only pauses for a second
      if(res < 0)
         g_attempts++;
      g_retryAfterMs = GetTickCount64() + 1000;
     }
  }

//+------------------------------------------------------------------+
//| Event handlers                                                   |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_tester = (bool)MQLInfoInteger(MQL_TESTER);
   if(InpVolAvgBars < 1 || InpPinWickMinPct <= 0.0 || InpPinWickMinPct > 100.0 || InpMaxAttemptsPerBar < 1 ||
      InpMaxOpenPositions < 1 || (InpFixedLots <= 0.0 && InpRiskPercent <= 0.0) || InpATRPeriod < 1 || StringLen(InpAtasFile) == 0)
     {
      Log("invalid inputs");
      return INIT_PARAMETERS_INCORRECT;
     }
   g_atr = iATR(_Symbol, _Period, InpATRPeriod);
   if(g_atr == INVALID_HANDLE)
      Log("ATR handle failed - the minimum-range test is off");

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints(InpDeviationPoints);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   g_trade.LogLevel(LOG_LEVEL_ERRORS);

   g_signalBar[0] = 0;
   g_signalBar[1] = 0;

   // a restart inside a bar that already traded must not trade it again
   datetime barTime = iTime(_Symbol, _Period, 0);
   datetime newest;
   if(barTime > 0 && EntriesSince(barTime, newest) > 0 && newest >= barTime)
      g_tradedBar = barTime;

   LoadAtasFile();
   if(!g_tester)
      EventSetMillisecondTimer(MathMax(InpPollMs, 50));
   Process();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(g_tester)
      Log("test summary: " + IntegerToString(g_statBars) + " bars, " + IntegerToString(g_statMatched) + " with ATAS data, " +
          IntegerToString(g_statSignals) + " signals, " + IntegerToString(g_statTrades) + " trades" +
          (g_statBars > 0 && g_statMatched == 0 && g_loaded ? ". No bar matched: check the test dates against the history range above and the tester time zone." : ""));
   if(g_atr != INVALID_HANDLE)
      IndicatorRelease(g_atr);
   if(InpDashboard)
      Comment("");
   if(reason == REASON_REMOVE)
      ObjectsDeleteAll(0, APR_PREFIX);
  }

void OnTick()
  {
   ManagePositions();
   Process();
  }

//--- ATAS can print volume while this symbol has no new tick, so the file is also polled on a timer
void OnTimer()
  {
   Process();
  }
//+------------------------------------------------------------------+
