//+------------------------------------------------------------------+
//|                                              ASQ_LearnDemo.mq5   |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  Demo EA of the ASQ Learn engine, made to be watched in the      |
//|  Strategy Tester (visual mode).                                  |
//|                                                                  |
//|  Trading: the position is the engine's decision, taken at the    |
//|  open of each new bar of the learning timeframe (as in           |
//|  ASQ_LearnTrader and in the ASQ_LearnLab report). Optional       |
//|  safety stop in ATR; after a stop the EA waits until the model   |
//|  changes its mind.                                               |
//|                                                                  |
//|  Chart: panel (model, evidence, out-of-sample or not, signal,    |
//|  strength, position, trades, result), the end-of-learning line,  |
//|  one line per relearning (SELF), entry arrows and one line per   |
//|  trade (green = win, red = loss).                                |
//|                                                                  |
//|  Default: model "live" saved by ASQ_LearnLab, learned on the    |
//|  whole history: a backtest of the past is in-sample (red line). |
//|  Tag "test" (learned until 2025.12.31): 2026 is out-of-sample.  |
//+------------------------------------------------------------------+
#property copyright   "Copyright 2026, AlgoSphere Quant"
#property link        "https://www.mql5.com/en/users/robin2.0"
#property version     "1.01"
#property description "ASQ Learn Demo: watch the ASQ learning engine trade in the Strategy Tester (visual mode)."
#property description "FILE: model saved by ASQ_LearnLab. Default 'live' = learned on the whole history (backtest of the past = in-sample)."
#property description "SELF: learns inside the EA, again every N months (start the test early)."
#property description "Demo only. No edge is claimed: judge it on out-of-sample data and on a demo account."

#include <Trade/Trade.mqh>
#include <AlgoSphere/Learn/ASQ_Learn.mqh>

input group "Learning engine"
input ENUM_ASQ_LEARN_SOURCE    InpSource        = ASQ_LEARN_SOURCE_FILE;  // Model source
input ENUM_TIMEFRAMES          InpLearnTF       = PERIOD_M5;              // Learning timeframe
input string                   InpModelTag      = "live";                 // FILE: model tag (live = whole history, test = until the holdout)
input int                      InpRelearnMonths = 12;                     // SELF: learn again every N months
input int                      InpMinTrainYears = 3;                      // SELF: years before the first test year
input int                      InpMinFolds      = 2;                      // SELF: test years before trading
input ENUM_ASQ_LEARN_CRITERION InpCriterion     = ASQ_LEARN_CRIT_TSTAT;   // SELF: how a candidate is chosen
input int                      InpSpreadPts     = -1;                     // SELF: cost used to learn (points, -1 = current spread)

input group "Trading"
input double                   InpLots          = 0.01;                   // Lot size
input double                   InpSafetySlAtr   = 0.0;                    // Safety stop (x ATR 14 of the learning TF, 0 = off)
input ulong                    InpMagic         = 20261130;               // Magic number
input int                      InpSlippagePts   = 30;                     // Max slippage (points)
input bool                     InpAllowLong     = true;                   // Allow long positions
input bool                     InpAllowShort    = true;                   // Allow short positions

input group "Display"
input bool                     InpShowPanel     = true;                   // Panel
input bool                     InpShowTrades    = true;                   // Entry arrows and trade lines
input bool                     InpShowLearnLine = true;                   // End-of-learning and relearning lines

//--- "Royal Chrome" palette of the AlgoSphere 2026 charter
#define C_BG      C'9,14,34'
#define C_BORDER  C'32,92,196'
#define C_TITLE   C'214,224,244'
#define C_TEXT    C'228,236,252'
#define C_MUTED   C'160,176,214'
#define C_ACCENT  C'48,146,255'
#define C_SELL    C'255,140,60'
#define C_WIN     C'46,204,113'
#define C_LOSS    C'255,82,66'
#define C_WARN    C'255,196,37'
#define C_GAUGE   C'22,33,70'

