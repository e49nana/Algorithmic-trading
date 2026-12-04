//+------------------------------------------------------------------+
//|                                              ASQ_LearnML.mqh     |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  ML engine shared by the AlgoSphere Quant EAs (Pro, Prime).       |
//|                                                                  |
//|  The ASQ Learn model, rung D (gradient boosting, 63 leaves,      |
//|  400 trees), learned on the M5 history of 8 markets (XAUUSD      |
//|  XAGUSD EURUSD GBPUSD USDJPY USDCHF USDCAD NZDUSD, 2001 - 30 Nov |
//|  2026), embedded as ONNX. Same rules as the research             |
//|  (python/research/gbm4.py) and the ASQ_Learn3 EA 1.02:           |
//|  - on each new M5 bar, 43 features of the last closed bar;       |
//|  - prediction x calibration slope = expected move over the next  |
//|    12 bars, in ATR(100) of M5;                                    |
//|  - entry when |expected move| x ATR > 1.25 x cost, cost = spread |
//|    + commission, never below the floor of the market;            |
//|  - no entry from 23:00 to 01:59 server time (rollover spreads);  |
//|  - exit after 12 M5 bars (1 hour), safety stop at 5 x ATR;       |
//|  - one position per symbol, own magic number;                    |
//|  - other symbols than the 8 learned markets: no entry unless     |
//|    SetAllowUnknown(true) (never tested).                          |
//|  Settings chosen on 2009-2018, tested on 2019-2026: +263 R with  |
//|  the spread only, -635 R with 7 points of commission per trade.  |
//+------------------------------------------------------------------+
#ifndef ASQ_LEARN_ML_MQH
#define ASQ_LEARN_ML_MQH

#include <Trade/Trade.mqh>
#include <AlgoSphere/Learn/ASQ_Learn.mqh>

#resource "\\Include\\AlgoSphere\\Learn\\ASQ_Learn4_D.onnx" as uchar g_asqMlOnnxBuf[]

#define ASQML_NF        43
#define ASQML_H         12
#define ASQML_SLOPE     0.3776
#define ASQML_MARGIN    1.25
#define ASQML_WINDOW    4000
#define ASQML_MODEL     "ASQ Learn D (M5, 8 markets, 2001 - 30 Nov 2026)"

long g_asqMlOnnx  = INVALID_HANDLE;   // one model for every instance
int  g_asqMlUsers = 0;

//--- market of a broker symbol (suffixes and GOLD / SILVER names)
string ASQML_Base(const string sym)
  {
   string s = sym;
   StringToUpper(s);
   const string bases[] = {"XAUUSD", "XAGUSD", "EURUSD", "GBPUSD", "USDJPY", "USDCHF", "USDCAD", "NZDUSD"};
   for(int i = 0; i < ArraySize(bases); i++)
      if(StringFind(s, bases[i]) >= 0)
         return bases[i];
   if(StringFind(s, "GOLD") >= 0)   return "XAUUSD";
   if(StringFind(s, "SILVER") >= 0) return "XAGUSD";
   return "";
  }

//--- cost floor of the research, in points
double ASQML_FloorPts(const string base)
  {
   if(base == "XAUUSD") return 25;
   if(base == "XAGUSD") return 30;
   if(base == "EURUSD") return 10;
   if(base == "GBPUSD") return 13;
   if(base == "USDJPY") return 12;
   if(base == "USDCHF") return 13;
   return 15;
  }

//--- markets kept by the walk-forward of the research
bool ASQML_Selected(const string base)
  {
   return (base == "EURUSD" || base == "NZDUSD" || base == "USDCAD" || base == "USDJPY");
  }

datetime ASQML_NthSunday(const int y, const int m, const int nth)
  {
   MqlDateTime d;
   ZeroMemory(d);
   d.year = y; d.mon = m; d.day = 1;
   datetime t = StructToTime(d);
   TimeToStruct(t, d);
   d.day = 1 + (7 - d.day_of_week) % 7 + 7 * (nth - 1);
   return StructToTime(d);
  }

