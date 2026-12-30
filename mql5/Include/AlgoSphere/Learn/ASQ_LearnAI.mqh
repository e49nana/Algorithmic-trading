//+------------------------------------------------------------------+
//|                                              ASQ_LearnAI.mqh     |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  AI engine and AI panel shared by the AlgoSphere Quant EAs     |
//|  (Pro, Prime, AnaCristina, Quant Valencia Gold). ASQ AI v6 (4 h) |
//|  in AnaCristina and Valencia; v5 (1 h, ASQAI_MODEL_1H) in Pro    |
//|  and Prime, where the AI confirms the gold engines (CO-PILOT).   |
//|                                                                  |
//|  Model: rung D (gradient boosting, 63 leaves, 400 trees, 43      |
//|  causal features), learned on the M5 history of 8 markets        |
//|  (XAUUSD XAGUSD EURUSD GBPUSD USDJPY USDCHF USDCAD NZDUSD) to    |
//|  forecast the move of the next 4 hours, embedded as ONNX.        |
//|                                                                  |
//|  Walk-forward by construction: the EA carries one model per      |
//|  2-year block since 2007, each trained only on the years before  |
//|  it, and the final model trained up to 30 Nov 2026. On every bar |
//|  it uses the newest model whose training ended before that bar.  |
//|  A Strategy Tester run therefore trades each year with a model   |
//|  that never saw it, and live trading uses the final model. Same  |
//|  code in the tester and live: no tester-only behaviour.          |
//|                                                                  |
//|  Rules (python/research/ai7.py, chosen on 2009-2018, tested on   |
//|  2019-2026):                                                      |
//|  - each new M5 bar: 43 features of the last closed bar;           |
//|  - expected move over 48 bars = model output x calibration slope |
//|    of that model (past-only), in ATR(100) of M5;                  |
//|  - entry when |expected move| x ATR > margin x cost, cost =      |
//|    spread + commission, never below the floor of the market,     |
//|    margin per market (1.25 to 2.0);                               |
//|  - exit after 48 bars, pushed 48 bars further by each new signal |
//|    in the same direction; a signal in the other direction closes |
//|    and reverses;                                                  |
//|  - no decision from 23:00 to 01:59 server time (rollover), nor   |
//|    when the 4 hours would run past the Friday close;             |
//|  - safety stop 10 x ATR; one position per symbol, own magic;     |
//|  - no entry outside the 8 learned markets unless allowed;        |
//|  - default market set: EURUSD USDJPY GBPUSD USDCHF XAUUSD (the   |
//|    other 3 learned markets on request);                          |
//|  - drawdown brake: risk halved while the balance is more than 6% |
//|    under its peak since start; EA risk factor (0.5 on gold-only  |
//|    EAs); off on netting accounts unless allowed.                 |
//|  8 markets, one account, 0.5 % risk per trade, 2015-2026:         |
//|  +1175 % with the spread only (Strategy Tester), +70 % with 7    |
//|  points of commission. Test 2019-2026 with commission: -38 %.    |
//|  Past results do not guarantee future results.                   |
//+------------------------------------------------------------------+
#ifndef ASQ_LEARN_AI_MQH
#define ASQ_LEARN_AI_MQH

#include <Trade/Trade.mqh>
#include <AlgoSphere/Learn/ASQ_Learn.mqh>
#include <AlgoSphere/Learn/ASQ_EntryGate.mqh>
#include <AlgoSphere/ASQ_ServerClock.mqh>

//--- two model sets: the 1-hour model (v5, Pro and Prime: #define ASQAI_MODEL_1H before the include)
//--- and the 4-hour model (v6, AnaCristina and Valencia). Same 43 features for both.
#ifdef ASQAI_MODEL_1H
#resource "\\Include\\AlgoSphere\\Learn\\ASQ_Learn4_D.onnx" as uchar g_asqAiOnnxBuf[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2007.onnx" as uchar g_asqAiWf2007[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2009.onnx" as uchar g_asqAiWf2009[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2011.onnx" as uchar g_asqAiWf2011[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2013.onnx" as uchar g_asqAiWf2013[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2015.onnx" as uchar g_asqAiWf2015[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2017.onnx" as uchar g_asqAiWf2017[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2019.onnx" as uchar g_asqAiWf2019[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2021.onnx" as uchar g_asqAiWf2021[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2023.onnx" as uchar g_asqAiWf2023[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_LearnWF_2025.onnx" as uchar g_asqAiWf2025[]
#else
#resource "\\Include\\AlgoSphere\\Learn\\ASQ_AI_Final.onnx" as uchar g_asqAiOnnxBuf[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_AI_WF_2007.onnx" as uchar g_asqAiWf2007[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_AI_WF_2009.onnx" as uchar g_asqAiWf2009[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_AI_WF_2011.onnx" as uchar g_asqAiWf2011[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_AI_WF_2013.onnx" as uchar g_asqAiWf2013[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_AI_WF_2015.onnx" as uchar g_asqAiWf2015[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_AI_WF_2017.onnx" as uchar g_asqAiWf2017[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_AI_WF_2019.onnx" as uchar g_asqAiWf2019[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_AI_WF_2021.onnx" as uchar g_asqAiWf2021[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_AI_WF_2023.onnx" as uchar g_asqAiWf2023[]
#resource "\\Include\\AlgoSphere\\Learn\\Models\\ASQ_AI_WF_2025.onnx" as uchar g_asqAiWf2025[]
#endif

#define ASQAI_NF        43
#define ASQAI_WINDOW    4000
#define ASQAI_SCORE_N   300
#ifdef ASQAI_MODEL_1H
#define ASQAI_H         12                // bars of M5: 1 hour
#define ASQAI_HOLD_TXT  "1 hour"
#define ASQAI_HOLD_TAG  "1h"
#define ASQAI_STOP_ATR  5.0               // safety stop in ATR(100) of M5
#define ASQAI_VERSION   "v5"
#define ASQAI_MODEL     "ASQ AI v5 (model D, 1-hour horizon, M5, 8 markets, 2001 - 30 Nov 2026, walk-forward set since 2007)"
#define ASQAI_LABEL     "AI engine  v5  (1 h)"
#else
#define ASQAI_H         48                // bars of M5: 4 hours
#define ASQAI_HOLD_TXT  "4 hours"
#define ASQAI_HOLD_TAG  "4h"
#define ASQAI_STOP_ATR  10.0              // safety stop in ATR(100) of M5: 5 x sqrt(48 / 12)
#define ASQAI_VERSION   "v6"
#define ASQAI_MODEL     "ASQ AI v6 (model D, 4-hour horizon, M5, 8 markets, 2001 - 30 Nov 2026, walk-forward set since 2007)"
#define ASQAI_LABEL     "AI engine  v6  (4 h)"
#endif