#define PFX       "ASQLD_"
#define PANEL_W   390
#define ROW_H     18

CTrade         g_trade;
CASQLearnAgent g_agent;
ENUM_TIMEFRAMES g_tf = PERIOD_M5;
bool           g_draw = true;
double         g_scale = 1.0;
int            g_atr = INVALID_HANDLE;
datetime       g_lastTry = 0;
datetime       g_lastPanel = 0;
int            g_learnSeen = 0;
int            g_blockDir = 0;        // after a safety stop: no new trade in that direction until the model changes
string         g_cur = "";
//--- trade statistics (closed trades of this EA)
int            g_trades = 0;
int            g_wins = 0;
double         g_net = 0.0;
double         g_grossWin = 0.0;
double         g_grossLoss = 0.0;
double         g_peak = 0.0;
double         g_maxDD = 0.0;
//--- open trade
int            g_inDir = 0;
datetime       g_inTime = 0;
double         g_inPrice = 0.0;
double         g_inCost = 0.0;

//+------------------------------------------------------------------+
//| Helpers                                                          |
//+------------------------------------------------------------------+
int S(const int v) { return (int)MathRound(v * g_scale); }

string Money(const double v)
  {
   return StringFormat("%+.2f %s", v, g_cur);
  }

double NormalizeLots(const double lots)
  {
   const double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   const double mx = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   const double st = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double v = (st > 0.0) ? MathFloor(lots / st + 1e-9) * st : lots;
   v = MathMax(mn, MathMin(mx, v));
   return NormalizeDouble(v, 8);
  }

bool SelectMyPosition()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      const ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic)
         return true;
     }
   return false;
  }

int CurrentPosition()
  {
   if(!SelectMyPosition())
      return 0;
   return (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
  }

bool ClosePositions()
  {
   bool ok = true;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      const ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagic)
         if(!g_trade.PositionClose(ticket))
            ok = false;
     }
   return ok;
  }

bool Open(const int dir)
  {
   const double lots = NormalizeLots(InpLots);
   double sl = 0.0;
   if(InpSafetySlAtr > 0.0 && g_atr != INVALID_HANDLE)
     {
      double a[1];
      if(CopyBuffer(g_atr, 0, 1, 1, a) == 1 && a[0] > 0.0)
        {
         const double px   = (dir > 0) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID);
         const double minD = (double)(SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) + 5) * _Point;
         const double dist = MathMax(InpSafetySlAtr * a[0], minD);
         sl = NormalizeDouble(px - dir * dist, _Digits);
        }
     }
   if(dir > 0)
      return g_trade.Buy(lots, _Symbol, 0.0, sl, 0.0, "ASQ Learn Demo");
   return g_trade.Sell(lots, _Symbol, 0.0, sl, 0.0, "ASQ Learn Demo");
  }

//+------------------------------------------------------------------+
//| Chart objects                                                    |
//+------------------------------------------------------------------+
void Rect(const string id, const int x, const int y, const int w, const int h, const color bg, const color border)
  {
   const string n = PFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, n, OBJPROP_BACK, false);
      ObjectSetString(0, n, OBJPROP_TOOLTIP, "\n");
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, MathMax(w, 1));
   ObjectSetInteger(0, n, OBJPROP_YSIZE, MathMax(h, 1));
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, n, OBJPROP_COLOR, border);           // flat border colour
   ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, border);
  }

void Lbl(const string id, const int x, const int y, const string text, const color c,
         const int size = 9, const string font = "Segoe UI")
  {
   const string n = PFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetString(0, n, OBJPROP_TOOLTIP, "\n");
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, n, OBJPROP_TEXT, text);
   ObjectSetString(0, n, OBJPROP_FONT, font);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, size);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
  }

void Row(const int k, const string label, const string value, const color c)
  {
   const int x = S(10), y = S(30);
   Lbl("l" + IntegerToString(k), x + S(12), y + S(34) + k * S(ROW_H), label, C_MUTED);
   Lbl("v" + IntegerToString(k), x + S(112), y + S(34) + k * S(ROW_H), value, c);
  }