datetime ASQML_LastSunday(const int y, const int m)
  {
   MqlDateTime d;
   ZeroMemory(d);
   d.year = y + (m == 12 ? 1 : 0); d.mon = (m % 12) + 1; d.day = 1;
   const datetime t = StructToTime(d) - 86400;
   TimeToStruct(t, d);
   return t - d.day_of_week * 86400;
  }

//--- server minus GMT in hours. Live: terminal clock. Tester: GMT+2 / GMT+3
//--- with the US daylight saving dates (MetaQuotes and most MT5 brokers),
//--- the rule the model was trained with.
int ASQML_ServerOffsetH(const datetime server)
  {
   if(!MQLInfoInteger(MQL_TESTER))
      return (int)MathRound((double)(TimeTradeServer() - TimeGMT()) / 3600.0);
   const datetime utc = server - 2 * 3600;
   MqlDateTime d;
   TimeToStruct(utc, d);
   datetime a, b;
   if(d.year >= 2007) { a = ASQML_NthSunday(d.year, 3, 2); b = ASQML_NthSunday(d.year, 11, 1); }
   else               { a = ASQML_NthSunday(d.year, 4, 1); b = ASQML_LastSunday(d.year, 10); }
   a += 7 * 3600;
   b += 6 * 3600;
   return (utc >= a && utc < b) ? 3 : 2;
  }

//+------------------------------------------------------------------+
//| One ML engine on one symbol                                       |
//+------------------------------------------------------------------+
class CASQLearnML
  {
protected:
   CTrade            m_trade;
   string            m_sym;
   ulong             m_magic;
   bool              m_on;
   bool              m_ready;
   bool              m_selected;
   bool              m_onlySelected;
   bool              m_known;            // one of the 8 markets the model learned
   bool              m_allowUnknown;     // trade other symbols too (never tested)
   bool              m_netting;
   double            m_floorPts;
   double            m_commPts;
   double            m_slAtr;
   double            m_riskPct;
   double            m_fixedLot;
   string            m_comment;
   datetime          m_lastBar;
   string            m_status;
   string            m_why;
   string            m_event;
   double            m_lastMove;
   double            m_lastCost;
   int               m_dayTrades;
   datetime          m_day;

   bool              Features(float &f[], double &atr, int &srvHour);
   bool              Predict(const float &f[], double &pred);
   int               Position(ulong &ticket, datetime &opened) const;
   bool              OtherPositionOnSymbol() const;
   //--- lot for a stop distance in price; 0 = no trade. EAs override it with their own risk engine.
   virtual double    Lots(const int dir, const double stopDist);

public:
                     CASQLearnML(void) : m_magic(0), m_on(false), m_ready(false), m_selected(false), m_onlySelected(false),
                                         m_known(false), m_allowUnknown(false),
                                         m_netting(false), m_floorPts(0), m_commPts(7), m_slAtr(5), m_riskPct(0.5),
                                         m_fixedLot(0.01), m_lastBar(0), m_lastMove(0), m_lastCost(0), m_dayTrades(0), m_day(0) {}
   bool              Init(const string sym, const ulong magic, const bool enabled, const double commissionPts,
                          const double floorPts, const bool onlySelected, const double safetySlAtr,
                          const int slippagePts, const string comment, const double riskPct = 0.5, const double fixedLot = 0.01);
   void              Deinit(void);
   //--- every tick. Exits after 12 bars always run when exitsAllowed; entries only when allowEntries.
   void              Tick(const bool allowEntries, const string block, const bool exitsAllowed = true);
   bool              HasOpen(void) const { ulong t; datetime o; return Position(t, o) != 0; }
   int               Direction(void) const { ulong t; datetime o; return Position(t, o); }
   void              CloseAll(void);
   bool              Ready(void)          const { return m_ready; }
   bool              Enabled(void)        const { return m_ready && m_on; }
   void              SetEnabled(const bool on)  { m_on = on; }
   void              SetAllowUnknown(const bool on) { m_allowUnknown = on; }
   bool              KnownMarket(void)    const { return m_known; }
   string            Symbol(void)         const { return m_sym; }
   ulong             Magic(void)          const { return m_magic; }
   bool              SelectedMarket(void) const { return m_selected; }
   string            Status(void)         const { return m_status; }
   double            LastMove(void)       const { return m_lastMove; }
   double            LastCost(void)       const { return m_lastCost; }
   int               TradesToday(void)    const { return m_dayTrades; }
   string            PopEvent(void)             { string e = m_event; m_event = ""; return e; }
  };

