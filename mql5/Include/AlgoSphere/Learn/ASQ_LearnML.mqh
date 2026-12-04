//+------------------------------------------------------------------+
//|                                              ASQ_LearnML.mqh     |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  ML engine and Machine Learning panel shared by the AlgoSphere    |
//|  Quant EAs (Pro, Prime, AnaCristina, Quant Valencia Gold). v5.    |
//|                                                                  |
//|  Model: ASQ Learn rung D (gradient boosting, 63 leaves, 400      |
//|  trees, 43 causal features), learned on the M5 history of 8      |
//|  markets (XAUUSD XAGUSD EURUSD GBPUSD USDJPY USDCHF USDCAD       |
//|  NZDUSD), embedded as ONNX.                                       |
//|                                                                  |
//|  Walk-forward by construction: the EA carries one model per      |
//|  2-year block since 2007, each trained only on the years before  |
//|  it, and the final model trained up to 30 Nov 2026. On every bar |
//|  it uses the newest model whose training ended before that bar.  |
//|  A Strategy Tester run therefore trades each year with a model   |
//|  that never saw it, and live trading uses the final model. Same  |
//|  code in the tester and live: no tester-only behaviour.          |
//|                                                                  |
//|  Rules (python/research/gbm5.py, chosen on 2009-2018, tested on  |
//|  2019-2026):                                                      |
//|  - each new M5 bar: 43 features of the last closed bar;           |
//|  - expected move over 12 bars = model output x calibration slope |
//|    of that model (past-only), in ATR(100) of M5;                  |
//|  - entry when |expected move| x ATR > margin x cost, cost =      |
//|    spread + commission, never below the floor of the market,     |
//|    margin per market (1.0 or 1.25);                               |
//|  - exit after 12 bars, pushed 12 bars further by each new signal |
//|    in the same direction; a signal in the other direction closes |
//|    and reverses;                                                  |
//|  - no decision from 23:00 to 01:59 server time (rollover);        |
//|  - safety stop 5 x ATR; one position per symbol, own magic;      |
//|  - no entry outside the 8 learned markets unless allowed;        |
//|  - default market set: EURUSD USDJPY GBPUSD USDCHF XAUUSD (the   |
//|    other 3 learned markets on request);                          |
//|  - drawdown brake: risk halved while the balance is more than 6% |
//|    under its peak since start; EA risk factor (0.5 on gold-only  |
//|    EAs); off on netting accounts unless allowed.                 |
//|  One account, 2015-2026, tester costs: +420 %, max DD 13.5 %      |
//|  (all 8 markets, no brake: +559 %, max DD 29.8 %).               |
//|  Test 2019-2026: -209 R with 7 points of commission, +950 R with |
//|  the spread only. Past results do not guarantee future results.  |
//+------------------------------------------------------------------+
#ifndef ASQ_LEARN_ML_MQH
#define ASQ_LEARN_ML_MQH

#include <Trade/Trade.mqh>
#include <AlgoSphere/Learn/ASQ_Learn.mqh>

#resource "\\Include\\AlgoSphere\\Learn\\ASQ_Learn4_D.onnx" as uchar g_asqMlOnnxBuf[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2007.onnx" as uchar g_asqMlWf2007[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2009.onnx" as uchar g_asqMlWf2009[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2011.onnx" as uchar g_asqMlWf2011[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2013.onnx" as uchar g_asqMlWf2013[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2015.onnx" as uchar g_asqMlWf2015[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2017.onnx" as uchar g_asqMlWf2017[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2019.onnx" as uchar g_asqMlWf2019[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2021.onnx" as uchar g_asqMlWf2021[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2023.onnx" as uchar g_asqMlWf2023[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2025.onnx" as uchar g_asqMlWf2025[]

#define ASQML_NF        43
#define ASQML_H         12
#define ASQML_WINDOW    4000
#define ASQML_SCORE_N   300
#define ASQML_VERSION   "v5"
#define ASQML_MODEL     "ASQ Learn v5 (model D, M5, 8 markets, 2001 - 30 Nov 2026, walk-forward set since 2007)"

//--- the walk-forward set (python/research/gbm5_models.py): start of the period each model may trade,
//--- i.e. the day after the end of its training, and its past-only calibration slope. The last one is
//--- the final model (trained up to 30 Nov 2026), used live.
#define ASQML_NMODELS   11
datetime g_asqMlCut[ASQML_NMODELS]   = {D'2007.01.01', D'2009.01.01', D'2011.01.01', D'2013.01.01', D'2015.01.01', D'2017.01.01', D'2019.01.01', D'2021.01.01', D'2023.01.01', D'2025.01.01', D'2026.12.01'};
double   g_asqMlSlope[ASQML_NMODELS] = {0.416354, 0.464722, 0.450199, 0.429560, 0.408938, 0.414006, 0.421155, 0.413933, 0.400933, 0.382707, 0.377595};

long ASQML_CreateSession(const int k)
  {
   switch(k)
     {
      case 0: return OnnxCreateFromBuffer(g_asqMlWf2007, ONNX_DEFAULT);
      case 1: return OnnxCreateFromBuffer(g_asqMlWf2009, ONNX_DEFAULT);
      case 2: return OnnxCreateFromBuffer(g_asqMlWf2011, ONNX_DEFAULT);
      case 3: return OnnxCreateFromBuffer(g_asqMlWf2013, ONNX_DEFAULT);
      case 4: return OnnxCreateFromBuffer(g_asqMlWf2015, ONNX_DEFAULT);
      case 5: return OnnxCreateFromBuffer(g_asqMlWf2017, ONNX_DEFAULT);
      case 6: return OnnxCreateFromBuffer(g_asqMlWf2019, ONNX_DEFAULT);
      case 7: return OnnxCreateFromBuffer(g_asqMlWf2021, ONNX_DEFAULT);
      case 8: return OnnxCreateFromBuffer(g_asqMlWf2023, ONNX_DEFAULT);
      case 9: return OnnxCreateFromBuffer(g_asqMlWf2025, ONNX_DEFAULT);
      case 10: return OnnxCreateFromBuffer(g_asqMlOnnxBuf, ONNX_DEFAULT);
     }
   return INVALID_HANDLE;
  }

