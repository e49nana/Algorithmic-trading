//+------------------------------------------------------------------+
//|                                                 ASQ_LearnLab.mq5 |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  Learns from the whole history of the terminal, one year at a    |
//|  time and never with the future, then runs the final test on     |
//|  the holdout (2026 by default), which nothing has seen before.   |
//|                                                                  |
//|  Output (Common\Files\ASQ_Learn\):                               |
//|   <SYM>_<TF>_test.model  learned until the holdout start: run it |
//|                          in the tester on the holdout only       |
//|   <SYM>_<TF>_live.model  learned on everything: for demo / live  |
//|   <SYM>_<TF>_live_model.mqh  the live model as code, to compile  |
//|                          into a Market product                   |
//|   <SYM>_<TF>_years.csv, <SYM>_<TF>_candidates.csv                |
//+------------------------------------------------------------------+
#property copyright   "Copyright 2026, AlgoSphere Quant"
#property version     "1.00"
#property script_show_inputs
#property description "ASQ Learn: year-by-year walk-forward on the whole history."
#property description "Every year is traded by a model learned on the years before it only."
#property description "The holdout (2026 by default) stays unseen until the final test."
#property description "Saves a test model, a live model and two CSV reports in Common\\Files\\ASQ_Learn."

#include <AlgoSphere/Learn/ASQ_Learn.mqh>

input ENUM_TIMEFRAMES          InpTimeframe     = PERIOD_H1;              // Timeframe
input datetime                 InpHistoryStart  = D'1970.01.01 00:00';    // History start (1970 = everything available)
input datetime                 InpHoldoutStart  = D'2026.01.01 00:00';    // Final test start (never seen before)
input int                      InpSpreadPts     = -1;                     // Spread in points (-1 = current)
input int                      InpMinTrainYears = 3;                      // Years of history before the first test year
input int                      InpMinFolds      = 2;                      // Test years before the engine starts trading
input ENUM_ASQ_LEARN_CRITERION InpCriterion     = ASQ_LEARN_CRIT_TSTAT;   // How a candidate is chosen
input bool                     InpUseTime       = false;                  // Hour-of-day features
input bool                     InpSaveModels    = true;                   // Save the models and the CSV reports

//--- closed bars from 'from' on; asks the terminal to download missing history first
int LoadHistory(const string sym, const ENUM_TIMEFRAMES tf, const datetime from, MqlRates &out[])
  {
   MqlRates tmp[];
   int got = -1;
   for(int k = 0; k < 20 && !IsStopped(); k++)
     {
      ResetLastError();
      got = CopyRates(sym, tf, from, TimeCurrent(), tmp);
      if(got > 0 && SeriesInfoInteger(sym, tf, SERIES_SYNCHRONIZED))
         break;
      Sleep(500);
     }
   if(got <= 0)
     {
      const int total = Bars(sym, tf);
      got = (total > 1) ? CopyRates(sym, tf, 1, total - 1, tmp) : -1;
     }
   if(got <= 0)
      return 0;
   const datetime cur = iTime(sym, tf, 0);
   ArrayResize(out, got);
   int n = 0;
   for(int i = 0; i < got; i++)
      if(tmp[i].time >= from && (cur == 0 || tmp[i].time < cur))
        {
         out[n] = tmp[i];
         n++;
        }
   ArrayResize(out, n);
   return n;
  }