//--- the walk-forward set (v5: python/research/gbm5_models.py, v6: ai7_models.py): start of the period each model may trade,
//--- i.e. the day after the end of its training, and its past-only calibration slope. The last one is
//--- the final model (trained up to 30 Nov 2026), used live.
#define ASQAI_NMODELS   11
datetime g_asqAiCut[ASQAI_NMODELS]   = {D'2007.01.01', D'2009.01.01', D'2011.01.01', D'2013.01.01', D'2015.01.01', D'2017.01.01', D'2019.01.01', D'2021.01.01', D'2023.01.01', D'2025.01.01', D'2026.12.01'};
#ifdef ASQAI_MODEL_1H
double   g_asqAiSlope[ASQAI_NMODELS] = {0.416354, 0.464722, 0.450199, 0.429560, 0.408938, 0.414006, 0.421155, 0.413933, 0.400933, 0.382707, 0.377595};
#else
double   g_asqAiSlope[ASQAI_NMODELS] = {0.412550, 0.530193, 0.497348, 0.452683, 0.409676, 0.413109, 0.409433, 0.384740, 0.360700, 0.343319, 0.348278};
#endif

long ASQAI_CreateSession(const int k)
  {
   switch(k)
     {
      case 0: return OnnxCreateFromBuffer(g_asqAiWf2007, ONNX_DEFAULT);
      case 1: return OnnxCreateFromBuffer(g_asqAiWf2009, ONNX_DEFAULT);
      case 2: return OnnxCreateFromBuffer(g_asqAiWf2011, ONNX_DEFAULT);
      case 3: return OnnxCreateFromBuffer(g_asqAiWf2013, ONNX_DEFAULT);
      case 4: return OnnxCreateFromBuffer(g_asqAiWf2015, ONNX_DEFAULT);
      case 5: return OnnxCreateFromBuffer(g_asqAiWf2017, ONNX_DEFAULT);
      case 6: return OnnxCreateFromBuffer(g_asqAiWf2019, ONNX_DEFAULT);
      case 7: return OnnxCreateFromBuffer(g_asqAiWf2021, ONNX_DEFAULT);
      case 8: return OnnxCreateFromBuffer(g_asqAiWf2023, ONNX_DEFAULT);
      case 9: return OnnxCreateFromBuffer(g_asqAiWf2025, ONNX_DEFAULT);
      case 10: return OnnxCreateFromBuffer(g_asqAiOnnxBuf, ONNX_DEFAULT);
     }
   return INVALID_HANDLE;
  }

//--- one ONNX session per model, created when first needed, shared by every engine
long g_asqAiSess[ASQAI_NMODELS];
int  g_asqAiUsers = 0;
bool g_asqAiInit  = false;

void ASQAI_InitTable(void)
  {
   if(g_asqAiInit)
      return;
   for(int k = 0; k < ASQAI_NMODELS; k++)
      g_asqAiSess[k] = INVALID_HANDLE;
   g_asqAiInit = true;
  }

//--- index of the newest model trained before t (-1: none)
int ASQAI_ModelFor(const datetime t)
  {
   int best = -1;
   for(int k = 0; k < ASQAI_NMODELS; k++)
      if(g_asqAiCut[k] <= t)
         best = k;
   return best;
  }

long ASQAI_Session(const int k)
  {
   ASQAI_InitTable();
   if(k < 0 || k >= ASQAI_NMODELS)
      return INVALID_HANDLE;
   if(g_asqAiSess[k] != INVALID_HANDLE)
      return g_asqAiSess[k];
   long h = ASQAI_CreateSession(k);
   if(h == INVALID_HANDLE)
      return INVALID_HANDLE;
   const ulong inShape[]  = {1, ASQAI_NF};
   const ulong outShape[] = {1, 1};
   if(!OnnxSetInputShape(h, 0, inShape) || !OnnxSetOutputShape(h, 0, outShape))
     {
      OnnxRelease(h);
      return INVALID_HANDLE;
     }
   g_asqAiSess[k] = h;
   return h;
  }

void ASQAI_ReleaseAll(void)
  {
   if(!g_asqAiInit)
      return;
   for(int k = 0; k < ASQAI_NMODELS; k++)
      if(g_asqAiSess[k] != INVALID_HANDLE)
        {
         OnnxRelease(g_asqAiSess[k]);
         g_asqAiSess[k] = INVALID_HANDLE;
        }
  }

//--- market of a broker symbol (suffixes and GOLD / SILVER names)
string ASQAI_Base(const string sym)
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
double ASQAI_FloorPts(const string base)
  {
   if(base == "XAUUSD") return 25;
   if(base == "XAGUSD") return 30;
   if(base == "EURUSD") return 10;
   if(base == "GBPUSD") return 13;
   if(base == "USDJPY") return 12;
   if(base == "USDCHF") return 13;
   return 15;
  }

//--- entry margin of each market, chosen on 2009-2018 (v5: gbm5_choice.json, v6: ai7_choice.json)
double ASQAI_Margin(const string base)
  {
#ifdef ASQAI_MODEL_1H
   if(base == "XAUUSD" || base == "XAGUSD" || base == "NZDUSD")
      return 1.0;
   return 1.25;
#else
   if(base == "XAUUSD" || base == "XAGUSD")
      return 1.5;
   if(base == "USDCHF" || base == "USDCAD" || base == "NZDUSD")
      return 2.0;
   return 1.25;
#endif
  }

//--- default market set: the 5 markets with the smoothest curve (chosen after 2019-2026: hindsight, disclosed)
bool ASQAI_Core(const string base)
  {
   return (base == "EURUSD" || base == "USDJPY" || base == "GBPUSD" || base == "USDCHF" || base == "XAUUSD");
  }

//--- drawdown brake: the balance peak since start, shared by every engine of the EA
double g_asqAiPeak = 0.0;
#define ASQAI_BRAKE_DD   0.06
double ASQAI_BrakeFactor(void)
  {
   const double b = AccountInfoDouble(ACCOUNT_BALANCE);
   if(b > g_asqAiPeak)
      g_asqAiPeak = b;
   return (g_asqAiPeak > 0.0 && b < g_asqAiPeak * (1.0 - ASQAI_BRAKE_DD)) ? 0.5 : 1.0;
  }

string ASQAI_Date(const datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   const string mon[] = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
   return IntegerToString(d.day) + " " + mon[d.mon - 1] + " " + IntegerToString(d.year);
  }

datetime ASQAI_NthSunday(const int y, const int m, const int nth)
  {
   MqlDateTime d;
   ZeroMemory(d);
   d.year = y; d.mon = m; d.day = 1;
   datetime t = StructToTime(d);
   TimeToStruct(t, d);
   d.day = 1 + (7 - d.day_of_week) % 7 + 7 * (nth - 1);
   return StructToTime(d);
  }

datetime ASQAI_LastSunday(const int y, const int m)
  {
   MqlDateTime d;
   ZeroMemory(d);
   d.year = y + (m == 12 ? 1 : 0); d.mon = (m % 12) + 1; d.day = 1;
   const datetime t = StructToTime(d) - 86400;
   TimeToStruct(t, d);
   return t - d.day_of_week * 86400;
  }

