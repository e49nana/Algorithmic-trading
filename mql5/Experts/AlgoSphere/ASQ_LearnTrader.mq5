//+------------------------------------------------------------------+
//|                                              ASQ_LearnTrader.mq5 |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  Trades the ASQ learning engine: one decision per bar of the     |
//|  learning timeframe, always in the direction of the model.       |
//|                                                                  |
//|  FILE mode  - model saved by ASQ_LearnLab.                       |
//|    tag "test": learned until the holdout start; backtest it on   |
//|                the holdout only (e.g. 2026) to check the script. |
//|    tag "live": learned on everything; for demo and live.         |
//|  SELF mode  - the EA learns by itself and again every N months.  |
//|    In the tester, start early (e.g. 2000): the EA waits until it |
//|    has enough history, then every trade uses the past only.      |
//+------------------------------------------------------------------+
#property copyright   "Copyright 2026, AlgoSphere Quant"
#property version     "1.01"
#property description "ASQ Learn Trader: trades the model of the ASQ learning engine."
#property description "FILE: model from ASQ_LearnLab ('test' for the holdout backtest, 'live' to trade)."
#property description "SELF: learns inside the EA, again every N months - a true walk-forward in the tester."

#include <Trade/Trade.mqh>
#include <AlgoSphere/Learn/ASQ_Learn.mqh>

input group "Learning engine"
input ENUM_ASQ_LEARN_SOURCE    InpSource        = ASQ_LEARN_SOURCE_FILE;  // Model source
input ENUM_TIMEFRAMES          InpLearnTF       = PERIOD_M5;              // Learning timeframe (M5 = scalping)
input string                   InpModelTag      = "live";                 // FILE: model tag (live / test)
input int                      InpRelearnMonths = 3;                      // SELF: learn again every N months
input int                      InpMinTrainYears = 3;                      // SELF: years before the first test year
input int                      InpMinFolds      = 2;                      // SELF: test years before trading
input ENUM_ASQ_LEARN_CRITERION InpCriterion     = ASQ_LEARN_CRIT_TSTAT;   // SELF: how a candidate is chosen
input int                      InpSpreadPts     = -1;                     // SELF: spread used to learn (-1 = current)
input bool                     InpUseTime       = false;                  // SELF: hour-of-day features

input group "Trading"
input double                   InpLots          = 0.10;                   // Lot size
input ulong                    InpMagic         = 20261129;               // Magic number
input int                      InpSlippagePts   = 30;                     // Max slippage (points)
input bool                     InpAllowLong     = true;                   // Allow long positions
input bool                     InpAllowShort    = true;                   // Allow short positions

CTrade         g_trade;
CASQLearnAgent g_agent;
datetime       g_lastTry = 0;

double NormalizeLots(const double lots)
  {
   const double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   const double mx = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   const double st = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double v = (st > 0.0) ? MathFloor(lots / st + 1e-9) * st : lots;
   v = MathMax(mn, MathMin(mx, v));
   return NormalizeDouble(v, 8);
  }

int CurrentPosition()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      const ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      return (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
     }
   return 0;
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

void ShowStatus()
  {
   const int d = g_agent.Direction();
   Comment(StringFormat("ASQ Learn Trader %s\n%s\nModel: %s\nDirection: %s   Strength: %+.2f",
                        ASQ_LEARN_VERSION, g_agent.Status(), g_agent.ModelName(),
                        (d > 0) ? "LONG" : ((d < 0) ? "SHORT" : "FLAT"), g_agent.Strength()));
  }

int OnInit()
  {
   g_trade.SetExpertMagicNumber(InpMagic);
   g_trade.SetDeviationInPoints(InpSlippagePts);
   g_trade.SetTypeFillingBySymbol(_Symbol);

   const ENUM_TIMEFRAMES tf = (InpLearnTF == PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)_Period : InpLearnTF;
   if(InpSource == ASQ_LEARN_SOURCE_FILE)
     {
      const string file = ASQL_ModelFile(_Symbol, tf, InpModelTag);
      if(!g_agent.InitFromFile(_Symbol, tf, file))
        {
         Print("ASQ Learn Trader: ", g_agent.Status());
         return INIT_FAILED;
        }
      SASQLearnModel m;
      g_agent.GetModel(m);
      //--- honesty check: a backtest that starts before the end of learning is not out-of-sample
      if(MQLInfoInteger(MQL_TESTER) && m.trainedUntil > TimeCurrent())
         PrintFormat("ASQ Learn Trader: WARNING - this model learned until %s. Bars before that date were "
                     "part of its training: the backtest is in-sample there. Use tag 'test' and start at the holdout.",
                     TimeToString(m.trainedUntil, TIME_DATE));
      PrintFormat("ASQ Learn Trader: %s | evidence: %d test years, %d positive, %+.1f R",
                  g_agent.Status(), m.oosYears, m.oosPositive, m.oosSumR);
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
      s.useTime       = InpUseTime;
      g_agent.InitSelfLearning(_Symbol, tf, s, InpRelearnMonths, 0);
     }
   ShowStatus();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   Comment("");
  }

void OnTick()
  {
   const bool newBar = g_agent.Update();
   if(newBar)
      ShowStatus();
   if(!g_agent.Ready())
      return;

   int want = g_agent.Direction();
   if(want > 0 && !InpAllowLong)
      want = 0;
   if(want < 0 && !InpAllowShort)
      want = 0;
   const int have = CurrentPosition();
   if(want == have)
      return;
   //--- act on a new bar, or retry a failed order at most every 10 seconds
   if(!newBar && TimeCurrent() - g_lastTry < 10)
      return;
   g_lastTry = TimeCurrent();

   if(have != 0 && !ClosePositions())
      return;
   const double lots = NormalizeLots(InpLots);
   if(want > 0)
      g_trade.Buy(lots, _Symbol, 0.0, 0.0, 0.0, "ASQ Learn");
   else if(want < 0)
      g_trade.Sell(lots, _Symbol, 0.0, 0.0, 0.0, "ASQ Learn");
  }