//+------------------------------------------------------------------+
bool CASQLearnML::Init(const string sym, const ulong magic, const bool enabled, const double commissionPts,
                       const double floorPts, const bool onlySelected, const double safetySlAtr,
                       const int slippagePts, const string comment, const double riskPct, const double fixedLot)
  {
   m_sym          = sym;
   m_magic        = magic;
   m_on           = enabled;
   m_commPts      = MathMax(0.0, commissionPts);
   m_onlySelected = onlySelected;
   m_slAtr        = (safetySlAtr > 0.0) ? safetySlAtr : 5.0;
   m_riskPct      = riskPct;
   m_fixedLot     = fixedLot;
   m_comment      = comment;
   m_lastBar      = 0;
   const string base = ASQML_Base(sym);
   m_known        = (base != "");
   m_selected     = (m_known && ASQML_Selected(base));
   m_floorPts     = (floorPts >= 0.0) ? floorPts : ASQML_FloorPts(base);
   m_netting      = (AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
   m_status       = enabled ? "waiting for the next M5 bar" : "off";
   m_ready        = false;
   if(!SymbolSelect(sym, true))
     {
      m_status = "symbol not available";
      return false;
     }
   if(g_asqMlOnnx == INVALID_HANDLE)
     {
      g_asqMlOnnx = OnnxCreateFromBuffer(g_asqMlOnnxBuf, ONNX_DEFAULT);
      if(g_asqMlOnnx == INVALID_HANDLE)
        {
         m_status = "model not loaded (error " + IntegerToString(GetLastError()) + ")";
         return false;
        }
      const ulong inShape[]  = {1, ASQML_NF};
      const ulong outShape[] = {1, 1};
      if(!OnnxSetInputShape(g_asqMlOnnx, 0, inShape) || !OnnxSetOutputShape(g_asqMlOnnx, 0, outShape))
        {
         m_status = "model shapes refused (error " + IntegerToString(GetLastError()) + ")";
         OnnxRelease(g_asqMlOnnx);
         g_asqMlOnnx = INVALID_HANDLE;
         return false;
        }
     }
   g_asqMlUsers++;
   m_trade.SetExpertMagicNumber(magic);
   m_trade.SetDeviationInPoints(slippagePts);
   m_trade.SetTypeFillingBySymbol(sym);
   m_trade.LogLevel(LOG_LEVEL_ERRORS);
   m_ready = true;
   return true;
  }

void CASQLearnML::Deinit(void)
  {
   if(!m_ready)
      return;
   m_ready = false;
   g_asqMlUsers--;
   if(g_asqMlUsers <= 0 && g_asqMlOnnx != INVALID_HANDLE)
     {
      OnnxRelease(g_asqMlOnnx);
      g_asqMlOnnx  = INVALID_HANDLE;
      g_asqMlUsers = 0;
     }
  }

//--- the 43 features of the last closed M5 bar (same order and clipping as python/research/gbm.py)
bool CASQLearnML::Features(float &f[], double &atr, int &srvHour)
  {
   MqlRates r[];
   const int n = CopyRates(m_sym, PERIOD_M5, 1, ASQML_WINDOW, r);
   if(n < ASQML_WINDOW)
      return false;
   float X[];
   double a100[];
   if(!ASQL_BuildFeatures(r, n, false, X, a100))
      return false;
   const int i = n - 1;
   atr = a100[i];
   if(atr <= 0.0)
      return false;
   const double pt = SymbolInfoDouble(m_sym, SYMBOL_POINT);
   ArrayResize(f, ASQML_NF);
   int k = 0;
   for(int j = 0; j < 23; j++)
      f[k++] = X[i * ASQ_LEARN_F + j];
   const double c = r[i].close;
   const int lags[] = {1, 3, 12, 48, 288, 1440};
   for(int q = 0; q < 6; q++)
      f[k++] = (float)MathMax(-30.0, MathMin(30.0, (c - r[i - lags[q]].close) / atr));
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
   const long g = (long)r[i].time - (long)ASQML_ServerOffsetH(r[i].time) * 3600;
   const double hr = (double)(g % 86400) / 3600.0;
   f[k++] = (float)MathSin(2.0 * M_PI * hr / 24.0);
   f[k++] = (float)MathCos(2.0 * M_PI * hr / 24.0);
   f[k++] = (float)((g / 86400 + 4) % 7);
   f[k++] = (float)MathMax(0.0, MathMin(3.0, r[i].spread * pt / atr));
   const double hl = r[i].high - r[i].low;
   f[k++] = (float)(hl > 0.0 ? (r[i].high - MathMax(r[i].open, c)) / hl : 0.0);
   f[k++] = (float)(hl > 0.0 ? (MathMin(r[i].open, c) - r[i].low) / hl : 0.0);
   MqlDateTime d;
   TimeToStruct(r[i].time, d);
   srvHour = d.hour;
   return (k == ASQML_NF);
  }

bool CASQLearnML::Predict(const float &f[], double &pred)
  {
   matrixf x(1, ASQML_NF), y(1, 1);
   for(int j = 0; j < ASQML_NF; j++)
      x[0][j] = f[j];
   if(!OnnxRun(g_asqMlOnnx, ONNX_NO_CONVERSION, x, y))
      return false;
   pred = (double)y[0][0];
   return true;
  }

int CASQLearnML::Position(ulong &ticket, datetime &opened) const
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      const ulong t = PositionGetTicket(i);
      if(t == 0 || PositionGetString(POSITION_SYMBOL) != m_sym || (ulong)PositionGetInteger(POSITION_MAGIC) != m_magic)
         continue;
      ticket = t;
      opened = (datetime)PositionGetInteger(POSITION_TIME);
      return (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
     }
   ticket = 0;
   opened = 0;
   return 0;
  }