//--- server minus GMT in hours. Live: terminal clock. Tester: build 20261207b, the convention of the broker
//--- found from the weekend closes of the history (ASQ_ServerClock.mqh). On MetaQuotes: GMT+2, GMT+3 with the
//--- European summer dates (the model was trained with the US dates, one hour off about four weeks a year;
//--- the live terminal always gave the true offset, so the tester now matches live trading).
int ASQAI_ServerOffsetH(const datetime server)
  {
   if(!MQLInfoInteger(MQL_TESTER))
      return (int)MathRound((double)(TimeTradeServer() - TimeGMT()) / 3600.0);
   return AsqClkTesterOffsetMin(server) / 60;
  }

//--- panel and chart drawings: live and visual tester only (a plain backtest or an optimisation stays fast)
bool ASQAI_Drawing(void)
  {
   if(MQLInfoInteger(MQL_OPTIMIZATION) || MQLInfoInteger(MQL_FRAME_MODE))
      return false;
   return !MQLInfoInteger(MQL_TESTER) || MQLInfoInteger(MQL_VISUAL_MODE);
  }

//--- role of the AI engine (ASQ UI v2 "AI ROLE" selector)
//---   ENGINE   : trades on its own (as before), the other engines are not filtered
//---   CO-PILOT : no trade of its own; an entry of another engine passes only if the forecast agrees
//---   BOTH     : trades on its own and filters the other engines
enum ENUM_ASQAI_ROLE
  {
   ASQAI_ROLE_ENGINE  = 0,   // ENGINE: AI trades alone, other engines unfiltered
   ASQAI_ROLE_COPILOT = 1,   // CO-PILOT: AI confirms the other engines, no AI trade
   ASQAI_ROLE_BOTH    = 2    // BOTH: AI trades alone and confirms the other engines
  };

//+------------------------------------------------------------------+
//| One AI engine on one symbol                                       |
//+------------------------------------------------------------------+
class CASQLearnAI : public CAsqEntryVoter
  {
protected:
   int               m_role;
   double            m_confirmEdge;   // a classic entry needs dir x edge >= this (research: 0.5)
   datetime          m_fcBar;         // forecast cache: bar it was computed for
   double            m_fcEdge;        // signed edge = expected move / entry threshold
   int               m_conf;          // classic entries confirmed today
   int               m_veto;          // classic entries vetoed today
   datetime          m_cvDay;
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
   //--- out-of-sample scoreboard: signals of the last ASQAI_SCORE_N bars, scored ASQAI_H bars later
   int               m_scN;
   int               m_scHit;
   double            m_scSum;
   bool              m_pvDone;        // build 20261205: reading of the last closed bar shown at start
   int               m_pvTries;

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
                     CASQLearnAI(void) : m_magic(0), m_on(false), m_ready(false), m_selected(false), m_known(false),
                                         m_allowUnknown(false), m_onlySelected(false), m_netting(false), m_core(false),
                                         m_allMarkets(false), m_brake(true), m_allowNetting(false), m_riskFactor(1.0), m_floorPts(0),
                                         m_commPts(7), m_margin(1.25), m_slAtr(5), m_riskPct(0.5), m_fixedLot(0.01),
                                         m_lastBar(0), m_lastMove(0), m_lastCost(0), m_lastAtr(0), m_lastClose(0),
                                         m_lastTime(0), m_lastSig(0), m_model(-1), m_dayTrades(0), m_day(0), m_scN(0),
                                         m_scHit(0), m_scSum(0), m_role(ASQAI_ROLE_ENGINE), m_confirmEdge(0.5), m_fcBar(0), m_fcEdge(0),
                                         m_conf(0), m_veto(0), m_cvDay(0), m_pvDone(false), m_pvTries(0) {}
   bool              Init(const string sym, const ulong magic, const bool enabled, const double commissionPts,
                          const double floorPts, const bool onlySelected, const double safetySlAtr,
                          const int slippagePts, const string comment, const double riskPct = 0.5, const double fixedLot = 0.01);
   void              Deinit(void);
   //--- every tick. Exits always run when exitsAllowed; entries and extensions only when allowEntries.
   void              Tick(const bool allowEntries, const string block, const bool exitsAllowed = true);
   //--- out-of-sample check of the last ASQAI_SCORE_N bars, shown by the panel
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
   //--- AI ROLE and the entry gate of the other engines
   void              SetRole(const int role)     { m_role = MathMax(0, MathMin(2, role)); }
   int               Role(void)           const { return m_role; }
   void              SetConfirmEdge(const double e) { m_confirmEdge = MathMax(0.0, e); }
   double            ConfirmEdge(void)    const { return m_confirmEdge; }
   int               ConfirmedToday(void) const { return m_conf; }
   int               VetoedToday(void)    const { return m_veto; }
   double            ForecastEdgeCached(void) const { return m_fcEdge; }
   bool              ForecastEdge(double &edge);
   //--- build 20261205: the forecast of the last closed bar for the panel and the chart, no trade
   //--- (at start, on a closed market or before the first tick); the first tick still decides as usual
   void              Preview(void);
   virtual bool      Vote(const string sym, const int dir, string &why);
  };

string ASQAI_RoleName(const int role)
  {
   return (role == ASQAI_ROLE_COPILOT) ? "CO-PILOT" : ((role == ASQAI_ROLE_BOTH) ? "BOTH" : "ENGINE");
  }

//+------------------------------------------------------------------+
bool CASQLearnAI::Init(const string sym, const ulong magic, const bool enabled, const double commissionPts,
                       const double floorPts, const bool onlySelected, const double safetySlAtr,
                       const int slippagePts, const string comment, const double riskPct, const double fixedLot)
  {
   ASQAI_InitTable();
   m_sym          = sym;
   m_magic        = magic;
   m_on           = enabled;
   m_commPts      = MathMax(0.0, commissionPts);
   m_onlySelected = onlySelected;
   m_slAtr        = (safetySlAtr > 0.0) ? safetySlAtr : ASQAI_STOP_ATR;
   m_riskPct      = riskPct;
   m_fixedLot     = fixedLot;
   m_comment      = comment;
   m_lastBar      = 0;
   m_pvDone       = false;
   m_pvTries      = 0;
   const string base = ASQAI_Base(sym);
   m_known        = (base != "");
   m_core         = ASQAI_Core(base);
   m_selected     = (m_known && (base == "EURUSD" || base == "NZDUSD" || base == "USDCAD" || base == "USDJPY"));
   m_floorPts     = (floorPts >= 0.0) ? floorPts : ASQAI_FloorPts(base);
   m_margin       = ASQAI_Margin(base);
   m_netting      = (AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING);
   m_status       = enabled ? "waiting for M5 bar" : "off";
   m_ready        = false;
   if(!SymbolSelect(sym, true))
     {
      m_status = "symbol not available";
      return false;
     }
   //--- the final model must load: it is the one live trading uses
   if(ASQAI_Session(ASQAI_NMODELS - 1) == INVALID_HANDLE)
     {
      m_status = "model not loaded (error " + IntegerToString(GetLastError()) + ")";
      return false;
     }
   g_asqAiUsers++;
   m_trade.SetExpertMagicNumber(magic);
   m_trade.SetDeviationInPoints(slippagePts);
   m_trade.SetTypeFillingBySymbol(sym);
   m_trade.LogLevel(LOG_LEVEL_ERRORS);
   m_ready = true;
   AsqVoterAdd(GetPointer(this));
   return true;
  }