void OnStart()
  {
   const string          sym = _Symbol;
   const ENUM_TIMEFRAMES tf  = (InpTimeframe == PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)_Period : InpTimeframe;
   if(InpHoldoutStart <= InpHistoryStart)
     {
      Print("ASQ Learn: the holdout must start after the history start.");
      return;
     }

   MqlRates r[];
   const int n = LoadHistory(sym, tf, InpHistoryStart, r);
   if(n < ASQ_LEARN_WARM + 500)
     {
      PrintFormat("ASQ Learn: only %d bars of %s %s (error %d). Open a chart of this timeframe, let the history load, run again.",
                  n, sym, ASQL_TfName(tf), GetLastError());
      return;
     }
   if(n > 4000000)
     {
      PrintFormat("ASQ Learn: %d bars is too much memory. Use a higher timeframe (H1 recommended) or a later history start.", n);
      return;
     }

   //--- history check: is the terminal hiding older bars?
   const datetime termFirst = (datetime)SeriesInfoInteger(sym, tf, SERIES_TERMINAL_FIRSTDATE);
   const datetime srvFirst  = (datetime)SeriesInfoInteger(sym, tf, SERIES_SERVER_FIRSTDATE);
   const int      maxBars   = TerminalInfoInteger(TERMINAL_MAXBARS);
   PrintFormat("ASQ Learn: %d closed bars %s -> %s | terminal history from %s, server from %s | Max bars in chart %d",
               n, TimeToString(r[0].time, TIME_DATE), TimeToString(r[n - 1].time, TIME_DATE),
               TimeToString(termFirst, TIME_DATE), TimeToString(srvFirst, TIME_DATE), maxBars);
   if(InpHistoryStart < r[0].time && termFirst > 0 && r[0].time > termFirst + 30 * 86400)
      Print("ASQ Learn: WARNING - the terminal has older bars than the ones copied. "
            "Tools > Options > Charts > Max bars in chart = Unlimited, restart the terminal, run again.");
   if(r[n - 1].time < InpHoldoutStart)
      Print("ASQ Learn: WARNING - no bar after the holdout start: there will be no final test.");

   SASQLearnSettings s;
   ASQL_DefaultSettings(s);
   s.point         = SymbolInfoDouble(sym, SYMBOL_POINT);
   s.spreadPts     = (InpSpreadPts >= 0) ? (double)InpSpreadPts : (double)SymbolInfoInteger(sym, SYMBOL_SPREAD);
   s.minTrainYears = MathMax(InpMinTrainYears, 1);
   s.minFolds      = MathMax(InpMinFolds, 1);
   s.criterion     = (int)InpCriterion;
   s.useTime       = InpUseTime;
   if(s.point <= 0.0)
     {
      Print("ASQ Learn: invalid symbol point.");
      return;
     }

   Comment("ASQ Learn: learning on ", n, " bars...");
   const uint t0 = GetTickCount();
   CASQLearnEngine *eng = new CASQLearnEngine();
   if(eng == NULL)
     {
      Print("ASQ Learn: out of memory.");
      return;
     }
   if(!eng.Prepare(r, n, s) || !eng.Run(InpHoldoutStart))
     {
      Print("ASQ Learn: ", eng.Error());
      Comment("");
      delete eng;
      return;
     }
   string summary = "";
   eng.PrintReport(sym, tf, summary);
   PrintFormat("ASQ Learn: done in %.1f s", (GetTickCount() - t0) / 1000.0);

   if(InpSaveModels)
     {
      eng.WriteCsv(sym, tf);
      SASQLearnModel m;
      if(eng.HasTestModel())
        {
         eng.GetTestModel(m);
         m.timeframe = (int)tf;
         if(ASQL_SaveModel(ASQL_ModelFile(sym, tf, "test"), sym, m))
            PrintFormat("ASQ Learn: test model saved (learned until %s): %s",
                        TimeToString(m.trainedUntil, TIME_DATE), ASQL_ModelFile(sym, tf, "test"));
        }
      if(eng.HasLiveModel())
        {
         eng.GetLiveModel(m);
         m.timeframe = (int)tf;
         if(ASQL_SaveModel(ASQL_ModelFile(sym, tf, "live"), sym, m))
            PrintFormat("ASQ Learn: live model saved (learned until %s): %s",
                        TimeToString(m.trainedUntil, TIME_DATE), ASQL_ModelFile(sym, tf, "live"));
         string fn = "";
         const string mqh = "ASQ_Learn\\" + ASQL_Ident(sym) + "_" + ASQL_TfName(tf) + "_live_model.mqh";
         if(ASQL_ExportModelMqh(mqh, sym, m, fn))
            PrintFormat("ASQ Learn: live model as code: %s (function %s) - for products that cannot ship a file", mqh, fn);
        }
      PrintFormat("ASQ Learn: files in %s\\Files\\ASQ_Learn", TerminalInfoString(TERMINAL_COMMONDATA_PATH));
     }
   Comment(summary);
   delete eng;
  }
