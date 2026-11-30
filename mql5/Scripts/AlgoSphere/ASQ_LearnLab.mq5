//+------------------------------------------------------------------+
//|                                                 ASQ_LearnLab.mq5 |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  Learns from the whole history of the terminal, one year at a    |
//|  time and never with the future, then runs the final test on     |
//|  the holdout (2026 by default), which nothing has seen before.   |
//|  One symbol (the chart) or a list (InpSymbols), with a summary   |
//|  table of every symbol at the end.                               |
//|                                                                  |
//|  Output (Common\Files\ASQ_Learn\):                               |
//|   <SYM>_<TF>_test.model  learned until the holdout start: run it |
//|                          in the tester on the holdout only       |
//|   <SYM>_<TF>_live.model  learned on everything: for demo / live  |
//|   <SYM>_<TF>_live_model.mqh  the live model as code, to compile  |
//|                          into a Market product                   |
//|   <SYM>_<TF>_years.csv, <SYM>_<TF>_candidates.csv                |
//|   summary_<TF>.csv       one line per symbol                     |
//+------------------------------------------------------------------+
#property copyright   "Copyright 2026, AlgoSphere Quant"
#property version     "1.03"
#property script_show_inputs
#property description "ASQ Learn: year-by-year walk-forward on the whole history."
#property description "Every year is traded by a model learned on the years before it only."
#property description "The holdout (2026 by default) stays unseen until the final test."
#property description "One symbol or a list, with a summary table. Files in Common\\Files\\ASQ_Learn."

#include <AlgoSphere/Learn/ASQ_Learn.mqh>

