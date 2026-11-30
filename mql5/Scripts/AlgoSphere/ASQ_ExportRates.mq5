//+------------------------------------------------------------------+
//|                                              ASQ_ExportRates.mq5 |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  Exports closed bars of a list of symbols to binary files, for   |
//|  research outside MetaTrader (python/asq_learn_ref.py reads      |
//|  them). Common\Files\ASQ_Learn\export\<SYM>_<TF>.bin             |
//|                                                                  |
//|  Layout: int magic 0x52515341 ('ASQR'), int version 1,           |
//|  int sizeof(MqlRates), int count, double point, int digits,      |
//|  then count MqlRates records (FileWriteArray).                   |
//+------------------------------------------------------------------+
#property copyright   "Copyright 2026, AlgoSphere Quant"
#property version     "1.00"
#property script_show_inputs
#property description "Exports closed bars of a list of symbols to Common\\Files\\ASQ_Learn\\export (binary)."
#property description "For research outside MetaTrader. No trading."

input string          InpSymbols   = "EURUSD,GBPUSD,USDJPY,USDCHF,AUDUSD,XAUUSD"; // Symbols, comma separated
input ENUM_TIMEFRAMES InpTimeframe = PERIOD_M5;                                    // Timeframe
input datetime        InpFrom      = D'2001.01.01 00:00';                          // First bar

//--- closed bars from 'from' on; waits up to 60 s for the terminal to download them
int LoadBars(const string sym, const ENUM_TIMEFRAMES tf, const datetime from, MqlRates &out[])
  {
   MqlRates tmp[];
   int got = -1;
   int prev = -2;
   for(int k = 0; k < 120 && !IsStopped(); k++)
     {
      got = CopyRates(sym, tf, from, TimeCurrent(), tmp);
      if(got > 0 && got == prev && SeriesInfoInteger(sym, tf, SERIES_SYNCHRONIZED))
         break;
      prev = got;
      Comment(StringFormat("ASQ Export: loading %s... %d bars", sym, MathMax(got, 0)));
      Sleep(500);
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
   string tfs = EnumToString(InpTimeframe);
   if(StringFind(tfs, "PERIOD_") == 0)
      tfs = StringSubstr(tfs, 7);
   string parts[];
   const int np = StringSplit(InpSymbols, ',', parts);
   FolderCreate("ASQ_Learn", FILE_COMMON);
   FolderCreate("ASQ_Learn\\export", FILE_COMMON);
   for(int q = 0; q < np && !IsStopped(); q++)
     {
      string sym = parts[q];
      StringTrimLeft(sym);
      StringTrimRight(sym);
      if(StringLen(sym) == 0)
         continue;
      if(!SymbolSelect(sym, true))
        {
         PrintFormat("ASQ Export: %s not found on this broker", sym);
         continue;
        }
      MqlRates r[];
      const int n = LoadBars(sym, InpTimeframe, InpFrom, r);
      if(n <= 0)
        {
         PrintFormat("ASQ Export: %s - no bars (error %d)", sym, GetLastError());
         continue;
        }
      const string file = "ASQ_Learn\\export\\" + sym + "_" + tfs + ".bin";
      const int h = FileOpen(file, FILE_WRITE | FILE_BIN | FILE_COMMON);
      if(h == INVALID_HANDLE)
        {
         PrintFormat("ASQ Export: cannot write %s (error %d)", file, GetLastError());
         continue;
        }
      FileWriteInteger(h, 0x52515341, INT_VALUE);
      FileWriteInteger(h, 1, INT_VALUE);
      FileWriteInteger(h, sizeof(MqlRates), INT_VALUE);
      FileWriteInteger(h, n, INT_VALUE);
      FileWriteDouble(h, SymbolInfoDouble(sym, SYMBOL_POINT));
      FileWriteInteger(h, (int)SymbolInfoInteger(sym, SYMBOL_DIGITS), INT_VALUE);
      const uint written = FileWriteArray(h, r, 0, n);
      FileClose(h);
      PrintFormat("ASQ Export: %s %s %d bars %s -> %s, %u records written to Common\\Files\\%s",
                  sym, tfs, n, TimeToString(r[0].time, TIME_DATE), TimeToString(r[n - 1].time, TIME_DATE), written, file);
     }
   Comment("ASQ Export: done");
  }