//--- one ONNX session per model, created when first needed, shared by every engine
long g_asqMlSess[ASQML_NMODELS];
int  g_asqMlUsers = 0;
bool g_asqMlInit  = false;

void ASQML_InitTable(void)
  {
   if(g_asqMlInit)
      return;
   for(int k = 0; k < ASQML_NMODELS; k++)
      g_asqMlSess[k] = INVALID_HANDLE;
   g_asqMlInit = true;
  }

//--- index of the newest model trained before t (-1: none)
int ASQML_ModelFor(const datetime t)
  {
   int best = -1;
   for(int k = 0; k < ASQML_NMODELS; k++)
      if(g_asqMlCut[k] <= t)
         best = k;
   return best;
  }

long ASQML_Session(const int k)
  {
   ASQML_InitTable();
   if(k < 0 || k >= ASQML_NMODELS)
      return INVALID_HANDLE;
   if(g_asqMlSess[k] != INVALID_HANDLE)
      return g_asqMlSess[k];
   long h = ASQML_CreateSession(k);
   if(h == INVALID_HANDLE)
      return INVALID_HANDLE;
   const ulong inShape[]  = {1, ASQML_NF};
   const ulong outShape[] = {1, 1};
   if(!OnnxSetInputShape(h, 0, inShape) || !OnnxSetOutputShape(h, 0, outShape))
     {
      OnnxRelease(h);
      return INVALID_HANDLE;
     }
   g_asqMlSess[k] = h;
   return h;
  }

void ASQML_ReleaseAll(void)
  {
   if(!g_asqMlInit)
      return;
   for(int k = 0; k < ASQML_NMODELS; k++)
      if(g_asqMlSess[k] != INVALID_HANDLE)
        {
         OnnxRelease(g_asqMlSess[k]);
         g_asqMlSess[k] = INVALID_HANDLE;
        }
  }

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

//--- entry margin of each market, chosen on 2009-2018 (python/research/gbm5_choice.json)
double ASQML_Margin(const string base)
  {
   if(base == "XAUUSD" || base == "XAGUSD" || base == "NZDUSD")
      return 1.0;
   return 1.25;
  }

//--- default market set: the 5 markets with the smoothest curve (chosen after 2019-2026: hindsight, disclosed)
bool ASQML_Core(const string base)
  {
   return (base == "EURUSD" || base == "USDJPY" || base == "GBPUSD" || base == "USDCHF" || base == "XAUUSD");
  }

//--- drawdown brake: the balance peak since start, shared by every engine of the EA
double g_asqMlPeak = 0.0;
#define ASQML_BRAKE_DD   0.06
double ASQML_BrakeFactor(void)
  {
   const double b = AccountInfoDouble(ACCOUNT_BALANCE);
   if(b > g_asqMlPeak)
      g_asqMlPeak = b;
   return (g_asqMlPeak > 0.0 && b < g_asqMlPeak * (1.0 - ASQML_BRAKE_DD)) ? 0.5 : 1.0;
  }