bool CASQLearnML::OtherPositionOnSymbol() const
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      const ulong t = PositionGetTicket(i);
      if(t != 0 && PositionGetString(POSITION_SYMBOL) == m_sym && (ulong)PositionGetInteger(POSITION_MAGIC) != m_magic)
         return true;
     }
   return false;
  }

//--- default sizing: risk % of the balance lost at the safety stop, or a fixed lot.
//--- No trade when the broker minimum lot would risk more than twice the target.
double CASQLearnML::Lots(const int dir, const double stopDist)
  {
   const double mn = SymbolInfoDouble(m_sym, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(m_sym, SYMBOL_VOLUME_MAX);
   const double st = SymbolInfoDouble(m_sym, SYMBOL_VOLUME_STEP);
   double v = m_fixedLot;
   if(m_riskPct > 0.0 && stopDist > 0.0)
     {
      const double px = (dir > 0) ? SymbolInfoDouble(m_sym, SYMBOL_ASK) : SymbolInfoDouble(m_sym, SYMBOL_BID);
      double loss = 0.0;
      if(!OrderCalcProfit(dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, m_sym, 1.0, px, px - dir * stopDist, loss) || loss >= 0.0)
        {
         m_why = "NO_PRICE";
         return 0.0;
        }
      v = AccountInfoDouble(ACCOUNT_BALANCE) * m_riskPct / 100.0 / (-loss);
      if(v < mn && mn * (-loss) > 2.0 * AccountInfoDouble(ACCOUNT_BALANCE) * m_riskPct / 100.0)
        {
         m_why = "MIN_LOT";
         return 0.0;
        }
     }
   v = (st > 0.0) ? MathFloor(v / st + 1e-9) * st : v;
   return NormalizeDouble(MathMax(mn, MathMin(mx, v)), 8);
  }

void CASQLearnML::CloseAll(void)
  {
   ulong t;
   datetime o;
   if(m_ready && Position(t, o) != 0)
      m_trade.PositionClose(t);
  }

//+------------------------------------------------------------------+
void CASQLearnML::Tick(const bool allowEntries, const string block, const bool exitsAllowed)
  {
   if(!m_ready || !exitsAllowed)
      return;
   const datetime bar = iTime(m_sym, PERIOD_M5, 0);
   if(bar == 0 || bar == m_lastBar)
      return;
   MqlDateTime dd;
   TimeToStruct(bar, dd);
   const datetime day = bar - (dd.hour * 3600 + dd.min * 60);
   if(day != m_day) { m_day = day; m_dayTrades = 0; }
   //--- 1. exit after 12 bars (also when the engine is off or blocked)
   ulong ticket;
   datetime opened;
   if(Position(ticket, opened) != 0)
     {
      const int held = iBarShift(m_sym, PERIOD_M5, opened);
      if(held < ASQML_H)
        {
         m_lastBar = bar;
         m_status = StringFormat("in trade, bar %d of %d", held, ASQML_H);
         return;
        }
      if(!m_trade.PositionClose(ticket))
         return;                                       // retried on the next tick
      m_event = "ML engine " + m_sym + ": position closed after " + IntegerToString(ASQML_H) + " bars";
     }
   if(!m_on)
     {
      m_lastBar = bar;
      m_status = "off";
      return;
     }
   if(!allowEntries)
     {
      m_lastBar = bar;
      m_status = "no entry: " + block;
      return;
     }
   if(!m_known && !m_allowUnknown)
     {
      m_lastBar = bar;
      m_status = "not one of the 8 learned markets: no entry";
      return;
     }
   //--- 2. decision on the last closed bar
   float f[];
   double atr;
   int srvHour;
   if(!Features(f, atr, srvHour))
     {
      m_status = "loading M5 history (" + IntegerToString(ASQML_WINDOW) + " bars)";
      return;                                          // retried on the next tick
     }
   m_lastBar = bar;
   double pred;
   if(!Predict(f, pred))
     {
      m_status = "model error " + IntegerToString(GetLastError());
      return;
     }
   const double pt = SymbolInfoDouble(m_sym, SYMBOL_POINT);
   const double ask = SymbolInfoDouble(m_sym, SYMBOL_ASK), bid = SymbolInfoDouble(m_sym, SYMBOL_BID);
   const double move = ASQML_SLOPE * pred;
   const double cost = MathMax(m_floorPts * pt, (ask - bid) + m_commPts * pt);
   m_lastMove = move;
   m_lastCost = ASQML_MARGIN * cost / atr;
   if(m_onlySelected && !m_selected)
     {
      m_status = "market not kept by the walk-forward";
      return;
     }
   if(srvHour == 23 || srvHour == 0 || srvHour == 1)
     {
      m_status = "rollover hours: no entry";
      return;
     }
   if(MathAbs(move) * atr <= ASQML_MARGIN * cost)
     {
      m_status = StringFormat("no edge: %+.2f ATR expected, cost %.2f ATR", move, m_lastCost);
      return;
     }
   if(m_netting && OtherPositionOnSymbol())
     {
      m_status = "netting account: symbol busy";
      return;
     }
   const int dir = (move > 0.0) ? 1 : -1;
   const int digits = (int)SymbolInfoInteger(m_sym, SYMBOL_DIGITS);
   const double px = (dir > 0) ? ask : bid;
   const double minD = (double)(SymbolInfoInteger(m_sym, SYMBOL_TRADE_STOPS_LEVEL) + 5) * pt;
   const double stopDist = MathMax(m_slAtr * atr, minD);
   const double sl = NormalizeDouble(px - dir * stopDist, digits);
   m_why = "";
   const double lots = Lots(dir, stopDist);
   if(lots <= 0.0)
     {
      m_status = "no entry: lot " + (m_why != "" ? m_why : "0");
      return;
     }
   const bool ok = (dir > 0) ? m_trade.Buy(lots, m_sym, 0.0, sl, 0.0, m_comment)
                             : m_trade.Sell(lots, m_sym, 0.0, sl, 0.0, m_comment);
   if(ok)
     {
      m_dayTrades++;
      m_status = StringFormat("%s %.2f lot, exit after %d bars", dir > 0 ? "LONG" : "SHORT", lots, ASQML_H);
      m_event  = StringFormat("ML engine %s: %s %.2f lot (expected %+.2f ATR in 1 hour)", m_sym,
                              dir > 0 ? "BUY" : "SELL", lots, move);
     }
   else
      m_status = StringFormat("order refused (%u)", m_trade.ResultRetcode());
  }

#endif
//+------------------------------------------------------------------+
