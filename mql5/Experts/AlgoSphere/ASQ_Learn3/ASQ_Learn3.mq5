//+------------------------------------------------------------------+
//|                                                ASQ_Learn3.mq5    |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  ASQ Learn v3 EA, v4 model - M5 system learned on the history of |
//|  8 markets (XAUUSD XAGUSD EURUSD GBPUSD USDJPY USDCHF USDCAD     |
//|  NZDUSD, 2001 - 30 Nov 2026). Gradient-boosting model (ONNX,     |
//|  embedded), 43 causal features, prediction of the next hour.     |
//|                                                                  |
//|  Rules (same as the research, python/research/gbm3.py):          |
//|  - on each new M5 bar, features of the last closed bar;          |
//|  - prediction x calibration slope = expected move in ATR(100);   |
//|  - model rung D (63 leaves, 400 trees), entry margin 1.25 x cost;|
//|  - enter when |expected move| x ATR > cost (spread + commission, |
//|    never below the market floor);                                |
//|  - no entry from 23:00 to 01:59 server time (rollover);          |
//|  - hold 12 bars (1 hour), one position per symbol;               |
//|  - markets: all 8 by default (InpOnlySelected = false).          |
//|  - lot: risk % of the balance at the safety stop (default 0.5%). |
//+------------------------------------------------------------------+
#property copyright   "Copyright 2026, AlgoSphere Quant"
#property link        "https://www.mql5.com/en/users/robin2.0"
#property version     "1.02"
#property description "ASQ Learn v4 model in the v3 EA: M5 system learned on 8 markets (2001-2026), model embedded (ONNX)."
#property description "Settings chosen on 2009-2018, tested on 2019-2026 (never used for the choice). No guarantee."

#include <Trade/Trade.mqh>
#include <AlgoSphere/Learn/ASQ_Learn.mqh>

#resource "ASQ_Learn4_D.onnx" as uchar g_onnx[]

#define L3_NF        43
#define L3_H         12
#define L3_SLOPE     0.3776
#define L3_MARGIN    1.25
#define L3_WINDOW    4000
#define L3_PFX       "ASQL3_"

enum ENUM_L3_GMT
  {
   L3_GMT_US_DST = 0,   // GMT+2 / GMT+3 with US DST (MetaQuotes, most brokers)
   L3_GMT_LIVE   = 1    // From the terminal clock (live only)
  };

input group "Markets"
input bool        InpOnlySelected  = false;         // Trade only the markets kept by the walk-forward
input double      InpCostFloorPts  = -1;            // Cost floor in points (-1 = table of the market)
input double      InpCommissionPts = 7;             // Commission per trade, in points
input ENUM_L3_GMT InpGmtMode       = L3_GMT_US_DST; // Server time -> GMT
input group "Trading"
input double      InpRiskPct       = 0.5;           // Risk per trade, % of balance at the safety stop (0 = fixed lot)
input double      InpLots          = 0.01;          // Fixed lot (when risk % = 0)
input double      InpSafetySlAtr   = 5.0;           // Safety stop (x ATR 100 of M5, 0 = off)
input ulong       InpMagic         = 20261201;      // Magic number
input int         InpSlippagePts   = 30;            // Max slippage (points)
input group "Checks"
input bool        InpDumpFeatures  = false;         // Write the features of each decision (Common\Files\ASQ_Learn)

CTrade   g_trade;
long     g_onnxH = INVALID_HANDLE;
datetime g_lastBar = 0;
bool     g_selected = false;
double   g_floor = 0.0;
string   g_status = "";
double   g_lastPred = 0.0, g_lastMove = 0.0, g_lastCost = 0.0, g_lastAtr = 0.0;

//+------------------------------------------------------------------+
string L3Base(const string sym)
  {
   const string bases[] = {"XAUUSD", "XAGUSD", "EURUSD", "GBPUSD", "USDJPY", "USDCHF", "USDCAD", "NZDUSD"};
   for(int i = 0; i < ArraySize(bases); i++)
      if(StringFind(sym, bases[i]) >= 0)
         return bases[i];
   if(StringFind(sym, "GOLD") >= 0)   return "XAUUSD";
   if(StringFind(sym, "SILVER") >= 0) return "XAGUSD";
   return "";
  }

double L3FloorPts(const string base)
  {
   if(base == "XAUUSD") return 25;
   if(base == "XAGUSD") return 30;
   if(base == "EURUSD") return 10;
   if(base == "GBPUSD") return 13;
   if(base == "USDJPY") return 12;
   if(base == "USDCHF") return 13;
   return 15;                                          // USDCAD, NZDUSD, others
  }