void VLine(const string id, const datetime t, const color c, const string text)
  {
   const string n = PFX + id;
   if(ObjectFind(0, n) < 0)
      ObjectCreate(0, n, OBJ_VLINE, 0, t, 0);
   ObjectSetInteger(0, n, OBJPROP_TIME, 0, t);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_STYLE, STYLE_DASH);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, n, OBJPROP_BACK, true);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, n, OBJPROP_TEXT, text);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, text);
  }

void DrawEntry(const int n, const int dir, const datetime t, const double price)
  {
   if(!g_draw || !InpShowTrades)
      return;
   const string name = PFX + "in" + IntegerToString(n);
   ObjectCreate(0, name, (dir > 0) ? OBJ_ARROW_BUY : OBJ_ARROW_SELL, 0, t, price);
   ObjectSetInteger(0, name, OBJPROP_COLOR, (dir > 0) ? C_ACCENT : C_SELL);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, name, OBJPROP_TOOLTIP, StringFormat("Trade #%d : %s %s @ %s", n,
                   (dir > 0) ? "achat" : "vente", TimeToString(t, TIME_DATE | TIME_MINUTES), DoubleToString(price, _Digits)));
  }

void DrawExit(const int n, const datetime tIn, const double pIn, const datetime tOut, const double pOut,
              const double pnl, const string why)
  {
   if(!g_draw || !InpShowTrades)
      return;
   const color c = (pnl > 0.0) ? C_WIN : C_LOSS;
   const int bars = MathMax(Bars(_Symbol, g_tf, tIn, tOut) - 1, 0);
   const string tip = StringFormat("Trade #%d : %s, %d bougies %s, sortie : %s", n, Money(pnl), bars,
                                   ASQL_TfName(g_tf), why);
   const string ln = PFX + "tr" + IntegerToString(n);
   ObjectCreate(0, ln, OBJ_TREND, 0, tIn, pIn, tOut, pOut);
   ObjectSetInteger(0, ln, OBJPROP_COLOR, c);
   ObjectSetInteger(0, ln, OBJPROP_STYLE, STYLE_DOT);
   ObjectSetInteger(0, ln, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, ln, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, ln, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, ln, OBJPROP_TOOLTIP, tip);
   const string ar = PFX + "out" + IntegerToString(n);
   ObjectCreate(0, ar, OBJ_ARROW, 0, tOut, pOut);
   ObjectSetInteger(0, ar, OBJPROP_ARROWCODE, 159);
   ObjectSetInteger(0, ar, OBJPROP_COLOR, c);
   ObjectSetInteger(0, ar, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, ar, OBJPROP_SELECTABLE, false);
   ObjectSetString(0, ar, OBJPROP_TOOLTIP, tip);
  }

//+------------------------------------------------------------------+
//| Panel                                                            |
//+------------------------------------------------------------------+
void Gauge(const int row, const double strength, const bool rule)
  {
   const int x = S(10) + S(112), y = S(30) + S(34) + row * S(ROW_H) + S(4);
   const int w = S(200), h = S(9);
   Rect("gbg", x, y, w, h, C_GAUGE, C_BORDER);
   const double f = MathMin(MathAbs(strength) / (rule ? 1.0 : 3.0), 1.0);
   const int half = w / 2;
   const int len = (int)MathRound(f * (half - 1));
   if(strength >= 0.0)
      Rect("gfill", x + half, y + 1, MathMax(len, 1), h - 2, (len > 0) ? C_WIN : C_GAUGE, (len > 0) ? C_WIN : C_GAUGE);
   else
      Rect("gfill", x + half - len, y + 1, MathMax(len, 1), h - 2, C_LOSS, C_LOSS);
   Rect("gmid", x + half, y - S(2), 1, h + S(4), C_TITLE, C_TITLE);
  }