input string                   InpSymbols       = "";                     // Symbols, e.g. EURUSD:10,XAUUSD:25 (cost in points; empty = chart)
input ENUM_TIMEFRAMES          InpTimeframe     = PERIOD_M5;              // Timeframe (M5 = scalping)
input datetime                 InpHistoryStart  = D'2001.01.01 00:00';    // History start (M5 before 2001 is often daily bars; 1970 = all)
input datetime                 InpHoldoutStart  = D'2026.01.01 00:00';    // Final test start (never seen before)
input int                      InpSpreadPts     = -1;                     // Default cost in points (-1 = current spread of each symbol)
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
   int prev = -2;
   //--- up to 60 s: the first request of a long M1/M5 history makes the terminal download it
   for(int k = 0; k < 120 && !IsStopped(); k++)
     {
      ResetLastError();
      got = CopyRates(sym, tf, from, TimeCurrent(), tmp);
      if(got > 0 && got == prev && SeriesInfoInteger(sym, tf, SERIES_SYNCHRONIZED))
         break;
      prev = got;
      Comment(StringFormat("ASQ Learn: loading %s %s history... %d bars", sym, ASQL_TfName(tf), MathMax(got, 0)));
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

//--- learns one symbol; false when it could not run (sum.ok stays false)
bool RunSymbol(const string sym, const ENUM_TIMEFRAMES tf, const double costPts, SASQLearnSummary &sum, datetime &first, string &text)
  {
   ZeroMemory(sum);
   first = 0;
   text = "";
   if(!SymbolSelect(sym, true))
     {
      text = "symbol not found on this broker";
      PrintFormat("ASQ Learn: %s - %s.", sym, text);
      return false;
     }
   MqlRates r[];
   const int n = LoadHistory(sym, tf, InpHistoryStart, r);
   if(n < ASQ_LEARN_WARM + 500)
     {
      text = StringFormat("only %d bars", n);
      PrintFormat("ASQ Learn: %s %s - only %d bars (error %d). Open a chart of this timeframe, let the history load, run again.",
                  sym, ASQL_TfName(tf), n, GetLastError());
      return false;
     }
   if(n > 4000000)
     {
      text = "too many bars";
      PrintFormat("ASQ Learn: %s - %d bars is too much memory. Use a higher timeframe (H1 recommended) or a later history start.", sym, n);
      return false;
     }
   first = r[0].time;

   //--- history check: is the terminal hiding older bars?
   const datetime termFirst = (datetime)SeriesInfoInteger(sym, tf, SERIES_TERMINAL_FIRSTDATE);
   const datetime srvFirst  = (datetime)SeriesInfoInteger(sym, tf, SERIES_SERVER_FIRSTDATE);
   const int      maxBars   = TerminalInfoInteger(TERMINAL_MAXBARS);
   PrintFormat("ASQ Learn: %s %d closed bars %s -> %s | terminal history from %s, server from %s | Max bars in chart %d",
               sym, n, TimeToString(r[0].time, TIME_DATE), TimeToString(r[n - 1].time, TIME_DATE),
               TimeToString(termFirst, TIME_DATE), TimeToString(srvFirst, TIME_DATE), maxBars);
   if(InpHistoryStart < r[0].time && termFirst > 0 && r[0].time > termFirst + 30 * 86400)
      Print("ASQ Learn: WARNING - the terminal has older bars than the ones copied. "
            "Tools > Options > Charts > Max bars in chart = Unlimited, restart the terminal, run again.");
   if(r[n - 1].time < InpHoldoutStart)
      PrintFormat("ASQ Learn: WARNING - %s has no bar after the holdout start: there will be no final test.", sym);

   SASQLearnSettings s;
   ASQL_DefaultSettings(s);
   s.point         = SymbolInfoDouble(sym, SYMBOL_POINT);
   s.spreadPts     = (costPts >= 0.0) ? costPts : (double)SymbolInfoInteger(sym, SYMBOL_SPREAD);
   s.minTrainYears = MathMax(InpMinTrainYears, 1);
   s.minFolds      = MathMax(InpMinFolds, 1);
   s.criterion     = (int)InpCriterion;
   s.useTime       = InpUseTime;
   PrintFormat("ASQ Learn: %s cost per entry %.0f points (%s)", sym, s.spreadPts,
               (costPts >= 0.0) ? "set in the inputs" : "current spread");
   if(s.point <= 0.0)
     {
      text = "invalid symbol point";
      PrintFormat("ASQ Learn: %s - invalid symbol point.", sym);
      return false;
     }

   Comment("ASQ Learn: learning ", sym, " on ", n, " bars...");
   const uint t0 = GetTickCount();
   CASQLearnEngine *eng = new CASQLearnEngine();
   if(eng == NULL)
     {
      text = "out of memory";
      return false;
     }
   if(!eng.Prepare(r, n, s) || !eng.Run(InpHoldoutStart))
     {
      text = eng.Error();
      PrintFormat("ASQ Learn: %s - %s", sym, text);
      delete eng;
      return false;
     }
   eng.PrintReport(sym, tf, text);
   eng.GetSummary(sum);
   PrintFormat("ASQ Learn: %s done in %.1f s", sym, (GetTickCount() - t0) / 1000.0);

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
     }
   delete eng;
   return true;
  }