bool L3Selected(const string base)
  {
   return (base == "EURUSD" || base == "NZDUSD" || base == "USDCAD" || base == "USDJPY");
  }

//--- n-th Sunday of a month (n = 1..5), as a date at 00:00
datetime L3NthSunday(const int y, const int m, const int nth)
  {
   MqlDateTime d;
   ZeroMemory(d);
   d.year = y; d.mon = m; d.day = 1;
   datetime t = StructToTime(d);
   TimeToStruct(t, d);
   const int first = 1 + (7 - d.day_of_week) % 7;    // first Sunday
   d.day = first + 7 * (nth - 1);
   return StructToTime(d);
  }

datetime L3LastSunday(const int y, const int m)
  {
   MqlDateTime d;
   ZeroMemory(d);
   d.year = y + (m == 12 ? 1 : 0); d.mon = (m % 12) + 1; d.day = 1;
   datetime t = StructToTime(d) - 86400;              // last day of month m
   TimeToStruct(t, d);
   return t - d.day_of_week * 86400;
  }

//--- server minus GMT, hours: the rule of the research (US DST, GMT+2 / +3)
int L3ServerOffsetH(const datetime server)
  {
   if(InpGmtMode == L3_GMT_LIVE && !MQLInfoInteger(MQL_TESTER))
      return (int)MathRound((double)(TimeTradeServer() - TimeGMT()) / 3600.0);
   const datetime utc = server - 2 * 3600;
   MqlDateTime d;
   TimeToStruct(utc, d);
   datetime a, b;
   if(d.year >= 2007) { a = L3NthSunday(d.year, 3, 2); b = L3NthSunday(d.year, 11, 1); }
   else               { a = L3NthSunday(d.year, 4, 1); b = L3LastSunday(d.year, 10); }
   a += 7 * 3600;
   b += 6 * 3600;
   return (utc >= a && utc < b) ? 3 : 2;
  }

//--- the 43 features of the last closed bar (same order and clipping as gbm.py)
bool L3Features(float &f[], double &atr, int &srvHour)
  {
   MqlRates r[];
   const int n = CopyRates(_Symbol, PERIOD_M5, 1, L3_WINDOW, r);
   if(n < L3_WINDOW)
      return false;
   float X[];
   double a100[];
   if(!ASQL_BuildFeatures(r, n, false, X, a100))
      return false;
   const int i = n - 1;
   atr = a100[i];
   if(atr <= 0.0)
      return false;
   ArrayResize(f, L3_NF);
   int k = 0;
   for(int j = 0; j < 23; j++)
      f[k++] = X[i * ASQ_LEARN_F + j];
   const double c = r[i].close;
   const int lags[] = {1, 3, 12, 48, 288, 1440};
   for(int q = 0; q < 6; q++)
      f[k++] = (float)MathMax(-30.0, MathMin(30.0, (c - r[i - lags[q]].close) / atr));
   //--- true range means over 12 and 288 bars
   double s12 = 0.0, s288 = 0.0;
   for(int j = 0; j < 288; j++)
     {
      const int b = i - j;
      const double tr = MathMax(r[b].high - r[b].low,
                                MathMax(MathAbs(r[b].high - r[b - 1].close), MathAbs(r[b].low - r[b - 1].close)));
      s288 += tr;
      if(j < 12)
         s12 += tr;
     }
   const double a12 = s12 / 12.0, a288 = s288 / 288.0;
   f[k++] = (float)MathMax(-1.0, MathMin(4.0, a12 / atr - 1.0));
   f[k++] = (float)MathMax(-1.0, MathMin(4.0, (a288 > 0.0 ? atr / a288 - 1.0 : 0.0)));
   const int spans[] = {288, 1440};
   for(int q = 0; q < 2; q++)
     {
      double hh = r[i].high, ll = r[i].low;
      for(int j = 1; j < spans[q]; j++)
        {
         hh = MathMax(hh, r[i - j].high);
         ll = MathMin(ll, r[i - j].low);
        }
      const double rng = hh - ll;
      f[k++] = (float)(rng > 0.0 ? 2.0 * (c - ll) / rng - 1.0 : 0.0);
      f[k++] = (float)MathMax(0.0, MathMin(60.0, (hh - c) / atr));
      f[k++] = (float)MathMax(0.0, MathMin(60.0, (c - ll) / atr));
     }
   const long g = (long)r[i].time - (long)L3ServerOffsetH(r[i].time) * 3600;
   const double hr = (double)(g % 86400) / 3600.0;
   f[k++] = (float)MathSin(2.0 * M_PI * hr / 24.0);
   f[k++] = (float)MathCos(2.0 * M_PI * hr / 24.0);
   f[k++] = (float)((g / 86400 + 4) % 7);
   f[k++] = (float)MathMax(0.0, MathMin(3.0, r[i].spread * _Point / atr));
   const double hl = r[i].high - r[i].low;
   f[k++] = (float)(hl > 0.0 ? (r[i].high - MathMax(r[i].open, c)) / hl : 0.0);
   f[k++] = (float)(hl > 0.0 ? (MathMin(r[i].open, c) - r[i].low) / hl : 0.0);
   MqlDateTime d;
   TimeToStruct(r[i].time, d);
   srvHour = d.hour;
   return (k == L3_NF);
  }