void UpdatePanel()
  {
   if(!g_draw || !InpShowPanel)
      return;
   const int x = S(10), y = S(30);
   Rect("bg", x, y, S(PANEL_W), S(34) + 12 * S(ROW_H) + S(10), C_BG, C_BORDER);
   Rect("bar", x, y, S(4), S(34) + 12 * S(ROW_H) + S(10), C_ACCENT, C_ACCENT);
   Lbl("title", x + S(12), y + S(8), "ASQ LEARN  ·  DEMO", C_TITLE, 11, "Segoe UI Semibold");
   Lbl("ver", x + S(PANEL_W) - S(110), y + S(11), "moteur " + ASQ_LEARN_VERSION + " · " + ASQL_TfName(g_tf), C_MUTED, 8);

   SASQLearnModel m;
   g_agent.GetModel(m);
   const bool ready = g_agent.Ready();
   const bool isSelf = (InpSource == ASQ_LEARN_SOURCE_SELF);
   const bool rule = (m.kind == ASQ_LEARN_KIND_RULE);

   Row(0, "Source", isSelf ? StringFormat("auto-apprentissage, tous les %d mois (#%d)", InpRelearnMonths, g_agent.LearnCount())
                         : "fichier ASQ_LearnLab « " + InpModelTag + " »", C_TEXT);
   Row(1, "Modèle", ready ? g_agent.ModelName() : "pas encore appris", ready ? C_TEXT : C_WARN);
   Row(2, "Appris sur", ready ? TimeToString(m.dataStart, TIME_DATE) + "  →  " + TimeToString(m.trainedUntil, TIME_DATE) : "—", C_TEXT);
   Row(3, "Preuves", ready ? StringFormat("%d années test · %d positives · %+.1f R", m.oosYears, m.oosPositive, m.oosSumR) : "—",
       (ready && m.oosSumR > 0.0) ? C_TEXT : C_WARN);

   string seen;
   color  seenC;
   if(!ready)
     {
      seen = "en attente d'apprentissage";
      seenC = C_WARN;
     }
   else if(isSelf)
     {
      seen = "walk-forward : le modèle ne voit que le passé";
      seenC = C_WIN;
     }
   else if(TimeCurrent() < m.trainedUntil)
     {
      seen = "DANS L'ÉCHANTILLON : bougies déjà apprises";
      seenC = C_LOSS;
     }
   else
     {
      seen = "HORS ÉCHANTILLON : jamais vues par le modèle";
      seenC = C_WIN;
     }
   Row(4, "Ces données", seen, seenC);

   const int d = ready ? g_agent.Direction() : 0;
   string sig = (d > 0) ? "ACHAT" : ((d < 0) ? "VENTE" : "NEUTRE");
   if(g_blockDir != 0 && d == g_blockDir)
      sig += "  (attente après stop de sécurité)";
   Row(5, "Décision", sig, (d > 0) ? C_ACCENT : ((d < 0) ? C_SELL : C_MUTED));
   const double st = ready ? g_agent.Strength() : 0.0;
   Row(6, "Force", rule ? StringFormat("%+.0f (règle)", st) : StringFormat("%+.2f σ", st), C_TEXT);
   Gauge(7, st, rule);

   string pos = "aucune";
   color  posC = C_MUTED;
   if(SelectMyPosition())
     {
      const int    dir  = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      const double vol  = PositionGetDouble(POSITION_VOLUME);
      const double pl   = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP) + g_inCost;
      const datetime t0 = (datetime)PositionGetInteger(POSITION_TIME);
      const int bars    = MathMax(Bars(_Symbol, g_tf, t0, TimeCurrent()) - 1, 0);
      pos  = StringFormat("%s %.2f · %d bougies · %s", (dir > 0) ? "LONG" : "SHORT", vol, bars, Money(pl));
      posC = (pl >= 0.0) ? C_WIN : C_LOSS;
     }
   Row(8, "Position", pos, posC);

   const double pf = (g_grossLoss > 0.0) ? g_grossWin / g_grossLoss : 0.0;
   Row(9, "Trades", (g_trades > 0) ? StringFormat("%d · gagnants %.1f %% · PF %.2f", g_trades, 100.0 * g_wins / g_trades, pf) : "0",
       C_TEXT);
   Row(10, "Résultat", StringFormat("%s · DD max %.2f", Money(g_net), g_maxDD), (g_net >= 0.0) ? C_WIN : C_LOSS);
   string status = g_agent.Status();
   if(StringLen(status) > 62)
      status = StringSubstr(status, 0, 61) + "…";
   Row(11, "Moteur", status, C_MUTED);
   ChartRedraw(0);
  }

