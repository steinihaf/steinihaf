//+------------------------------------------------------------------+
//| SRTrend_MT5_v2.mq5 — EXACT copy of the faithful U_MTF_SRTrend_MT5|
//| port (same 2000-bar scan, same styles, same colors, same         |
//| validated algorithm). ONLY differences from that port:           |
//|   * trendlines extend right so the up+down lines converge and     |
//|     COMPLETE THE TRIANGLE (Stein's requirement)                   |
//|   * ShowTrend defaults ON                                          |
//|   * its own object names (SRv2_ / TRv2_) so it can run alongside   |
//|     the original without clashing.                                |
//| v2.10: price line really hidden when OFF; each SR timeframe      |
//|        (MN1 W1 D1 H4 H1 M15 M5) has its own ON/OFF + line count.  |
//+------------------------------------------------------------------+
#property copyright "Stein + Claude (original: Usama Abu-Yousef 2009)"
#property version   "2.10"
#property indicator_chart_window
#property indicator_buffers 1
#property indicator_plots   1
#property indicator_label1  "PriceLine"
#property indicator_type1   DRAW_LINE
#property indicator_color1  clrLightBlue

input bool  ShowSR        = true;
input bool  ShowTrend     = true;    // v2: trendlines ON by default
input bool  ShowPriceLine = false;
input int   FilterPips    = 0;
input group "=== SR timeframes: ON/OFF and how many lines ==="
input bool  SR_MN1_On    = true;   // MN1 (monthly) SR: show
input int   SR_MN1_Count = 8;      // MN1 (monthly) SR: how many lines
input bool  SR_W1_On     = true;   // W1 (weekly) SR: show
input int   SR_W1_Count  = 8;      // W1 (weekly) SR: how many lines
input bool  SR_D1_On     = true;   // D1 (daily) SR: show
input int   SR_D1_Count  = 8;      // D1 (daily) SR: how many lines
input bool  SR_H4_On     = true;   // H4 SR: show
input int   SR_H4_Count  = 8;      // H4 SR: how many lines
input bool  SR_H1_On     = true;   // H1 SR: show
input int   SR_H1_Count  = 8;      // H1 SR: how many lines
input bool  SR_M15_On    = true;   // M15 SR: show
input int   SR_M15_Count = 8;      // M15 SR: how many lines
input bool  SR_M5_On     = false;  // M5 SR: show
input int   SR_M5_Count  = 8;      // M5 SR: how many lines
input bool  SR_HideBelowChart = true; // Hide SR from timeframes smaller than the chart
input group "=== SR line styles ==="
input int   SRStyle   = 0;
input int   SRwidth1  = 4;
input int   SRwidth2  = 3;
input int   SRwidth3  = 2;
input int   SRwidth4  = 1;
input int   SRwidth5  = 1;
input int   SRwidth6  = 1;
input int   SRwidth7  = 1;         // width for M5 SR
input color SRColor1  = clrMaroon;
input color SRColor2  = clrPurple;
input color SRColor3  = clrRed;
input color SRColor4  = clrBrown;
input color SRColor5  = clrRoyalBlue;
input color SRColor6  = clrChocolate;
input color SRColor7  = clrTeal;   // color for M5 SR
input group "=== Trend line styles ==="
input int   MN1Width = 1;  input int MN1Style = 1;  input color MN1Color = clrDarkViolet;
input int   W1Width  = 1;  input int W1Style  = 1;  input color W1Color  = clrWhite;
input int   D1Width  = 1;  input int D1Style  = 1;  input color D1Color  = clrRed;
input int   H4Width  = 1;  input int H4Style  = 1;  input color H4Color  = clrYellow;
input int   H1Width  = 1;  input int H1Style  = 2;  input color H1Color  = clrAqua;
input int   M15Width = 1;  input int M15Style = 2;  input color M15Color = clrGreen;
input int   M5Width  = 1;  input int M5Style  = 2;  input color M5Color  = clrHotPink;
input group "=== Zigzag settings (Trend) ==="
input int   z1 = 9;
input int   z2 = 0;
input int   z3 = 3;
input group "=== Zigzag settings (SR) ==="
input int   y1 = 12;
input int   y2 = 6;
input int   y3 = 3;

#define ZBUF 2000
double zzMain[ZBUF];
double zzHiCand[ZBUF];
double zzLoCand[ZBUF];
double zzHiStream[ZBUF];
double zzLoStream[ZBUF];
double zzFirstVal = 0;

double   bufPrice[];
int      g_hMA = INVALID_HANDLE;
datetime g_lastBar = 0;

//--- zigzag: verbatim algorithm (validated port) ---------------------
void ZzInit()
  {
   ArrayInitialize(zzMain, 0.0);
   ArrayInitialize(zzHiCand, 0.0);
   ArrayInitialize(zzLoCand, 0.0);
  }