void CASQLearnAI::Deinit(void)
  {
   if(!m_ready)
      return;
   AsqVoterRemove(GetPointer(this));
   m_ready = false;
   g_asqAiUsers--;
   if(g_asqAiUsers <= 0)
     {
      ASQAI_ReleaseAll();
      g_asqAiUsers = 0;
     }
  }

//--- the 43 features of bar i of r[] (same order and clipping as python/research/gbm.py)
bool CASQLearnAI::FeatureRow(const MqlRates &r[], const float &X[], const double &a100[], const int i,
                             float &f[], double &atr, int &srvHour)
  {
   if(i < 1440)
      return false;
   atr = a100[i];
   if(atr <= 0.0)
      return false;
   const double pt = SymbolInfoDouble(m_sym, SYMBOL_POINT);
   ArrayResize(f, ASQAI_NF);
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
   const long g = (long)r[i].time - (long)ASQAI_ServerOffsetH(r[i].time) * 3600;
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
   return (k == ASQAI_NF);
  }

bool CASQLearnAI::Features(float &f[], double &atr, int &srvHour, datetime &t, double &close)
  {
   MqlRates r[];
   const int n = CopyRates(m_sym, PERIOD_M5, 1, ASQAI_WINDOW, r);
   if(n < ASQAI_WINDOW)
      return false;
   float X[];
   double a100[];
   if(!ASQL_BuildFeatures(r, n, false, X, a100))
      return false;
   t = r[n - 1].time;
   close = r[n - 1].close;
   return FeatureRow(r, X, a100, n - 1, f, atr, srvHour);
  }

//--- expected move over the next 48 bars, in ATR: model output x the calibration slope of that model
bool CASQLearnAI::Predict(const int model, const float &f[], double &move)
  {
   const long h = ASQAI_Session(model);
   if(h == INVALID_HANDLE)
      return false;
   matrixf x(1, ASQAI_NF), y(1, 1);
   for(int j = 0; j < ASQAI_NF; j++)
      x[0][j] = f[j];
   if(!OnnxRun(h, ONNX_NO_CONVERSION, x, y))
      return false;
   move = (double)y[0][0] * g_asqAiSlope[model];
   return true;
  }

double CASQLearnAI::CostPrice(const double spreadPrice) const
  {
   const double pt = SymbolInfoDouble(m_sym, SYMBOL_POINT);
   return MathMax(m_floorPts * pt, spreadPrice + m_commPts * pt);
  }

int CASQLearnAI::Position(ulong &ticket, datetime &opened) const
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

bool CASQLearnAI::OtherPositionOnSymbol(void) const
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
datetime CASQLearnAI::Confirmed(const ulong ticket, const datetime opened) const
  {
   const string gv = "ASQAI_" + IntegerToString((long)ticket);
   if(GlobalVariableCheck(gv))
      return (datetime)(long)GlobalVariableGet(gv);
   //--- a position opened before the AI rename keeps its exit time (older builds wrote "ASQML_<ticket>")
   const string old = "ASQML_" + IntegerToString((long)ticket);
   if(GlobalVariableCheck(old))
      return (datetime)(long)GlobalVariableGet(old);
   return opened;
  }

void CASQLearnAI::SetConfirmed(const ulong ticket, const datetime t)
  {
   GlobalVariableSet("ASQAI_" + IntegerToString((long)ticket), (double)(long)t);
  }

int CASQLearnAI::HeldBars(void) const
  {
   ulong t;
   datetime o;
   if(Position(t, o) == 0)
      return -1;
   return iBarShift(m_sym, PERIOD_M5, Confirmed(t, o));
  }

//--- build 20261207: no request while Algo Trading is off (the server answers 10027 to each one),
//--- and an order counts only when the server executed it (a sent request can still be refused)
bool ASQAI_TradeAllowed(void)
  {
   if(MQLInfoInteger(MQL_TESTER)) return true;
   return TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) != 0 && MQLInfoInteger(MQL_TRADE_ALLOWED) != 0;
  }
bool ASQAI_Done(const uint rc)
  {
   return rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_DONE_PARTIAL || rc == TRADE_RETCODE_PLACED;
  }

bool CASQLearnAI::ClosePos(const ulong ticket, const string why)
  {
   if(!ASQAI_TradeAllowed())
      return false;
   if(!m_trade.PositionClose(ticket) || !ASQAI_Done(m_trade.ResultRetcode()))
      return false;
   GlobalVariableDel("ASQAI_" + IntegerToString((long)ticket));
   GlobalVariableDel("ASQML_" + IntegerToString((long)ticket));
   m_event = "AI engine " + m_sym + ": position closed (" + why + ")";
   return true;
  }

//--- default sizing: risk % of the balance lost at the safety stop, or a fixed lot.
//--- No trade when the broker minimum lot would risk more than twice the target.
double CASQLearnAI::Lots(const int dir, const double stopDist)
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

bool CASQLearnAI::Open(const int dir, const double atr, const double move)
  {
   if(!ASQAI_TradeAllowed())
     {
      m_status = "ALGO OFF: no order";
      return false;
     }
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
   const double f = m_riskFactor * (m_brake ? ASQAI_BrakeFactor() : 1.0);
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
   const bool ok = ((dir > 0) ? m_trade.Buy(lots, m_sym, 0.0, sl, 0.0, m_comment)
                              : m_trade.Sell(lots, m_sym, 0.0, sl, 0.0, m_comment)) && ASQAI_Done(m_trade.ResultRetcode());
   if(!ok)
     {
      m_status = StringFormat("order refused (%u)", m_trade.ResultRetcode());
      return false;
     }
   m_dayTrades++;
   m_status = StringFormat("%s %.2f lot opened", dir > 0 ? "LONG" : "SHORT", lots);
   m_event  = StringFormat("AI engine %s: %s %.2f lot (expected %+.2f ATR in " ASQAI_HOLD_TXT ")", m_sym,
                           dir > 0 ? "BUY" : "SELL", lots, move);
   return true;
  }

void CASQLearnAI::CloseAll(void)
  {
   ulong t;
   datetime o;
   if(m_ready && Position(t, o) != 0)
      ClosePos(t, "close all");
  }