//+------------------------------------------------------------------+
//| Relearning lines (SELF)                                          |
//+------------------------------------------------------------------+
void CheckLearnLines()
  {
   const int n = g_agent.LearnCount();
   if(n == g_learnSeen)
      return;
   g_learnSeen = n;
   if(!g_draw || !InpShowLearnLine)
      return;
   VLine("learn" + IntegerToString(n), iTime(_Symbol, g_tf, 0), C_ACCENT,
         StringFormat("Réapprentissage #%d : %s", n, g_agent.ModelName()));
  }

//+------------------------------------------------------------------+
//| Expert events                                                    |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_tf = (InpLearnTF == PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)_Period : InpLearnTF;
   g_draw = !(MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE));
   g_scale = MathMax(1.0, TerminalInfoInteger(TERMINAL_SCREEN_DPI) / 96.0);
   g_cur = AccountInfoString(ACCOUNT_CURRENCY);

   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints(InpSlippagePts);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   if(InpSafetySlAtr > 0.0)
      g_atr = iATR(_Symbol, g_tf, 14);

   if(InpSource == ASQ_LEARN_SOURCE_FILE)
     {
      const string file = ASQL_ModelFile(_Symbol, g_tf, InpModelTag);
      if(!g_agent.InitFromFile(_Symbol, g_tf, file))
        {
         PrintFormat("ASQ Learn Demo: %s", g_agent.Status());
         PrintFormat("ASQ Learn Demo: run the script ASQ_LearnLab on %s %s first (file %s in Common\\Files).",
                     _Symbol, ASQL_TfName(g_tf), file);
         return INIT_FAILED;
        }
      SASQLearnModel m;
      g_agent.GetModel(m);
      if(MQLInfoInteger(MQL_TESTER) && m.trainedUntil > TimeCurrent())
         PrintFormat("ASQ Learn Demo: WARNING - this model learned until %s. Before that date the backtest is in-sample. "
                     "Start the test on %s or later for an honest result.",
                     TimeToString(m.trainedUntil, TIME_DATE), TimeToString(m.trainedUntil, TIME_DATE));
      PrintFormat("ASQ Learn Demo: %s | evidence: %d test years, %d positive, %+.1f R",
                  g_agent.Status(), m.oosYears, m.oosPositive, m.oosSumR);
      if(g_draw && InpShowLearnLine)
         VLine("trained", m.trainedUntil, C_WARN, "Fin de l'apprentissage : " + TimeToString(m.trainedUntil, TIME_DATE) +
               " (à droite : jamais vu par le modèle)");
     }
   else
     {
      SASQLearnSettings s;
      ASQL_DefaultSettings(s);
      s.point         = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
      s.spreadPts     = (InpSpreadPts >= 0) ? (double)InpSpreadPts : (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
      s.minTrainYears = MathMax(InpMinTrainYears, 1);
      s.minFolds      = MathMax(InpMinFolds, 1);
      s.criterion     = (int)InpCriterion;
      g_agent.InitSelfLearning(_Symbol, g_tf, s, InpRelearnMonths, 0);
      Print("ASQ Learn Demo: SELF mode - the EA learns on the history the tester gives (about one year before the "
            "start date, then more as the test runs). Start the test early.");
     }
   //--- a position of this EA already open (EA reattached): pick it up
   if(SelectMyPosition())
     {
      g_inDir   = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      g_inTime  = (datetime)PositionGetInteger(POSITION_TIME);
      g_inPrice = PositionGetDouble(POSITION_PRICE_OPEN);
     }
   UpdatePanel();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   const double pf = (g_grossLoss > 0.0) ? g_grossWin / g_grossLoss : 0.0;
   PrintFormat("ASQ Learn Demo: %d trades, %.1f %% winners, PF %.2f, result %s, max drawdown %.2f | model %s",
               g_trades, (g_trades > 0) ? 100.0 * g_wins / g_trades : 0.0, pf, Money(g_net), g_maxDD, g_agent.ModelName());
   if(g_atr != INVALID_HANDLE)
      IndicatorRelease(g_atr);
   //--- in the tester the objects stay on the chart so the test can be read after the end
   if(!MQLInfoInteger(MQL_TESTER))
     {
      ObjectsDeleteAll(0, PFX);
      ChartRedraw(0);
     }
  }