void ZzCompute(ENUM_TIMEFRAMES tf, int depth, int deviation, int backstep)
  {
   int start = iBars(_Symbol, tf) - depth;
   if(start > ZBUF - backstep - 1) start = ZBUF - backstep - 1;
   if(start < 1) return;
   double lastLow = 0, lastHigh = 0, v;
   for(int i = start; i >= 0; i--)
     {
      double lo = iLow(_Symbol, tf, iLowest(_Symbol, tf, MODE_LOW, depth, i));
      if(lo == lastLow) lo = 0.0;
      else
        {
         lastLow = lo;
         if(iLow(_Symbol, tf, i) - lo > deviation * _Point) lo = 0.0;
         else
           {
            for(int b = 1; b <= backstep; b++)
              {
               v = zzLoCand[i + b];
               if(v != 0.0 && v > lo) zzLoCand[i + b] = 0.0;
              }
           }
        }
      if(iLow(_Symbol, tf, i) == lo) zzLoCand[i] = lo; else zzLoCand[i] = 0.0;
      double hi = iHigh(_Symbol, tf, iHighest(_Symbol, tf, MODE_HIGH, depth, i));
      if(hi == lastHigh) hi = 0.0;
      else
        {
         lastHigh = hi;
         if(hi - iHigh(_Symbol, tf, i) > deviation * _Point) hi = 0.0;
         else
           {
            for(int b = 1; b <= backstep; b++)
              {
               v = zzHiCand[i + b];
               if(v != 0.0 && v < hi) zzHiCand[i + b] = 0.0;
              }
           }
        }
      if(iHigh(_Symbol, tf, i) == hi) zzHiCand[i] = hi; else zzHiCand[i] = 0.0;
     }
   int lookFor = 0, lastHighIdx = -1, lastLowIdx = -1;
   double curLow = 0, curHigh = 0;
   for(int i = start; i >= 0; i--)
     {
      switch(lookFor)
        {
         case 0:
            if(curLow == 0.0 && curHigh == 0.0)
              {
               if(zzHiCand[i] != 0.0)
                 { curHigh = iHigh(_Symbol, tf, i); lastHighIdx = i; lookFor = -1; zzMain[i] = curHigh; }
               if(zzLoCand[i] != 0.0)
                 { curLow = iLow(_Symbol, tf, i); lastLowIdx = i; lookFor = 1; zzMain[i] = curLow; }
              }
            break;
         case 1:
            if(zzLoCand[i] != 0.0 && zzLoCand[i] < curLow && zzHiCand[i] == 0.0)
              { zzMain[lastLowIdx] = 0.0; lastLowIdx = i; curLow = zzLoCand[i]; zzMain[i] = curLow; }
            if(zzHiCand[i] != 0.0 && zzLoCand[i] == 0.0)
              { curHigh = zzHiCand[i]; lastHighIdx = i; zzMain[i] = curHigh; lookFor = -1; }
            break;
         case -1:
            if(zzHiCand[i] != 0.0 && zzHiCand[i] > curHigh && zzLoCand[i] == 0.0)
              { zzMain[lastHighIdx] = 0.0; lastHighIdx = i; curHigh = zzHiCand[i]; zzMain[i] = curHigh; }
            if(zzLoCand[i] != 0.0 && zzHiCand[i] == 0.0)
              { curLow = zzLoCand[i]; lastLowIdx = i; zzMain[i] = curLow; lookFor = 1; }
            break;
        }
     }
  }
void FillZtZb()
  {
   ArrayInitialize(zzHiStream, 0.0);
   ArrayInitialize(zzLoStream, 0.0);
   double first = 0, second = 0;
   for(int i = 0; i < ZBUF; i++)
     {
      if(zzMain[i] > 0.0)
        {
         if(first == 0.0) first = zzMain[i];
         else { second = zzMain[i]; break; }
        }
     }
   int toggle = (first > second) ? 1 : 2;
   for(int i = 0; i < ZBUF; i++)
     {
      if(zzMain[i] > 0.0)
        {
         if(toggle == 1) { zzHiStream[i] = zzMain[i]; toggle = 2; }
         else            { zzLoStream[i] = zzMain[i]; toggle = 1; }
        }
     }
  }
void ZzFirstPoint()
  {
   zzFirstVal = 0;
   for(int i = 0; i < ZBUF; i++)
      if(zzMain[i] > 0.0) { zzFirstVal = zzMain[i]; return; }
  }

//--- drawing helpers -------------------------------------------------
void DrawHLine(string name, double price, color clr, int width, int style, string text)
  {
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_HLINE, 0, 0, price);
   else
      ObjectMove(0, name, 0, 0, price);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, name, OBJPROP_BACK, true);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
  }