//+------------------------------------------------------------------+
void CASQLearnAI::Tick(const bool allowEntries, const string block, const bool exitsAllowed)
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
         if(pos != 0 && held >= ASQAI_H)
            ClosePos(ticket, ASQAI_HOLD_TXT " without confirmation");
         m_status = "loading M5 history";
         return;                                       // retried on the next tick
        }
      m_model = ASQAI_ModelFor(t);
      if(m_model < 0)
         why = "no model before " + ASQAI_Date(g_asqAiCut[0]);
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
         m_fcEdge = (m_lastCost > 0.0) ? move / m_lastCost : 0.0;
         m_fcBar = bar;
         m_lastAtr = atr;
         m_lastClose = close;
         m_lastTime = t;
         MqlDateTime st;
         TimeToStruct(t, st);
         if(srvHour == 23 || srvHour == 0 || srvHour == 1)
            why = "rollover: no decision";
         else if(st.day_of_week == 5 && st.hour * 60 + st.min + 5 * (ASQAI_H + 1) > 23 * 60 + 55)
            why = "Friday close within " ASQAI_HOLD_TXT ": no decision";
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
         m_status = StringFormat("%s confirmed +%d bars", pos > 0 ? "LONG" : "SHORT", ASQAI_H);
         return;
        }
      if(sig == -pos || held >= ASQAI_H)
        {
         if(!ClosePos(ticket, sig == -pos ? "the model reversed" : ASQAI_HOLD_TXT " without confirmation"))
           {
            if(ASQAI_TradeAllowed()) m_lastBar = 0;    // retried on the next tick
            else m_status = "ALGO OFF: the exit waits";  // build 20261207: retried on the next bar, not on every tick
            return;
           }
         pos = 0;
        }
      else
        {
         m_status = StringFormat("%s, bar %d of %d", pos > 0 ? "LONG" : "SHORT", held, ASQAI_H);
         return;
        }
     }
   //--- 3. entry (CO-PILOT: no AI trade of its own, the forecast only confirms the other engines)
   if(sig != 0 && m_role == ASQAI_ROLE_COPILOT)
      m_status = StringFormat("co-pilot: %s %+.2f", sig > 0 ? "LONG" : "SHORT", m_fcEdge);
   else if(sig != 0)
      Open(sig, atr, move);
   else
      m_status = why;
  }

//--- the forecast of the last closed M5 bar as a signed edge (expected move / entry threshold);
//--- computed on demand once per bar, so the gate works whatever the order of the engines in OnTick
bool CASQLearnAI::ForecastEdge(double &edge)
  {
   edge = 0.0;
   if(!m_ready || !m_on) return false;
   if(!m_known && !m_allowUnknown) return false;
   if(m_onlySelected && !m_selected) return false;
   if(m_known && !m_core && !m_allMarkets) return false;
   const datetime bar = iTime(m_sym, PERIOD_M5, 0);
   if(bar == 0) return false;
   if(m_fcBar != bar)
     {
      float f[];
      int srvHour;
      datetime t;
      double close, atr, move;
      if(!Features(f, atr, srvHour, t, close)) return false;
      const int k = ASQAI_ModelFor(t);
      if(k < 0 || !Predict(k, f, move)) return false;
      const double cost = CostPrice(SymbolInfoDouble(m_sym, SYMBOL_ASK) - SymbolInfoDouble(m_sym, SYMBOL_BID));
      const double thr = (atr > 0.0) ? m_margin * cost / atr : 0.0;
      m_fcEdge = (thr > 0.0) ? move / thr : 0.0;
      m_fcBar = bar;
     }
   edge = m_fcEdge;
   return true;
  }

//--- the gate of the other engines: in CO-PILOT or BOTH, an entry passes only if the forecast agrees
//--- (dir x edge >= m_confirmEdge). No forecast (symbol not covered, history loading): no veto.
bool CASQLearnAI::Vote(const string sym, const int dir, string &why)
  {
   if(sym != m_sym || m_role == ASQAI_ROLE_ENGINE) return true;
   //--- build 20261205b: the AI engine is off on a netting account, so it vetoes nothing there either.
   //--- Its forecast still blocked the other engines: the Market validator (netting accounts) saw no trade.
   if(m_netting && !m_allowNetting) return true;
   const datetime day = iTime(m_sym, PERIOD_D1, 0);
   if(day != m_cvDay) { m_cvDay = day; m_conf = 0; m_veto = 0; }
   double edge;
   if(!ForecastEdge(edge)) return true;
   if(dir * edge >= m_confirmEdge) { m_conf++; return true; }
   m_veto++;
   why = StringFormat("AI veto: forecast %+.2f < %.2f", dir * edge, m_confirmEdge);
   return false;
  }

//--- build 20261205: a market is live when it ticked in the last 30 minutes (server clock). The session
//--- table is not used: some servers declare sessions on Saturday and Sunday.
bool ASQAI_MarketLive(const string sym)
  {
   MqlTick tk;
   if(!SymbolInfoTick(sym, tk) || tk.time == 0)
      return false;
   return (TimeTradeServer() - (datetime)tk.time < 1800);
  }

void CASQLearnAI::Preview(void)
  {
   if(m_pvDone)
      return;
   if(!m_ready || m_lastBar != 0 || m_lastAtr > 0.0)
     {
      m_pvDone = true;
      return;
     }
   string why = "";
   if(!m_on)
      why = "off";
   else if(!m_known && !m_allowUnknown)
      why = "not a learned market";
   else if(m_onlySelected && !m_selected)
      why = "not a walk-forward market";
   else if(m_known && !m_core && !m_allMarkets)
      why = "off: not a core market";
   else if(m_netting && !m_allowNetting)
      why = "off: netting account";
   if(why != "")
     {
      m_status = why;
      m_pvDone = true;
      return;
     }
   float f[];
   int srvHour;
   datetime t;
   double close, atr, move;
   if(!Features(f, atr, srvHour, t, close))
     {
      m_status = "loading M5 history";
      if(++m_pvTries >= 40)
         m_pvDone = true;
      return;
     }
   m_pvDone = true;
   const int k = ASQAI_ModelFor(t);
   if(k < 0)
     {
      m_status = "no model before " + ASQAI_Date(g_asqAiCut[0]);
      return;
     }
   if(!Predict(k, f, move))
     {
      m_status = "model error " + IntegerToString(GetLastError());
      return;
     }
   //--- a closed market keeps its last (often wide) spread: the spread of the last closed bar instead
   double spread = SymbolInfoDouble(m_sym, SYMBOL_ASK) - SymbolInfoDouble(m_sym, SYMBOL_BID);
   const bool live = ASQAI_MarketLive(m_sym);
   if(!live)
     {
      const long sp = iSpread(m_sym, PERIOD_M5, 1);
      if(sp > 0)
         spread = sp * SymbolInfoDouble(m_sym, SYMBOL_POINT);
     }
   const double cost = CostPrice(spread);
   m_model     = k;
   m_lastMove  = move;
   m_lastCost  = (atr > 0.0) ? m_margin * cost / atr : 0.0;
   m_fcEdge    = (m_lastCost > 0.0) ? move / m_lastCost : 0.0;
   m_fcBar     = iTime(m_sym, PERIOD_M5, 0);
   m_lastAtr   = atr;
   m_lastClose = close;
   m_lastTime  = t;
   const string lead = live ? "last bar" : "closed";
   if(atr > 0.0 && MathAbs(move) * atr > m_margin * cost)
      m_status = StringFormat("%s: %s %+.2f", lead, move > 0.0 ? "LONG" : "SHORT", move);
   else
      m_status = StringFormat("%s: no edge %+.2f", lead, move);
  }