void OnTick()
  {
   const bool newBar = g_agent.Update();
   if(newBar)
      CheckLearnLines();

   int want = 0;
   if(g_agent.Ready())
     {
      want = g_agent.Direction();
      if(want > 0 && !InpAllowLong)
         want = 0;
      if(want < 0 && !InpAllowShort)
         want = 0;
      if(g_blockDir != 0)
        {
         if(want == g_blockDir)
            want = 0;
         else
            g_blockDir = 0;
        }
     }
   const int have = CurrentPosition();
   if(want != have && (newBar || TimeCurrent() - g_lastTry >= 10))
     {
      g_lastTry = TimeCurrent();
      bool ok = true;
      if(have != 0)
         ok = ClosePositions();
      if(ok && want != 0)
         Open(want);
     }
   //--- panel: on a new bar, and at most once per second for the open result
   if(newBar || TimeCurrent() != g_lastPanel)
     {
      g_lastPanel = TimeCurrent();
      UpdatePanel();
     }
  }

void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
  {
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || trans.deal == 0)
      return;
   if(!HistoryDealSelect(trans.deal))
      return;
   if((ulong)HistoryDealGetInteger(trans.deal, DEAL_MAGIC) != InpMagic || HistoryDealGetString(trans.deal, DEAL_SYMBOL) != _Symbol)
      return;
   const long     entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
   const long     type  = HistoryDealGetInteger(trans.deal, DEAL_TYPE);
   const datetime t     = (datetime)HistoryDealGetInteger(trans.deal, DEAL_TIME);
   const double   price = HistoryDealGetDouble(trans.deal, DEAL_PRICE);
   if(entry == DEAL_ENTRY_IN)
     {
      g_inDir   = (type == DEAL_TYPE_BUY) ? 1 : -1;
      g_inTime  = t;
      g_inPrice = price;
      g_inCost  = HistoryDealGetDouble(trans.deal, DEAL_COMMISSION);
      DrawEntry(g_trades + 1, g_inDir, t, price);
     }
   else if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY)
     {
      const double pnl = HistoryDealGetDouble(trans.deal, DEAL_PROFIT) + HistoryDealGetDouble(trans.deal, DEAL_COMMISSION) +
                         HistoryDealGetDouble(trans.deal, DEAL_SWAP) + g_inCost;
      const long reason = HistoryDealGetInteger(trans.deal, DEAL_REASON);
      string why = "décision du moteur";
      if(reason == DEAL_REASON_SL)
        {
         why = "stop de sécurité";
         g_blockDir = g_inDir;
        }
      else if(reason == DEAL_REASON_SO)
         why = "stop out";
      g_trades++;
      if(pnl > 0.0)
        {
         g_wins++;
         g_grossWin += pnl;
        }
      else
         g_grossLoss -= pnl;
      g_net += pnl;
      g_peak = MathMax(g_peak, g_net);
      g_maxDD = MathMax(g_maxDD, g_peak - g_net);
      DrawExit(g_trades, g_inTime, g_inPrice, t, price, pnl, why);
      g_inDir = 0;
      g_inCost = 0.0;
     }
   UpdatePanel();
  }
//+------------------------------------------------------------------+