string ASQML_Date(const datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   const string mon[] = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
   return IntegerToString(d.day) + " " + mon[d.mon - 1] + " " + IntegerToString(d.year);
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

//--- server minus GMT in hours. Live: terminal clock. Tester: GMT+2 / GMT+3 with the US daylight saving
//--- dates (MetaQuotes and most MT5 brokers), the rule the model was trained with.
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

//--- panel and chart drawings: live and visual tester only (a plain backtest or an optimisation stays fast)
bool ASQML_Drawing(void)
  {
   if(MQLInfoInteger(MQL_OPTIMIZATION) || MQLInfoInteger(MQL_FRAME_MODE))
      return false;
   return !MQLInfoInteger(MQL_TESTER) || MQLInfoInteger(MQL_VISUAL_MODE);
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
   bool              m_known;
   bool              m_allowUnknown;
   bool              m_onlySelected;
   bool              m_netting;
   bool              m_core;
   bool              m_allMarkets;
   bool              m_brake;
   bool              m_allowNetting;
   double            m_riskFactor;
   double            m_floorPts;
   double            m_commPts;
   double            m_margin;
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
   double            m_lastAtr;
   double            m_lastClose;
   datetime          m_lastTime;
   int               m_lastSig;
   int               m_model;
   int               m_dayTrades;
   datetime          m_day;
   //--- out-of-sample scoreboard: signals of the last ASQML_SCORE_N bars, scored 12 bars later
   int               m_scN;
   int               m_scHit;
   double            m_scSum;

   bool              FeatureRow(const MqlRates &r[], const float &X[], const double &a100[], const int i,
                                float &f[], double &atr, int &srvHour);
   bool              Features(float &f[], double &atr, int &srvHour, datetime &t, double &close);
   bool              Predict(const int model, const float &f[], double &move);
   double            CostPrice(const double spreadPrice) const;
   int               Position(ulong &ticket, datetime &opened) const;
   bool              OtherPositionOnSymbol(void) const;
   datetime          Confirmed(const ulong ticket, const datetime opened) const;
   void              SetConfirmed(const ulong ticket, const datetime t);
   bool              ClosePos(const ulong ticket, const string why);
   bool              Open(const int dir, const double atr, const double move);
   //--- lot for a stop distance in price; 0 = no trade. EAs override it with their own risk engine.
   virtual double    Lots(const int dir, const double stopDist);

public:
                     CASQLearnML(void) : m_magic(0), m_on(false), m_ready(false), m_selected(false), m_known(false),
                                         m_allowUnknown(false), m_onlySelected(false), m_netting(false), m_core(false),
                                         m_allMarkets(false), m_brake(true), m_allowNetting(false), m_riskFactor(1.0), m_floorPts(0),
                                         m_commPts(7), m_margin(1.25), m_slAtr(5), m_riskPct(0.5), m_fixedLot(0.01),
                                         m_lastBar(0), m_lastMove(0), m_lastCost(0), m_lastAtr(0), m_lastClose(0),
                                         m_lastTime(0), m_lastSig(0), m_model(-1), m_dayTrades(0), m_day(0), m_scN(0),
                                         m_scHit(0), m_scSum(0) {}
   bool              Init(const string sym, const ulong magic, const bool enabled, const double commissionPts,
                          const double floorPts, const bool onlySelected, const double safetySlAtr,
                          const int slippagePts, const string comment, const double riskPct = 0.5, const double fixedLot = 0.01);
   void              Deinit(void);
   //--- every tick. Exits always run when exitsAllowed; entries and extensions only when allowEntries.
   void              Tick(const bool allowEntries, const string block, const bool exitsAllowed = true);
   //--- out-of-sample check of the last ASQML_SCORE_N bars, shown by the panel
   void              Score(void);
   bool              HasOpen(void) const { ulong t; datetime o; return Position(t, o) != 0; }
   int               Direction(void) const { ulong t; datetime o; return Position(t, o); }
   int               HeldBars(void) const;
   void              CloseAll(void);
   bool              Ready(void)          const { return m_ready; }
   bool              Enabled(void)        const { return m_ready && m_on; }
   void              SetEnabled(const bool on)  { m_on = on; }
   void              SetAllowUnknown(const bool on) { m_allowUnknown = on; }
   void              SetAllMarkets(const bool on)   { m_allMarkets = on; }
   void              SetBrake(const bool on)        { m_brake = on; }
   void              SetAllowNetting(const bool on) { m_allowNetting = on; }
   void              SetRiskFactor(const double f)  { m_riskFactor = MathMax(0.05, MathMin(3.0, f)); }
   bool              CoreMarket(void)     const { return m_core; }
   bool              AllMarkets(void)     const { return m_allMarkets; }
   bool              BrakeOn(void)        const { return m_brake; }
   double            RiskFactor(void)     const { return m_riskFactor; }
   bool              KnownMarket(void)    const { return m_known; }
   string            Symbol(void)         const { return m_sym; }
   ulong             Magic(void)          const { return m_magic; }
   bool              SelectedMarket(void) const { return m_selected; }
   string            Status(void)         const { return m_status; }
   double            LastMove(void)       const { return m_lastMove; }
   double            LastCost(void)       const { return m_lastCost; }
   double            LastAtr(void)        const { return m_lastAtr; }
   double            LastClose(void)      const { return m_lastClose; }
   datetime          LastTime(void)       const { return m_lastTime; }
   int               LastSignal(void)     const { return m_lastSig; }
   int               ModelIndex(void)     const { return m_model; }
   double            Margin(void)         const { return m_margin; }
   int               TradesToday(void)    const { return m_dayTrades; }
   int               ScoreN(void)         const { return m_scN; }
   int               ScoreHits(void)      const { return m_scHit; }
   double            ScoreSum(void)       const { return m_scSum; }
   string            PopEvent(void)             { string e = m_event; m_event = ""; return e; }
  };

//+------------------------------------------------------------------+
bool CASQLearnML::Init(const string sym, const ulong magic, const bool enabled, const double commissionPts,
                       const double floorPts, const bool onlySelected, const double safetySlAtr,
                       const int slippagePts, const string comment, const double riskPct, const double fixedLot)
  {
   ASQML_InitTable();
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
   m_core         = ASQML_Core(base);
   m_selected     = (m_known && (base == "EURUSD" || base == "NZDUSD" || base == "USDCAD" || base == "USDJPY"));
   m_floorPts     = (floorPts >= 0.0) ? floorPts : ASQML_FloorPts(base);
   m_margin       = ASQML_Margin(base);
   m_netting      = (AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
   m_status       = enabled ? "waiting for M5 bar" : "off";
   m_ready        = false;
   if(!SymbolSelect(sym, true))
     {
      m_status = "symbol not available";
      return false;
     }
   //--- the final model must load: it is the one live trading uses
   if(ASQML_Session(ASQML_NMODELS - 1) == INVALID_HANDLE)
     {
      m_status = "model not loaded (error " + IntegerToString(GetLastError()) + ")";
      return false;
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
   if(g_asqMlUsers <= 0)
     {
      ASQML_ReleaseAll();
      g_asqMlUsers = 0;
     }
  }

//--- the 43 features of bar i of r[] (same order and clipping as python/research/gbm.py)
bool CASQLearnML::FeatureRow(const MqlRates &r[], const float &X[], const double &a100[], const int i,
                             float &f[], double &atr, int &srvHour)
  {
   if(i < 1440)
      return false;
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

bool CASQLearnML::Features(float &f[], double &atr, int &srvHour, datetime &t, double &close)
  {
   MqlRates r[];
   const int n = CopyRates(m_sym, PERIOD_M5, 1, ASQML_WINDOW, r);
   if(n < ASQML_WINDOW)
      return false;
   float X[];
   double a100[];
   if(!ASQL_BuildFeatures(r, n, false, X, a100))
      return false;
   t = r[n - 1].time;
   close = r[n - 1].close;
   return FeatureRow(r, X, a100, n - 1, f, atr, srvHour);
  }

//--- expected move over the next 12 bars, in ATR: model output x the calibration slope of that model
bool CASQLearnML::Predict(const int model, const float &f[], double &move)
  {
   const long h = ASQML_Session(model);
   if(h == INVALID_HANDLE)
      return false;
   matrixf x(1, ASQML_NF), y(1, 1);
   for(int j = 0; j < ASQML_NF; j++)
      x[0][j] = f[j];
   if(!OnnxRun(h, ONNX_NO_CONVERSION, x, y))
      return false;
   move = (double)y[0][0] * g_asqMlSlope[model];
   return true;
  }

double CASQLearnML::CostPrice(const double spreadPrice) const
  {
   const double pt = SymbolInfoDouble(m_sym, SYMBOL_POINT);
   return MathMax(m_floorPts * pt, spreadPrice + m_commPts * pt);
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

bool CASQLearnML::OtherPositionOnSymbol(void) const
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      const ulong t = PositionGetTicket(i);
      if(t != 0 && PositionGetString(POSITION_SYMBOL) == m_sym && (ulong)PositionGetInteger(POSITION_MAGIC) != m_magic)
         return true;
     }
   return false;
  }

//--- time of the last confirming signal of a position (a global variable: survives a restart)
datetime CASQLearnML::Confirmed(const ulong ticket, const datetime opened) const
  {
   const string gv = "ASQML_" + IntegerToString((long)ticket);
   if(GlobalVariableCheck(gv))
      return (datetime)(long)GlobalVariableGet(gv);
   return opened;
  }

void CASQLearnML::SetConfirmed(const ulong ticket, const datetime t)
  {
   GlobalVariableSet("ASQML_" + IntegerToString((long)ticket), (double)(long)t);
  }

int CASQLearnML::HeldBars(void) const
  {
   ulong t;
   datetime o;
   if(Position(t, o) == 0)
      return -1;
   return iBarShift(m_sym, PERIOD_M5, Confirmed(t, o));
  }

bool CASQLearnML::ClosePos(const ulong ticket, const string why)
  {
   if(!m_trade.PositionClose(ticket))
      return false;
   GlobalVariableDel("ASQML_" + IntegerToString((long)ticket));
   m_event = "ML engine " + m_sym + ": position closed (" + why + ")";
   return true;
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

bool CASQLearnML::Open(const int dir, const double atr, const double move)
  {
   if(m_netting && OtherPositionOnSymbol())
     {
      m_status = "netting: symbol busy";
      return false;
     }
   const int digits = (int)SymbolInfoInteger(m_sym, SYMBOL_DIGITS);
   const double pt = SymbolInfoDouble(m_sym, SYMBOL_POINT);
   const double px = (dir > 0) ? SymbolInfoDouble(m_sym, SYMBOL_ASK) : SymbolInfoDouble(m_sym, SYMBOL_BID);
   const double minD = (double)(SymbolInfoInteger(m_sym, SYMBOL_TRADE_STOPS_LEVEL) + 5) * pt;
   const double stopDist = MathMax(m_slAtr * atr, minD);
   const double sl = NormalizeDouble(px - dir * stopDist, digits);
   m_why = "";
   double lots = Lots(dir, stopDist);
   const double f = m_riskFactor * (m_brake ? ASQML_BrakeFactor() : 1.0);
   if(lots > 0.0 && f != 1.0)
     {
      const double mn = SymbolInfoDouble(m_sym, SYMBOL_VOLUME_MIN), st = SymbolInfoDouble(m_sym, SYMBOL_VOLUME_STEP);
      lots = (st > 0.0) ? MathFloor(lots * f / st + 1e-9) * st : lots * f;
      lots = NormalizeDouble(MathMax(mn, lots), 8);
     }
   if(lots <= 0.0)
     {
      m_status = "no lot: " + (m_why != "" ? m_why : "0");
      return false;
     }
   const bool ok = (dir > 0) ? m_trade.Buy(lots, m_sym, 0.0, sl, 0.0, m_comment)
                             : m_trade.Sell(lots, m_sym, 0.0, sl, 0.0, m_comment);
   if(!ok)
     {
      m_status = StringFormat("order refused (%u)", m_trade.ResultRetcode());
      return false;
     }
   m_dayTrades++;
   m_status = StringFormat("%s %.2f lot opened", dir > 0 ? "LONG" : "SHORT", lots);
   m_event  = StringFormat("ML engine %s: %s %.2f lot (expected %+.2f ATR in 1 hour)", m_sym,
                           dir > 0 ? "BUY" : "SELL", lots, move);
   return true;
  }

void CASQLearnML::CloseAll(void)
  {
   ulong t;
   datetime o;
   if(m_ready && Position(t, o) != 0)
      ClosePos(t, "close all");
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
   ulong ticket;
   datetime opened;
   int pos = Position(ticket, opened);
   const int held = (pos != 0) ? iBarShift(m_sym, PERIOD_M5, Confirmed(ticket, opened)) : -1;
   //--- 1. the signal of the last closed bar (entries and extensions only when allowed)
   int sig = 0;
   double atr = 0.0, move = 0.0;
   string why = "";
   if(!m_on)
      why = "off";
   else if(!allowEntries)
      why = "paused: " + block;
   else if(!m_known && !m_allowUnknown)
      why = "not a learned market";
   else if(m_onlySelected && !m_selected)
      why = "not a walk-forward market";
   else if(m_known && !m_core && !m_allMarkets)
      why = "off: not a core market";
   else if(m_netting && !m_allowNetting)
      why = "off: netting account";
   else
     {
      float f[];
      int srvHour;
      datetime t;
      double close;
      if(!Features(f, atr, srvHour, t, close))
        {
         if(pos != 0 && held >= ASQML_H)
            ClosePos(ticket, "1 hour without confirmation");
         m_status = "loading M5 history";
         return;                                       // retried on the next tick
        }
      m_model = ASQML_ModelFor(t);
      if(m_model < 0)
         why = "no model before " + ASQML_Date(g_asqMlCut[0]);
      else
        {
         if(!Predict(m_model, f, move))
           {
            m_status = "model error " + IntegerToString(GetLastError());
            return;
           }
         const double cost = CostPrice(SymbolInfoDouble(m_sym, SYMBOL_ASK) - SymbolInfoDouble(m_sym, SYMBOL_BID));
         m_lastMove = move;
         m_lastCost = m_margin * cost / atr;
         m_lastAtr = atr;
         m_lastClose = close;
         m_lastTime = t;
         if(srvHour == 23 || srvHour == 0 || srvHour == 1)
            why = "rollover: no decision";
         else if(MathAbs(move) * atr > m_margin * cost)
            sig = (move > 0.0) ? 1 : -1;
         else
            why = StringFormat("no edge %+.2f < %.2f", move, m_lastCost);
         m_lastSig = sig;
        }
     }
   m_lastBar = bar;
   //--- 2. the open position: extend, reverse or exit
   if(pos != 0)
     {
      if(sig == pos)
        {
         SetConfirmed(ticket, bar);
         m_status = StringFormat("%s confirmed +%d bars", pos > 0 ? "LONG" : "SHORT", ASQML_H);
         return;
        }
      if(sig == -pos || held >= ASQML_H)
        {
         if(!ClosePos(ticket, sig == -pos ? "the model reversed" : "1 hour without confirmation"))
           {
            m_lastBar = 0;                             // retried on the next tick
            return;
           }
         pos = 0;
        }
      else
        {
         m_status = StringFormat("%s, bar %d of %d", pos > 0 ? "LONG" : "SHORT", held, ASQML_H);
         return;
        }
     }
   //--- 3. entry
   if(sig != 0)
      Open(sig, atr, move);
   else
      m_status = why;
  }

//--- signals of the last ASQML_SCORE_N bars, each with the model valid at its bar, scored on the move of
//--- the 12 bars that followed: always out-of-sample (no bar is scored by a model trained on it)
void CASQLearnML::Score(void)
  {
   if(!m_ready || (!m_known && !m_allowUnknown) || (m_known && !m_core && !m_allMarkets))
      return;
   const int need = ASQML_WINDOW + ASQML_SCORE_N + ASQML_H;
   MqlRates r[];
   const int n = CopyRates(m_sym, PERIOD_M5, 1, need, r);
   if(n < need)
      return;
   float X[];
   double a100[];
   if(!ASQL_BuildFeatures(r, n, false, X, a100))
      return;
   const double pt = SymbolInfoDouble(m_sym, SYMBOL_POINT);
   int cnt = 0, hit = 0;
   double sum = 0.0;
   for(int i = n - ASQML_H - ASQML_SCORE_N; i < n - ASQML_H; i++)
     {
      float f[];
      double atr;
      int hr;
      if(!FeatureRow(r, X, a100, i, f, atr, hr) || hr == 23 || hr == 0 || hr == 1)
         continue;
      const int k = ASQML_ModelFor(r[i].time);
      double move;
      if(k < 0 || !Predict(k, f, move))
         continue;
      if(MathAbs(move) * atr <= m_margin * CostPrice(r[i].spread * pt))
         continue;
      const int dir = (move > 0.0) ? 1 : -1;
      const double real = dir * (r[i + ASQML_H].close - r[i].close) / atr;
      cnt++;
      sum += real;
      if(real > 0.0)
         hit++;
     }
   m_scN = cnt;
   m_scHit = hit;
   m_scSum = sum;
  }

//+------------------------------------------------------------------+
//| Machine Learning panel and chart visuals                         |
//+------------------------------------------------------------------+
enum ENUM_ASQML_CORNER
  {
   ASQML_BOTTOM_RIGHT = 0,   // Bottom right
   ASQML_TOP_RIGHT    = 1,   // Top right
   ASQML_BOTTOM_LEFT  = 2,   // Bottom left
   ASQML_TOP_LEFT     = 3    // Top left
  };

#define ASQML_W        372
#define ASQML_ROW      18
#define ASQML_BG       C'14,18,27'
#define ASQML_BORDER   C'0,150,200'
#define ASQML_TXT      C'205,214,228'
#define ASQML_DIM      C'120,132,150'
#define ASQML_CYAN     C'0,200,255'
#define ASQML_GREEN    C'0,205,125'
#define ASQML_RED      C'240,85,95'
#define ASQML_AMBER    C'255,185,40'

class CASQLearnPanel
  {
private:
   string            m_pfx;
   CASQLearnML      *m_e[];
   int               m_n;
   bool              m_show;
   bool              m_min;
   bool              m_chart;
   ENUM_ASQML_CORNER m_corner;
   int               m_dx, m_dy;
   int               m_x, m_y, m_h;
   uint              m_lastDraw;
   datetime          m_lastBar;
   long              m_scoreHour;
   int               m_pulse;
   color             m_acc, m_hdr, m_brd, m_bg;

   void              Rect(const string name, const int x, const int y, const int w, const int h, const color bg, const color bd);
   void              Text(const string name, const int x, const int y, const string txt, const color c,
                          const int size = 8, const string font = "Segoe UI");
   void              Button(const string name, const int x, const int y, const int w, const string txt, const bool on);
   bool              Pressed(const string name);
   void              Layout(void);
   void              DrawChart(void);
   void              ClearBody(void);

public:
                     CASQLearnPanel(void) : m_n(0), m_show(true), m_min(false), m_chart(true), m_corner(ASQML_BOTTOM_RIGHT),
                                            m_dx(10), m_dy(30), m_x(0), m_y(0), m_h(0), m_lastDraw(0), m_lastBar(0),
                                            m_scoreHour(0), m_pulse(0), m_acc(ASQML_CYAN), m_hdr(C'0,58,82'),
                                            m_brd(ASQML_BORDER), m_bg(ASQML_BG) {}
   //--- colours of the EA: accent, header band, frame, background
   void              SetTheme(const color acc, const color hdr, const color brd, const color bg)
                       { m_acc = acc; m_hdr = hdr; m_brd = brd; m_bg = bg; }
   void              Init(const string pfx, const bool show, const ENUM_ASQML_CORNER corner, const int dx, const int dy);
   void              Add(CASQLearnML *e);
   //--- from OnTick and OnTimer: draws (throttled) and reads the buttons (live and visual tester alike)
   void              Update(const bool force = false);
   void              Deinit(void);
  };

void CASQLearnPanel::Init(const string pfx, const bool show, const ENUM_ASQML_CORNER corner, const int dx, const int dy)
  {
   m_pfx = pfx;
   m_show = show && ASQML_Drawing();
   m_corner = corner;
   m_dx = dx;
   m_dy = dy;
   m_n = 0;
   ArrayResize(m_e, 0);
  }

void CASQLearnPanel::Add(CASQLearnML *e)
  {
   if(e == NULL || !e.Ready())
      return;
   ArrayResize(m_e, m_n + 1);
   m_e[m_n++] = e;
  }

void CASQLearnPanel::Rect(const string name, const int x, const int y, const int w, const int h, const color bg, const color bd)
  {
   const string o = m_pfx + name;
   if(ObjectFind(0, o) < 0)
     {
      ObjectCreate(0, o, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, o, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, o, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, o, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, o, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, o, OBJPROP_ZORDER, 10);
     }
   ObjectSetInteger(0, o, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, o, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, o, OBJPROP_XSIZE, MathMax(1, w));
   ObjectSetInteger(0, o, OBJPROP_YSIZE, MathMax(1, h));
   ObjectSetInteger(0, o, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, o, OBJPROP_COLOR, bd);
  }

void CASQLearnPanel::Text(const string name, const int x, const int y, const string txt, const color c,
                          const int size, const string font)
  {
   const string o = m_pfx + name;
   if(ObjectFind(0, o) < 0)
     {
      ObjectCreate(0, o, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, o, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, o, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
      ObjectSetInteger(0, o, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, o, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, o, OBJPROP_ZORDER, 11);
     }
   ObjectSetInteger(0, o, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, o, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, o, OBJPROP_TEXT, txt);
   ObjectSetString(0, o, OBJPROP_FONT, font);
   ObjectSetInteger(0, o, OBJPROP_FONTSIZE, size);
   ObjectSetInteger(0, o, OBJPROP_COLOR, c);
  }

void CASQLearnPanel::Button(const string name, const int x, const int y, const int w, const string txt, const bool on)
  {
   const string o = m_pfx + name;
   if(ObjectFind(0, o) < 0)
     {
      ObjectCreate(0, o, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, o, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, o, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, o, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, o, OBJPROP_ZORDER, 12);
      ObjectSetInteger(0, o, OBJPROP_STATE, false);
      ObjectSetString(0, o, OBJPROP_FONT, "Segoe UI Semibold");
      ObjectSetInteger(0, o, OBJPROP_FONTSIZE, 7);
     }
   ObjectSetInteger(0, o, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, o, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, o, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, o, OBJPROP_YSIZE, 16);
   ObjectSetString(0, o, OBJPROP_TEXT, txt);
   ObjectSetInteger(0, o, OBJPROP_BGCOLOR, on ? m_brd : C'45,48,56');
   ObjectSetInteger(0, o, OBJPROP_BORDER_COLOR, on ? m_acc : C'80,84,96');
   ObjectSetInteger(0, o, OBJPROP_COLOR, on ? clrWhite : ASQML_TXT);
  }

//--- a click leaves a button pressed: read it, then release it
bool CASQLearnPanel::Pressed(const string name)
  {
   const string o = m_pfx + name;
   if(ObjectFind(0, o) < 0 || !ObjectGetInteger(0, o, OBJPROP_STATE))
      return false;
   ObjectSetInteger(0, o, OBJPROP_STATE, false);
   return true;
  }

void CASQLearnPanel::Layout(void)
  {
   const int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   const int ch = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   m_h = m_min ? 26 : 62 + m_n * ASQML_ROW + 40;
   const bool right = (m_corner == ASQML_BOTTOM_RIGHT || m_corner == ASQML_TOP_RIGHT);
   const bool bottom = (m_corner == ASQML_BOTTOM_RIGHT || m_corner == ASQML_BOTTOM_LEFT);
   m_x = right ? MathMax(0, cw - ASQML_W - m_dx) : m_dx;
   m_y = bottom ? MathMax(0, ch - m_h - m_dy) : m_dy;
  }

void CASQLearnPanel::ClearBody(void)
  {
   ObjectsDeleteAll(0, m_pfx + "r");
   ObjectsDeleteAll(0, m_pfx + "f");
   ObjectsDeleteAll(0, m_pfx + "m");
   ObjectDelete(0, m_pfx + "bScore");
  }

void CASQLearnPanel::Update(const bool force)
  {
   if(!m_show || m_n == 0)
      return;
   //--- buttons first: a click acts at once
   bool redraw = force;
   if(Pressed("bOn"))
     {
      bool anyOn = false;
      for(int i = 0; i < m_n; i++)
         if(m_e[i].Enabled())
            anyOn = true;
      for(int i = 0; i < m_n; i++)
         m_e[i].SetEnabled(!anyOn);
      Print("ASQ Learn: ML engine ", anyOn ? "OFF from the panel (open ML positions still exit after their hold)" : "ON from the panel");
      redraw = true;
     }
   if(Pressed("bView"))
     {
      m_chart = !m_chart;
      if(!m_chart)
         ObjectsDeleteAll(0, m_pfx + "c");
      redraw = true;
     }
   if(Pressed("bMin"))
     {
      m_min = !m_min;
      ClearBody();
      redraw = true;
     }
   const bool rescore = Pressed("bScore");
   const datetime bar = iTime(_Symbol, PERIOD_M5, 0);
   if(bar != m_lastBar)
     {
      m_lastBar = bar;
      m_pulse = 3;
      redraw = true;
     }
   const uint now = GetTickCount();
   if(!redraw && !rescore && now - m_lastDraw < 1000)
      return;
   m_lastDraw = now;
   //--- the out-of-sample check: at start, once an hour, and on SCORE
   const long hour = (long)bar / 3600;
   if(rescore || hour != m_scoreHour)
     {
      m_scoreHour = hour;
      for(int i = 0; i < m_n; i++)
         m_e[i].Score();
     }
   Layout();
   const int x = m_x, y = m_y;
   bool anyOn = false;
   for(int i = 0; i < m_n; i++)
      if(m_e[i].Enabled())
         anyOn = true;
   if(m_pulse > 0)
      m_pulse--;
   Rect("bg", x, y, ASQML_W, m_h, m_bg, m_brd);
   Rect("hd", x + 1, y + 1, ASQML_W - 2, 24, m_hdr, m_hdr);
   Text("dot", x + 7, y + 5, "l", m_pulse > 0 ? m_acc : m_brd, 10, "Wingdings");
   Text("ttl", x + 22, y + 5, "ASQ LEARN  |  MACHINE LEARNING " + ASQML_VERSION, clrWhite, 9, "Segoe UI Semibold");
   Button("bOn", x + ASQML_W - 132, y + 4, 48, anyOn ? "ML ON" : "ML OFF", anyOn);
   Button("bView", x + ASQML_W - 80, y + 4, 44, "VIEW", m_chart);
   Button("bMin", x + ASQML_W - 32, y + 4, 26, m_min ? "+" : "-", false);
   if(m_min)
     {
      ChartRedraw(0);
      return;
     }
   //--- the model in use (all engines share the set; the newest one used by a decision)
   int k = -1;
   for(int i = 0; i < m_n; i++)
      k = MathMax(k, m_e[i].ModelIndex());
   if(k < 0)
      k = ASQML_ModelFor(TimeCurrent());
   const bool brk = m_e[0].BrakeOn();
   const bool braking = brk && ASQML_BrakeFactor() < 1.0;
   Text("m1", x + 8, y + 30, "Model D  |  400 trees  |  43 features  |  walk-forward  |  " +
        (m_e[0].AllMarkets() ? "8 markets" : "5 core markets") + "  |  brake " + (brk ? (braking ? "ACTIVE: risk 50%" : "ready") : "off"),
        braking ? ASQML_AMBER : ASQML_DIM, 7);
   if(k >= 0)
      Text("m2", x + 8, y + 44, "Model in use trained up to " + ASQML_Date(g_asqMlCut[k] - 86400) +
           "  >>  every bar after it is unseen data", m_acc, 7);
   else
      Text("m2", x + 8, y + 44, "No model trained before this date: the ML engine waits for " + ASQML_Date(g_asqMlCut[0]),
           ASQML_AMBER, 7);
   //--- one row per engine: symbol, signal, expected move, edge gauge, state
   int sumN = 0, sumH = 0;
   double sumR = 0.0;
   for(int i = 0; i < m_n; i++)
     {
      CASQLearnML *e = m_e[i];
      const int ry = y + 62 + i * ASQML_ROW;
      const string id = "r" + IntegerToString(i);
      const double mv = e.LastMove(), th = e.LastCost();
      const int dir = e.Direction();
      const color mc = (mv > 0) ? ASQML_GREEN : (mv < 0 ? ASQML_RED : ASQML_DIM);
      Text(id + "s", x + 8, ry, e.Symbol(), e.Enabled() ? ASQML_TXT : ASQML_DIM, 8, "Segoe UI Semibold");
      if(mv != 0.0)
         Text(id + "a", x + 74, ry, mv > 0 ? "p" : "q", mc, 8, "Wingdings 3");
      else
         Text(id + "a", x + 74, ry, "-", mc, 8);
      Text(id + "v", x + 88, ry, StringFormat("%+.2f ATR", mv), mc, 8);
      //--- gauge: expected move against the entry threshold (white tick at the middle)
      const int gx = x + 150, gw = 80;
      Rect(id + "g0", gx, ry + 4, gw, 8, C'32,38,50', C'32,38,50');
      const double ratio = (th > 0.0) ? MathMin(2.0, MathAbs(mv) / th) : 0.0;
      const color gc = (ratio >= 1.0) ? mc : C'70,82,100';
      Rect(id + "g1", gx, ry + 4, (int)(gw * ratio / 2.0), 8, gc, gc);
      Rect(id + "g2", gx + gw / 2, ry + 2, 1, 12, clrWhite, clrWhite);
      string st = (dir != 0) ? ((dir > 0 ? "LONG  " : "SHORT  ") + IntegerToString(MathMax(0, e.HeldBars())) + "/12 bars")
                             : e.Status();
      if(StringLen(st) > 26)
         st = StringSubstr(st, 0, 25) + ".";
      Text(id + "t", x + 238, ry, st, dir != 0 ? (dir > 0 ? ASQML_GREEN : ASQML_RED) : ASQML_DIM, 7);
      sumN += e.ScoreN();
      sumH += e.ScoreHits();
      sumR += e.ScoreSum();
     }
   const int fy = y + 62 + m_n * ASQML_ROW + 4;
   Rect("f0", x + 8, fy - 2, ASQML_W - 16, 1, C'40,48,64', C'40,48,64');
   if(sumN > 0)
      Text("f1", x + 8, fy + 2, StringFormat("Out-of-sample check, last %d bars: %d signals, direction right %.0f%%, %+.2f ATR each",
                                             ASQML_SCORE_N, sumN, 100.0 * sumH / sumN, sumR / sumN),
           sumR > 0 ? ASQML_GREEN : ASQML_AMBER, 7);
   else
      Text("f1", x + 8, fy + 2, "Out-of-sample check: no signal in the last " + IntegerToString(ASQML_SCORE_N) + " bars", ASQML_DIM, 7);
   Text("f2", x + 8, fy + 18, StringFormat("1 h hold, extended if confirmed  |  stop 5 ATR  |  risk x%.2f", m_e[0].RiskFactor()), ASQML_DIM, 7);
   Button("bScore", x + ASQML_W - 58, fy + 16, 50, "SCORE", false);
   if(m_chart)
      DrawChart();
   ChartRedraw(0);
  }

//--- on the chart: the expected path of the next hour against the no-trade zone, and the end of the
//--- training of the model in use (a dotted vertical line)
void CASQLearnPanel::DrawChart(void)
  {
   CASQLearnML *e = NULL;
   for(int i = 0; i < m_n; i++)
      if(m_e[i].Symbol() == _Symbol)
         e = m_e[i];
   if(e == NULL || e.LastAtr() <= 0.0)
      return;
   const datetime t0 = e.LastTime() + 300, t1 = t0 + ASQML_H * 300;
   const double c0 = e.LastClose(), a = e.LastAtr();
   const double zone = e.LastCost() * a, mv = e.LastMove() * a;
   const color mc = (mv > 0) ? ASQML_GREEN : ASQML_RED;
   const color lc = (MathAbs(mv) > zone) ? mc : ASQML_DIM;
   string o = m_pfx + "cz";
   if(ObjectFind(0, o) < 0)
     {
      ObjectCreate(0, o, OBJ_RECTANGLE, 0, t0, c0 + zone, t1, c0 - zone);
      ObjectSetInteger(0, o, OBJPROP_FILL, true);
      ObjectSetInteger(0, o, OBJPROP_BACK, true);
      ObjectSetInteger(0, o, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, o, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, o, OBJPROP_COLOR, C'38,44,58');
      ObjectSetString(0, o, OBJPROP_TOOLTIP, "ML no-trade zone: the expected move must leave it to trade");
     }
   ObjectMove(0, o, 0, t0, c0 + zone);
   ObjectMove(0, o, 1, t1, c0 - zone);
   o = m_pfx + "cp";
   if(ObjectFind(0, o) < 0)
     {
      ObjectCreate(0, o, OBJ_TREND, 0, t0, c0, t1, c0 + mv);
      ObjectSetInteger(0, o, OBJPROP_RAY_RIGHT, false);
      ObjectSetInteger(0, o, OBJPROP_WIDTH, 2);
      ObjectSetInteger(0, o, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, o, OBJPROP_HIDDEN, true);
     }
   ObjectMove(0, o, 0, t0, c0);
   ObjectMove(0, o, 1, t1, c0 + mv);
   ObjectSetInteger(0, o, OBJPROP_COLOR, lc);
   ObjectSetString(0, o, OBJPROP_TOOLTIP, StringFormat("ML expected move over the next hour: %+.2f ATR", e.LastMove()));
   o = m_pfx + "ct";
   if(ObjectFind(0, o) < 0)
     {
      ObjectCreate(0, o, OBJ_TEXT, 0, t1, c0 + mv);
      ObjectSetInteger(0, o, OBJPROP_ANCHOR, ANCHOR_LEFT);
      ObjectSetInteger(0, o, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, o, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, o, OBJPROP_FONTSIZE, 8);
     }
   ObjectMove(0, o, 0, t1, c0 + mv);
   ObjectSetString(0, o, OBJPROP_TEXT, StringFormat(" ML %+.2f ATR / 1h", e.LastMove()));
   ObjectSetInteger(0, o, OBJPROP_COLOR, lc);
   const int k = e.ModelIndex();
   if(k >= 0)
     {
      o = m_pfx + "cv";
      if(ObjectFind(0, o) < 0)
        {
         ObjectCreate(0, o, OBJ_VLINE, 0, g_asqMlCut[k], 0);
         ObjectSetInteger(0, o, OBJPROP_STYLE, STYLE_DOT);
         ObjectSetInteger(0, o, OBJPROP_COLOR, m_acc);
         ObjectSetInteger(0, o, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, o, OBJPROP_HIDDEN, true);
         ObjectSetInteger(0, o, OBJPROP_BACK, true);
        }
      ObjectMove(0, o, 0, g_asqMlCut[k], 0);
      ObjectSetString(0, o, OBJPROP_TEXT, "ML model trained up to here - unseen data on the right");
      ObjectSetString(0, o, OBJPROP_TOOLTIP, "End of the training of the ML model in use: every bar on the right is unseen data");
     }
  }

void CASQLearnPanel::Deinit(void)
  {
   ObjectsDeleteAll(0, m_pfx);
   m_n = 0;
   ArrayResize(m_e, 0);
   ChartRedraw(0);
  }

#endif
//+------------------------------------------------------------------+