bool L3Predict(const float &f[], double &pred)
  {
   matrixf x(1, L3_NF), y(1, 1);
   for(int j = 0; j < L3_NF; j++)
      x[0][j] = f[j];
   if(!OnnxRun(g_onnxH, ONNX_NO_CONVERSION, x, y))
     {
      PrintFormat("ASQ Learn3: OnnxRun failed, error %d", GetLastError());
      return false;
     }
   pred = (double)y[0][0];
   return true;
  }

void L3Dump(const datetime t, const float &f[], const double pred)
  {
   const string name = "ASQ_Learn\\live_features_" + _Symbol + ".csv";
   const int h = FileOpen(name, FILE_READ | FILE_WRITE | FILE_TXT | FILE_COMMON | FILE_ANSI);
   if(h == INVALID_HANDLE)
      return;
   FileSeek(h, 0, SEEK_END);
   string s = IntegerToString((long)t);
   for(int j = 0; j < L3_NF; j++)
      s += ";" + DoubleToString(f[j], 6);
   FileWriteString(h, s + ";" + DoubleToString(pred, 6) + "\r\n");
   FileClose(h);
  }

//--- position of this EA on the symbol: +1 / -1 / 0, its ticket and open time
int L3Position(ulong &ticket, datetime &opened)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      const ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol || (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      ticket = t;
      opened = (datetime)PositionGetInteger(POSITION_TIME);
      return (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
     }
   ticket = 0;
   opened = 0;
   return 0;
  }

double L3Lots(const int dir, const double stopDist)
  {
   const double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   const double st = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double v = InpLots;
   if(InpRiskPct > 0.0 && stopDist > 0.0)
     {
      const double px = (dir > 0) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
      double loss = 0.0;
      if(OrderCalcProfit(dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, px, px - dir * stopDist, loss)
         && loss < 0.0)
         v = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPct / 100.0 / (-loss);
     }
   v = (st > 0.0) ? MathFloor(v / st + 1e-9) * st : v;
   return NormalizeDouble(MathMax(mn, MathMin(mx, v)), 8);
  }

void L3Show()
  {
   Comment(StringFormat("ASQ Learn 1.02 (M5, model D of 30 Nov 2026, horizon %d bars)\n%s\n"
                        "Market: %s | floor %.0f pts + commission %.0f pts\n"
                        "Last decision: expected move %+.3f ATR | cost %.3f ATR | ATR %s\n%s",
                        L3_H, g_selected ? "Market kept by the walk-forward" :
                        (InpOnlySelected ? "Market NOT kept by the walk-forward: no trading" : "Market NOT kept by the walk-forward (trading anyway)"),
                        _Symbol, g_floor, InpCommissionPts, g_lastMove, g_lastCost, DoubleToString(g_lastAtr, _Digits), g_status));
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   const string base = L3Base(_Symbol);
   g_selected = (base != "" && L3Selected(base));
   g_floor = (InpCostFloorPts >= 0) ? InpCostFloorPts : L3FloorPts(base);
   g_onnxH = OnnxCreateFromBuffer(g_onnx, ONNX_DEFAULT);
   if(g_onnxH == INVALID_HANDLE)
     {
      PrintFormat("ASQ Learn3: model not loaded, error %d", GetLastError());
      return INIT_FAILED;
     }
   const ulong inShape[] = {1, L3_NF};
   const ulong outShape[] = {1, 1};
   if(!OnnxSetInputShape(g_onnxH, 0, inShape) || !OnnxSetOutputShape(g_onnxH, 0, outShape))
     {
      PrintFormat("ASQ Learn3: model shapes refused, error %d", GetLastError());
      return INIT_FAILED;
     }
   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints(InpSlippagePts);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   Print("ASQ Learn3 1.02: model rung D (63 leaves, 400 trees), entry margin 1.25 x cost, learned on M5 2001 - "
         "30 Nov 2026 (8 markets). Chosen on 2009-2018 (walk-forward +1195 R, 9 of 10 years positive); test 2019-2026, "
         "never used for the choice: -635 R with 7 points of commission, +263 R with the spread only. "
         "Past results do not guarantee future results.");
   if(!g_selected)
      PrintFormat("ASQ Learn3: %s is not among the markets kept by the walk-forward (EURUSD, NZDUSD, USDCAD, USDJPY)%s",
                  _Symbol, InpOnlySelected ? " - no trading." : " - trading anyway (InpOnlySelected = false).");
   if(_Period != PERIOD_M5)
      Print("ASQ Learn3: the system works on M5 bars whatever the chart period.");
   g_status = "waiting for the next M5 bar";
   L3Show();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(g_onnxH != INVALID_HANDLE)
      OnnxRelease(g_onnxH);
   Comment("");
  }