void EnsureTrendObj(string name, color clr, int width, int style)
  {
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_TREND, 0, 0, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, width);
   ObjectSetInteger(0, name, OBJPROP_BACK, true);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, true);   // v2: extend -> triangle completes
  }

//--- SR: the original DrawSupportResistance selection -----------------
// tf       = which timeframe's support/resistance to draw
// tag      = short name of that timeframe ("H1", "D1"...), used in the line names
// on       = the ON/OFF switch from the inputs
// maxLines = how many lines to draw for this timeframe
void DrawSR(ENUM_TIMEFRAMES tf, string tag, bool on, int maxLines, int width, color clr)
  {
   if(!on || maxLines <= 0) return;                     // switched off -> draw nothing
   // Optional: skip timeframes that are smaller than the chart's own timeframe
   // (for example M5 lines on a D1 chart are only noise).
   if(SR_HideBelowChart && PeriodSeconds(tf) < PeriodSeconds(PERIOD_CURRENT)) return;
   ZzInit();
   ZzCompute(tf, y1, y2, y3);
   int found = 0, seen = 0;
   double closeNow = iClose(_Symbol, PERIOD_CURRENT, 0);
   for(int i = 0; i < ZBUF; i++)
     {
      if(zzMain[i] > 0.0)
        {
         seen++;
         if(seen >= 2)                       // original skips the newest pivot
           {
            found++;
            bool show = true;
            if(FilterPips > 0)
               show = (MathAbs(zzMain[i] - closeNow) / _Point <= FilterPips);
            if(show)
               DrawHLine("SRv2_" + tag + "_" + (string)found, zzMain[i], clr, width, SRStyle,
                         tag + " SR_" + (string)found);
            if(found >= maxLines) break;
           }
        }
     }
  }
//--- trendlines: the original drawDn/drawUpTrend selection ------------
void DrawTrendPair(ENUM_TIMEFRAMES tf, string dnName, string upName)
  {
   ZzInit();
   ZzCompute(tf, z1, z2, z3);
   FillZtZb();
   ZzFirstPoint();
   int nIdx = -1, oIdx = -1; double nVal = 0, oVal = 0;
   for(int i = 0; i < ZBUF; i++)
     {
      double zv = zzHiStream[i];
      if(zv <= 0.0 || zv == zzFirstVal) continue;
      if(nIdx < 0) { nIdx = i; nVal = zv; }
      else if(zv >= nVal) { oIdx = i; oVal = zv; break; }
     }
   if(nIdx >= 0 && oIdx >= 0)
     {
      ObjectMove(0, dnName, 0, iTime(_Symbol, tf, oIdx), oVal);
      ObjectMove(0, dnName, 1, iTime(_Symbol, tf, nIdx), nVal);
     }
   nIdx = -1; oIdx = -1; nVal = 0; oVal = 0;
   for(int i = 0; i < ZBUF; i++)
     {
      double zv = zzLoStream[i];
      if(zv <= 0.0 || zv == zzFirstVal) continue;
      if(nIdx < 0) { nIdx = i; nVal = zv; }
      else if(zv <= nVal) { oIdx = i; oVal = zv; break; }
     }
   if(nIdx >= 0 && oIdx >= 0)
     {
      ObjectMove(0, upName, 0, iTime(_Symbol, tf, oIdx), oVal);
      ObjectMove(0, upName, 1, iTime(_Symbol, tf, nIdx), nVal);
     }
  }

//--- lifecycle ---------------------------------------------------------
int OnInit()
  {
   SetIndexBuffer(0, bufPrice, INDICATOR_DATA);
   PlotIndexSetDouble(0, PLOT_EMPTY_VALUE, 0.0);
   IndicatorSetString(INDICATOR_SHORTNAME, "SRTrend_v2");
   if(ShowPriceLine)
      g_hMA = iMA(_Symbol, PERIOD_CURRENT, 1, -26, MODE_SMA, PRICE_CLOSE);
   else
     {
      // Price line is OFF: tell the chart to draw nothing for this plot,
      // and hide it from the Data Window too.
      PlotIndexSetInteger(0, PLOT_DRAW_TYPE, DRAW_NONE);
      PlotIndexSetInteger(0, PLOT_SHOW_DATA, false);
     }
   if(ShowTrend)
     {
      EnsureTrendObj("TRv2_MN1_Down", MN1Color, MN1Width, MN1Style);
      EnsureTrendObj("TRv2_MN1_Up",   MN1Color, MN1Width, MN1Style);
      EnsureTrendObj("TRv2_W1_Down",  W1Color,  W1Width,  W1Style);
      EnsureTrendObj("TRv2_W1_Up",    W1Color,  W1Width,  W1Style);
      EnsureTrendObj("TRv2_D1_Down",  D1Color,  D1Width,  D1Style);
      EnsureTrendObj("TRv2_D1_Up",    D1Color,  D1Width,  D1Style);
      EnsureTrendObj("TRv2_H4_Down",  H4Color,  H4Width,  H4Style);
      EnsureTrendObj("TRv2_H4_Up",    H4Color,  H4Width,  H4Style);
      EnsureTrendObj("TRv2_H1_Down",  H1Color,  H1Width,  H1Style);
      EnsureTrendObj("TRv2_H1_Up",    H1Color,  H1Width,  H1Style);
      EnsureTrendObj("TRv2_M15_Down", M15Color, M15Width, M15Style);
      EnsureTrendObj("TRv2_M15_Up",   M15Color, M15Width, M15Style);
      EnsureTrendObj("TRv2_M5_Down",  M5Color,  M5Width,  M5Style);
      EnsureTrendObj("TRv2_M5_Up",    M5Color,  M5Width,  M5Style);
     }
   return INIT_SUCCEEDED;
  }