void OnStart()
  {
   const ENUM_TIMEFRAMES tf = (InpTimeframe == PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)_Period : InpTimeframe;
   if(InpHoldoutStart <= InpHistoryStart)
     {
      Print("ASQ Learn: the holdout must start after the history start.");
      return;
     }

   //--- symbol list: the chart symbol, or InpSymbols ("SYM" or "SYM:cost")
   string syms[];
   double costs[];
   int ns = 0;
   string list = InpSymbols;
   StringTrimLeft(list);
   StringTrimRight(list);
   if(StringLen(list) == 0)
     {
      ArrayResize(syms, 1);
      ArrayResize(costs, 1);
      syms[0] = _Symbol;
      costs[0] = (double)InpSpreadPts;
      ns = 1;
     }
   else
     {
      string parts[];
      const int np = StringSplit(list, ',', parts);
      for(int i = 0; i < np; i++)
        {
         string p = parts[i];
         StringTrimLeft(p);
         StringTrimRight(p);
         if(StringLen(p) == 0)
            continue;
         double c = (double)InpSpreadPts;
         const int colon = StringFind(p, ":");
         if(colon > 0)
           {
            c = StringToDouble(StringSubstr(p, colon + 1));
            p = StringSubstr(p, 0, colon);
            StringTrimRight(p);
           }
         ArrayResize(syms, ns + 1);
         ArrayResize(costs, ns + 1);
         syms[ns] = p;
         costs[ns] = c;
         ns++;
        }
     }
   if(ns == 0)
     {
      Print("ASQ Learn: no symbol to learn.");
      return;
     }
   if(ns > 1 && InpSpreadPts >= 0)
      Print("ASQ Learn: WARNING - one default cost in points for several symbols. Points differ between symbols: "
            "give each symbol its own cost (EURUSD:10,XAUUSD:25) or set the default to -1.");

   SASQLearnSummary sums[];
   datetime         firsts[];
   string           notes[];
   bool             ran[];
   ArrayResize(sums, ns);
   ArrayResize(firsts, ns);
   ArrayResize(notes, ns);
   ArrayResize(ran, ns);
   string lastText = "";
   for(int i = 0; i < ns && !IsStopped(); i++)
     {
      ran[i] = RunSymbol(syms[i], tf, costs[i], sums[i], firsts[i], notes[i]);
      if(ran[i])
         lastText = notes[i];
     }
   if(ns == 1)
     {
      Comment(ran[0] ? lastText : "ASQ Learn: " + syms[0] + " - " + notes[0]);
      return;
     }

   //--- summary table
   string table = StringFormat("ASQ Learn %s | %s | holdout from %s\n", ASQ_LEARN_VERSION, ASQL_TfName(tf),
                               TimeToString(InpHoldoutStart, TIME_DATE));
   table += "Symbol        History  Years  Engine R  pos     t | Past rule R     t | Holdout R    pts trades | Verdict\n";
   for(int i = 0; i < ns; i++)
     {
      if(!ran[i] || !sums[i].ok)
        {
         table += StringFormat("%-12s  %s\n", syms[i], notes[i]);
         continue;
        }
      const SASQLearnSummary s = sums[i];
      table += StringFormat("%-12s  %7d  %5d  %+8.1f  %3d  %+5.2f | %+11.1f %+5.2f | %+9.1f %+6.0f %6d | %s\n",
                            syms[i], ASQL_Year(firsts[i]), s.years, s.sumR, s.positive, s.tstat,
                            s.ruleSumR, s.ruleT, s.holdR, s.holdPts, s.holdTrades, ASQL_VerdictShort(s.verdict));
     }
   Print(table);
   Comment(table);

   if(InpSaveModels)
     {
      FolderCreate("ASQ_Learn", FILE_COMMON);
      const string file = "ASQ_Learn\\summary_" + ASQL_TfName(tf) + ".csv";
      const int h = FileOpen(file, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
      if(h != INVALID_HANDLE)
        {
         FileWriteString(h, "symbol;history_from;oos_years;engine_R;positive_years;tstat;rule_R;rule_tstat;"
                         "holdout_R;holdout_pts;holdout_trades;candidates_positive;candidates;model_changes;verdict;test_model;live_model;note\r\n");
         for(int i = 0; i < ns; i++)
           {
            if(!ran[i] || !sums[i].ok)
              {
               FileWriteString(h, syms[i] + ";;;;;;;;;;;;;;;;;" + notes[i] + "\r\n");
               continue;
              }
            const SASQLearnSummary s = sums[i];
            FileWriteString(h, StringFormat("%s;%s;%d;%.3f;%d;%.3f;%.3f;%.3f;%.3f;%.1f;%d;%d;%d;%d;%s;%s;%s;\r\n",
                                            syms[i], TimeToString(firsts[i], TIME_DATE), s.years, s.sumR, s.positive,
                                            s.tstat, s.ruleSumR, s.ruleT, s.holdR, s.holdPts, s.holdTrades,
                                            s.posCand, s.validCand, s.changes, ASQL_VerdictShort(s.verdict),
                                            ASQL_CandName(s.testCand), ASQL_CandName(s.liveCand)));
           }
         FileClose(h);
         PrintFormat("ASQ Learn: summary saved: %s\\Files\\%s", TerminalInfoString(TERMINAL_COMMONDATA_PATH), file);
        }
     }
  }