void OnTick()
  {
   const datetime bar = iTime(_Symbol, PERIOD_M5, 0);
   if(bar == 0 || bar == g_lastBar)
      return;
   //--- 1. close a position held for H bars
   ulong ticket;
   datetime opened;
   int pos = L3Position(ticket, opened);
   if(pos != 0)
     {
      const int held = iBarShift(_Symbol, PERIOD_M5, opened);     // bars since the entry bar
      if(held < L3_H)
        {
         g_lastBar = bar;
         g_status = StringFormat("%s position, %d of %d bars", pos > 0 ? "LONG" : "SHORT", held, L3_H);
         L3Show();
         return;
        }
      if(!g_trade.PositionClose(ticket))
         return;                                       // retry on the next tick
      pos = 0;
     }
   //--- 2. decision on the last closed bar
   float f[];
   double atr;
   int srvHour;
   if(!L3Features(f, atr, srvHour))
     {
      g_status = "waiting for M5 history (" + IntegerToString(L3_WINDOW) + " bars)";
      L3Show();
      return;                                          // retry on the next tick
     }
   g_lastBar = bar;
   double pred;
   if(!L3Predict(f, pred))
      return;
   if(InpDumpFeatures)
      L3Dump(iTime(_Symbol, PERIOD_M5, 1), f, pred);
   const double move = L3_SLOPE * pred;
   const double spreadNow = SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID);
   const double cost = MathMax(g_floor * _Point, spreadNow + InpCommissionPts * _Point);
   g_lastPred = pred;
   g_lastMove = move;
   g_lastCost = L3_MARGIN * cost / atr;
   g_lastAtr = atr;
   if(!g_selected && InpOnlySelected)
     {
      g_status = "market not kept: no trading";
      L3Show();
      return;
     }
   if(srvHour == 23 || srvHour == 0 || srvHour == 1)
     {
      g_status = "rollover hours (23:00-01:59 server): no entry";
      L3Show();
      return;
     }
   if(MathAbs(move) * atr <= L3_MARGIN * cost)
     {
      g_status = "expected move below the cost: no entry";
      L3Show();
      return;
     }
   const int dir = (move > 0.0) ? 1 : -1;
   const double px = (dir > 0) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   const double minD = (double)(SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) + 5) * _Point;
   const double stopDist = MathMax((InpSafetySlAtr > 0.0 ? InpSafetySlAtr : 5.0) * atr, minD);
   const double sl = (InpSafetySlAtr > 0.0) ? NormalizeDouble(px - dir * stopDist, _Digits) : 0.0;
   const double lots = L3Lots(dir, stopDist);
   const bool ok = (dir > 0) ? g_trade.Buy(lots, _Symbol, 0.0, sl, 0.0, "ASQ Learn3")
                             : g_trade.Sell(lots, _Symbol, 0.0, sl, 0.0, "ASQ Learn3");
   g_status = ok ? StringFormat("%s %.2f lot opened, exit after %d bars", dir > 0 ? "LONG" : "SHORT", lots, L3_H)
                 : StringFormat("order refused (%u)", g_trade.ResultRetcode());
   L3Show();
  }
//+------------------------------------------------------------------+