//--- signals of the last ASQAI_SCORE_N bars, each with the model valid at its bar, scored on the move of
//--- the ASQAI_H bars that followed: always out-of-sample (no bar is scored by a model trained on it)
void CASQLearnAI::Score(void)
  {
   if(!m_ready || (!m_known && !m_allowUnknown) || (m_known && !m_core && !m_allMarkets))
      return;
   const int need = ASQAI_WINDOW + ASQAI_SCORE_N + ASQAI_H;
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
   for(int i = n - ASQAI_H - ASQAI_SCORE_N; i < n - ASQAI_H; i++)
     {
      float f[];
      double atr;
      int hr;
      if(!FeatureRow(r, X, a100, i, f, atr, hr) || hr == 23 || hr == 0 || hr == 1)
         continue;
      const int k = ASQAI_ModelFor(r[i].time);
      double move;
      if(k < 0 || !Predict(k, f, move))
         continue;
      if(MathAbs(move) * atr <= m_margin * CostPrice(r[i].spread * pt))
         continue;
      const int dir = (move > 0.0) ? 1 : -1;
      const double real = dir * (r[i + ASQAI_H].close - r[i].close) / atr;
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
//| AI panel and chart visuals                         |
//+------------------------------------------------------------------+
enum ENUM_ASQAI_CORNER
  {
   ASQAI_BOTTOM_RIGHT = 0,   // Bottom right
   ASQAI_TOP_RIGHT    = 1,   // Top right
   ASQAI_BOTTOM_LEFT  = 2,   // Bottom left
   ASQAI_TOP_LEFT     = 3    // Top left
  };

#define ASQAI_W        372
#define ASQAI_ROW      18
#define ASQAI_BG       C'14,18,27'
#define ASQAI_BORDER   C'0,150,200'
#define ASQAI_TXT      C'205,214,228'
#define ASQAI_DIM      C'120,132,150'
#define ASQAI_CYAN     C'0,200,255'
#define ASQAI_GREEN    C'0,205,125'
#define ASQAI_RED      C'240,85,95'
#define ASQAI_AMBER    C'255,185,40'

//--- build 20261205: animation helpers of the panel (colours as signed channels)
color ASQAI_Mix(const color a, const color b, const double t)
  {
   const double k = MathMax(0.0, MathMin(1.0, t));
   const int ar = (int)(a & 0xFF), ag = (int)((a >> 8) & 0xFF), ab = (int)((a >> 16) & 0xFF);
   const int br = (int)(b & 0xFF), bg = (int)((b >> 8) & 0xFF), bb = (int)((b >> 16) & 0xFF);
   return (color)((int)MathRound(ar + (br - ar) * k) | ((int)MathRound(ag + (bg - ag) * k) << 8) | ((int)MathRound(ab + (bb - ab) * k) << 16));
  }

class CASQLearnPanel
  {
private:
   string            m_pfx;
   CASQLearnAI      *m_e[];
   int               m_n;
   bool              m_show;
   bool              m_min;
   bool              m_chart;
   ENUM_ASQAI_CORNER m_corner;
   int               m_dx, m_dy;
   int               m_x, m_y, m_h;
   uint              m_lastDraw;
   datetime          m_lastBar;
   long              m_scoreHour;
   int               m_pulse;
   color             m_acc, m_hdr, m_brd, m_bg;
   int               m_tagX, m_tagY;
   bool              m_setBtn, m_setReq;   // build 20261205: optional SETTINGS button of the EA
   bool              m_anim;               // build 20261205: animated gauges, 4 frames a second
   uint              m_animBoot;
   double            AnimT(void) const { return (GetTickCount() - m_animBoot) / 1000.0; }
   double            AnimEase(const double t0, const double dur) const { double x = MathMax(0.0, MathMin(1.0, (AnimT() - t0) / dur)); return 1.0 - MathPow(1.0 - x, 3); }
   double            AnimPhase(const double period, const double off) const { return MathMod(AnimT() / period + off + 1000.0, 1.0); }

   void              Rect(const string name, const int x, const int y, const int w, const int h, const color bg, const color bd);
   void              Text(const string name, const int x, const int y, const string txt, const color c,
                          const int size = 8, const string font = "Segoe UI");
   void              Button(const string name, const int x, const int y, const int w, const string txt, const bool on);
   bool              Pressed(const string name);
   void              Layout(void);
   void              DrawChart(void);
   void              ClearBody(void);

public:
                     CASQLearnPanel(void) : m_n(0), m_show(true), m_min(false), m_chart(true), m_corner(ASQAI_BOTTOM_RIGHT),
                                            m_dx(10), m_dy(30), m_x(0), m_y(0), m_h(0), m_lastDraw(0), m_lastBar(0),
                                            m_scoreHour(0), m_pulse(0), m_acc(ASQAI_CYAN), m_hdr(C'0,58,82'),
                                            m_brd(ASQAI_BORDER), m_bg(ASQAI_BG), m_tagX(12), m_tagY(26), m_setBtn(false), m_setReq(false), m_anim(false), m_animBoot(0) {}
   //--- colours of the EA: accent, header band, frame, background
   void              SetTheme(const color acc, const color hdr, const color brd, const color bg)
                       { m_acc = acc; m_hdr = hdr; m_brd = brd; m_bg = bg; }
   //--- position of the "model trained up to" tag (pixels from the bottom left corner)
   void              SetTagPos(const int x, const int y) { m_tagX = x; m_tagY = y; }
   //--- build 20261205: a SETTINGS button that the EA reads (its own settings panel)
   void              ShowSettingsButton(const bool on) { m_setBtn = on; }
   bool              SettingsRequested(void) { const bool r = m_setReq; m_setReq = false; return r; }
   void              SetAnimated(const bool on) { m_anim = on; m_animBoot = GetTickCount(); }
   //--- ASQ UI v2: where the panel sits (pixels; m_h is 0 before the first layout)
   int               PanelHeight(void) const { return m_h; }
   int               PanelTop(void) const { return m_y; }
   bool              PanelShown(void) const { return m_show && m_n > 0; }
   void              Init(const string pfx, const bool show, const ENUM_ASQAI_CORNER corner, const int dx, const int dy);
   void              Add(CASQLearnAI *e);
   //--- from OnTick and OnTimer: draws (throttled) and reads the buttons (live and visual tester alike)
   void              Update(const bool force = false);
   //--- build 20261208e: the panel made again on top of lines and labels made after it (the chart marks stay)
   void              Raise(void);
   void              Deinit(void);
  };

void CASQLearnPanel::Init(const string pfx, const bool show, const ENUM_ASQAI_CORNER corner, const int dx, const int dy)
  {
   m_pfx = pfx;
   m_show = show && ASQAI_Drawing();
   m_corner = corner;
   m_dx = dx;
   m_dy = dy;
   m_n = 0;
   ArrayResize(m_e, 0);
  }

void CASQLearnPanel::Add(CASQLearnAI *e)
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
   ObjectSetInteger(0, o, OBJPROP_COLOR, on ? clrWhite : ASQAI_TXT);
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
   m_h = m_min ? 26 : 62 + m_n * ASQAI_ROW + 40;
   const bool right = (m_corner == ASQAI_BOTTOM_RIGHT || m_corner == ASQAI_TOP_RIGHT);
   const bool bottom = (m_corner == ASQAI_BOTTOM_RIGHT || m_corner == ASQAI_BOTTOM_LEFT);
   m_x = right ? MathMax(0, cw - ASQAI_W - m_dx) : m_dx;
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
      Print("ASQ Learn: AI engine ", anyOn ? "OFF from the panel (open AI positions still exit after their hold)" : "ON from the panel");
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
   if(m_setBtn && Pressed("bSet"))
      m_setReq = true;
   //--- build 20261205: until the first decision, the reading of the last closed bar
   for(int i = 0; i < m_n; i++)
      if(m_e[i].LastAtr() <= 0.0)
        {
         const string st0 = m_e[i].Status();
         m_e[i].Preview();
         if(m_e[i].Status() != st0)
            redraw = true;
        }
   const datetime bar = iTime(_Symbol, PERIOD_M5, 0);
   if(bar != m_lastBar)
     {
      m_lastBar = bar;
      m_pulse = 3;
      redraw = true;
     }
   const uint now = GetTickCount();
   if(!redraw && !rescore && now - m_lastDraw < (uint)(m_anim ? 240 : 1000))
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
   Rect("bg", x, y, ASQAI_W, m_h, m_bg, m_brd);
   Rect("hd", x + 1, y + 1, ASQAI_W - 2, 24, m_hdr, m_hdr);
   Text("dot", x + 7, y + 5, "l", m_pulse > 0 ? m_acc : m_brd, 10, "Wingdings");
   Text("ttl", x + 22, y + 5, "ASQ LEARN  |  AI ENGINE " + ASQAI_VERSION, clrWhite, 9, "Segoe UI Semibold");
   Button("bOn", x + ASQAI_W - 132, y + 4, 48, anyOn ? "AI ON" : "AI OFF", anyOn);
   Button("bView", x + ASQAI_W - 80, y + 4, 44, "VIEW", m_chart);
   Button("bMin", x + ASQAI_W - 32, y + 4, 26, m_min ? "+" : "-", false);
   //--- build 20261205: the M5 bar of the chart running to the next AI decision
     {
      const datetime b0 = iTime(_Symbol, PERIOD_M5, 0);
      const bool lv = ASQAI_MarketLive(_Symbol);
      const double pr = (b0 > 0 && lv) ? MathMin(1.0, MathMax(0.0, (double)(TimeTradeServer() - b0) / 300.0)) : 0.0;
      Rect("pb0", x + 1, y + 25, ASQAI_W - 2, 2, C'32,38,50', C'32,38,50');
      Rect("pb1", x + 1, y + 25, MathMax(1, (int)((ASQAI_W - 2) * pr)), 2, lv ? m_acc : C'32,38,50', lv ? m_acc : C'32,38,50');
     }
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
      k = ASQAI_ModelFor(TimeCurrent());
   const bool brk = m_e[0].BrakeOn();
   const bool braking = brk && ASQAI_BrakeFactor() < 1.0;
   //--- build 20261205: chart labels hold 63 characters at most
   Text("m1", x + 8, y + 30, "Model D  |  walk-forward  |  " +
        (m_e[0].AllMarkets() ? "8 markets" : "5 core markets") + "  |  brake " + (brk ? (braking ? "ON: risk 50%" : "ready") : "off"),
        braking ? ASQAI_AMBER : ASQAI_DIM, 7);
   if(k >= 0)
      Text("m2", x + 8, y + 44, "Model trained up to " + ASQAI_Date(g_asqAiCut[k] - 86400) +
           "  >>  every later bar is unseen", m_acc, 7);
   else
      Text("m2", x + 8, y + 44, "No model before this date: AI waits for " + ASQAI_Date(g_asqAiCut[0]),
           ASQAI_AMBER, 7);
   //--- one row per engine: symbol, signal, expected move, edge gauge, state
   int sumN = 0, sumH = 0;
   double sumR = 0.0;
   for(int i = 0; i < m_n; i++)
     {
      CASQLearnAI *e = m_e[i];
      const int ry = y + 62 + i * ASQAI_ROW;
      const string id = "r" + IntegerToString(i);
      const double mv = e.LastMove(), th = e.LastCost();
      const int dir = e.Direction();
      const color mc = (mv > 0) ? ASQAI_GREEN : (mv < 0 ? ASQAI_RED : ASQAI_DIM);
      Text(id + "s", x + 8, ry, e.Symbol(), e.Enabled() ? ASQAI_TXT : ASQAI_DIM, 8, "Segoe UI Semibold");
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
      const int fw = (int)(gw * ratio / 2.0 * (m_anim ? AnimEase(0.5 + i * 0.15, 1.0) : 1.0));
      Rect(id + "g1", gx, ry + 4, MathMax(1, fw), 8, (fw > 0) ? gc : C'32,38,50', (fw > 0) ? gc : C'32,38,50');
      color cur = clrWhite;
      if(m_anim)
        {
         //--- build 20261205: a shine on the fill; on an empty gauge, a light glides; the cursor pulses
         const double ph = AnimPhase(2.6, i * 0.2);
         int sw, sx;
         color lc;
         if(fw > 4) { sw = MathMin(fw, 12); sx = gx + (int)((fw - sw) * ph); lc = ASQAI_Mix(gc, clrWhite, 0.45); }
         else       { sw = 14; sx = gx + (int)((gw - sw) * (0.5 + 0.5 * MathSin(2.0 * M_PI * ph))); lc = ASQAI_Mix(C'32,38,50', m_acc, 0.45); }
         Rect(id + "g3", sx, ry + 4, sw, 8, lc, lc);
         cur = ASQAI_Mix(clrWhite, m_acc, 0.5 + 0.5 * MathSin(2.0 * M_PI * AnimPhase(1.4, 0.0)));
        }
      Rect(id + "g2", gx + gw / 2, ry + 2, 1, 12, cur, cur);
      string st = (dir != 0) ? ((dir > 0 ? "LONG  " : "SHORT  ") + IntegerToString(MathMax(0, e.HeldBars())) + "/12 bars")
                             : e.Status();
      if(StringLen(st) > 26)
         st = StringSubstr(st, 0, 25) + ".";
      Text(id + "t", x + 238, ry, st, dir != 0 ? (dir > 0 ? ASQAI_GREEN : ASQAI_RED) : ASQAI_DIM, 7);
      sumN += e.ScoreN();
      sumH += e.ScoreHits();
      sumR += e.ScoreSum();
     }
   const int fy = y + 62 + m_n * ASQAI_ROW + 4;
   Rect("f0", x + 8, fy - 2, ASQAI_W - 16, 1, C'40,48,64', C'40,48,64');
   if(sumN > 0)
      Text("f1", x + 8, fy + 2, StringFormat("Out-of-sample, %d bars: %d signals, %.0f%% right, %+.2f ATR each",
                                             ASQAI_SCORE_N, sumN, 100.0 * sumH / sumN, sumR / sumN),
           sumR > 0 ? ASQAI_GREEN : ASQAI_AMBER, 7);
   else
      Text("f1", x + 8, fy + 2, "Out-of-sample: no signal in the last " + IntegerToString(ASQAI_SCORE_N) + " bars", ASQAI_DIM, 7);
   int cf = 0, vt = 0;
   for(int i = 0; i < m_n; i++) { cf += m_e[i].ConfirmedToday(); vt += m_e[i].VetoedToday(); }
   const int role = m_e[0].Role();
   if(role == ASQAI_ROLE_ENGINE)
      Text("f2", x + 8, fy + 18, StringFormat("role ENGINE  |  %s hold  |  stop %.0f ATR  |  risk x%.2f", ASQAI_HOLD_TAG, ASQAI_STOP_ATR, m_e[0].RiskFactor()), ASQAI_DIM, 7);
   else
      Text("f2", x + 8, fy + 18, StringFormat("role %s  |  today %d confirmed, %d vetoed", ASQAI_RoleName(role), cf, vt),
           (role == ASQAI_ROLE_COPILOT) ? m_acc : ASQAI_DIM, 7);
   if(m_setBtn)
      Button("bSet", x + ASQAI_W - 124, fy + 16, 62, "SETTINGS", true);
   Button("bScore", x + ASQAI_W - 58, fy + 16, 50, "SCORE", false);
   if(m_chart)
      DrawChart();
   ChartRedraw(0);
  }

//--- on the chart: the expected path of the next 4 hours against the no-trade zone, and the end of the
//--- training of the model in use (a dotted vertical line)
void CASQLearnPanel::DrawChart(void)
  {
   CASQLearnAI *e = NULL;
   for(int i = 0; i < m_n; i++)
      if(m_e[i].Symbol() == _Symbol)
         e = m_e[i];
   if(e == NULL || e.LastAtr() <= 0.0)
      return;
   const datetime t0 = e.LastTime() + 300, t1 = t0 + ASQAI_H * 300;
   const double c0 = e.LastClose(), a = e.LastAtr();
   const double zone = e.LastCost() * a, mv = e.LastMove() * a;
   const color mc = (mv > 0) ? ASQAI_GREEN : ASQAI_RED;
   const color lc = (MathAbs(mv) > zone) ? mc : ASQAI_DIM;
   string o = m_pfx + "cz";
   if(ObjectFind(0, o) < 0)
     {
      ObjectCreate(0, o, OBJ_RECTANGLE, 0, t0, c0 + zone, t1, c0 - zone);
      ObjectSetInteger(0, o, OBJPROP_FILL, true);
      ObjectSetInteger(0, o, OBJPROP_BACK, true);
      ObjectSetInteger(0, o, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, o, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, o, OBJPROP_COLOR, C'38,44,58');
      ObjectSetString(0, o, OBJPROP_TOOLTIP, "AI no-trade zone: the expected move must leave it to trade");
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
   ObjectSetString(0, o, OBJPROP_TOOLTIP, StringFormat("AI expected move over the next " ASQAI_HOLD_TXT ": %+.2f ATR", e.LastMove()));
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
   ObjectSetString(0, o, OBJPROP_TEXT, StringFormat(" AI %+.2f ATR / " ASQAI_HOLD_TAG, e.LastMove()));
   ObjectSetInteger(0, o, OBJPROP_COLOR, lc);
   const int k = e.ModelIndex();
   if(k >= 0)
     {
      o = m_pfx + "cv";
      if(ObjectFind(0, o) < 0)
        {
         ObjectCreate(0, o, OBJ_VLINE, 0, g_asqAiCut[k], 0);
         ObjectSetInteger(0, o, OBJPROP_STYLE, STYLE_DOT);
         ObjectSetInteger(0, o, OBJPROP_COLOR, m_acc);
         ObjectSetInteger(0, o, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, o, OBJPROP_HIDDEN, true);
         ObjectSetInteger(0, o, OBJPROP_BACK, true);
        }
      ObjectMove(0, o, 0, g_asqAiCut[k], 0);
      ObjectSetString(0, o, OBJPROP_TEXT, "AI model trained up to here - unseen data on the right");
      ObjectSetString(0, o, OBJPROP_TOOLTIP, "End of the training of the AI model in use: every bar on the right is unseen data");
      //--- a tag at the bottom left of the chart (ASQ UI v2)
      o = m_pfx + "cl";
      if(ObjectFind(0, o) < 0)
        {
         ObjectCreate(0, o, OBJ_LABEL, 0, 0, 0);
         ObjectSetInteger(0, o, OBJPROP_CORNER, CORNER_LEFT_LOWER);
         ObjectSetInteger(0, o, OBJPROP_ANCHOR, ANCHOR_LEFT_LOWER);
         ObjectSetInteger(0, o, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, o, OBJPROP_HIDDEN, true);
         ObjectSetInteger(0, o, OBJPROP_ZORDER, 5);
         ObjectSetString(0, o, OBJPROP_FONT, "Segoe UI Semibold");
         ObjectSetInteger(0, o, OBJPROP_FONTSIZE, 7);
        }
      ObjectSetInteger(0, o, OBJPROP_XDISTANCE, m_tagX);
      ObjectSetInteger(0, o, OBJPROP_YDISTANCE, m_tagY);
      ObjectSetInteger(0, o, OBJPROP_COLOR, m_acc);
      ObjectSetString(0, o, OBJPROP_TEXT, "AI model trained up to " + ASQAI_Date(g_asqAiCut[k] - 86400) + "  -  later bars unseen");   // 63 characters at most
     }
  }

void CASQLearnPanel::Raise(void)
  {
   if(!m_show || m_n == 0)
      return;
   //--- the panel objects by name (rows r*, footers f*, model lines m*, background and buttons b*, progress p*);
   //--- the chart marks (c*) stay where they are
   ObjectsDeleteAll(0, m_pfx + "r");
   ObjectsDeleteAll(0, m_pfx + "f");
   ObjectsDeleteAll(0, m_pfx + "m");
   ObjectsDeleteAll(0, m_pfx + "b");
   ObjectsDeleteAll(0, m_pfx + "p");
   ObjectDelete(0, m_pfx + "hd");
   ObjectDelete(0, m_pfx + "dot");
   ObjectDelete(0, m_pfx + "ttl");
   Update(true);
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