void OnDeinit(const int reason)
  {
   ObjectsDeleteAll(0, "TRv2_", -1, OBJ_TREND);
   ObjectsDeleteAll(0, "SRv2_", -1, OBJ_HLINE);
   if(g_hMA != INVALID_HANDLE) IndicatorRelease(g_hMA);
  }
int OnCalculate(const int rates_total, const int prev_calculated,
                const datetime &time[], const double &open[], const double &high[],
                const double &low[], const double &close[],
                const long &tick_volume[], const long &volume[], const int &spread[])
  {
   // MetaTrader does NOT clear a buffer for us. Without this line the buffer
   // holds random leftover memory, and the chart draws it as a line.
   // 0.0 is our "empty" value (see PLOT_EMPTY_VALUE in OnInit) = draw nothing.
   if(prev_calculated == 0)
      ArrayInitialize(bufPrice, 0.0);
   if(ShowPriceLine && g_hMA != INVALID_HANDLE)
     {
      double tmp[];
      int n = CopyBuffer(g_hMA, 0, 0, rates_total - prev_calculated + 1, tmp);
      if(n > 0)
         for(int k = 0; k < n; k++)
            bufPrice[rates_total - 1 - k] = tmp[n - 1 - k];
     }
   static uint lastGtc = 0;
   datetime bar = iTime(_Symbol, PERIOD_CURRENT, 0);
   uint gtc = GetTickCount();
   if(bar == g_lastBar && gtc - lastGtc < 1000) return rates_total;
   g_lastBar = bar;
   lastGtc = gtc;

   if(ShowTrend)
     {
      DrawTrendPair(PERIOD_MN1, "TRv2_MN1_Down", "TRv2_MN1_Up");
      if(Period() <= PERIOD_W1)  DrawTrendPair(PERIOD_W1,  "TRv2_W1_Down",  "TRv2_W1_Up");
      if(Period() <= PERIOD_D1)  DrawTrendPair(PERIOD_D1,  "TRv2_D1_Down",  "TRv2_D1_Up");
      if(Period() <= PERIOD_H4)  DrawTrendPair(PERIOD_H4,  "TRv2_H4_Down",  "TRv2_H4_Up");
      if(Period() <= PERIOD_H1)  DrawTrendPair(PERIOD_H1,  "TRv2_H1_Down",  "TRv2_H1_Up");
      if(Period() <= PERIOD_M15) DrawTrendPair(PERIOD_M15, "TRv2_M15_Down", "TRv2_M15_Up");
      if(Period() <= PERIOD_M5)  DrawTrendPair(PERIOD_M5,  "TRv2_M5_Down",  "TRv2_M5_Up");
     }
   if(ShowSR)
     {
      // One call per timeframe. Each one checks its own ON/OFF switch and line count.
      DrawSR(PERIOD_MN1, "MN1", SR_MN1_On, SR_MN1_Count, SRwidth1, SRColor1);
      DrawSR(PERIOD_W1,  "W1",  SR_W1_On,  SR_W1_Count,  SRwidth2, SRColor2);
      DrawSR(PERIOD_D1,  "D1",  SR_D1_On,  SR_D1_Count,  SRwidth3, SRColor3);
      DrawSR(PERIOD_H4,  "H4",  SR_H4_On,  SR_H4_Count,  SRwidth4, SRColor4);
      DrawSR(PERIOD_H1,  "H1",  SR_H1_On,  SR_H1_Count,  SRwidth5, SRColor5);
      DrawSR(PERIOD_M15, "M15", SR_M15_On, SR_M15_Count, SRwidth6, SRColor6);
      DrawSR(PERIOD_M5,  "M5",  SR_M5_On,  SR_M5_Count,  SRwidth7, SRColor7);
     }
   return rates_total;
  }
