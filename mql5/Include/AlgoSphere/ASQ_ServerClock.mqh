//+------------------------------------------------------------------+
//|                                            ASQ_ServerClock.mqh   |
//|  AlgoSphere Quant - server clock of the broker in the Strategy   |
//|  Tester (build 20261207b)                                        |
//|                                                                  |
//|  In the tester TimeGMT() equals the simulated server time, so    |
//|  the offset of the broker's clock cannot be read. It is found    |
//|  from the history instead: forex and gold close every week on    |
//|  Friday at 17:00 New York time (22:00 GMT, 21:00 GMT in US       |
//|  summer). The server time of that close, on the weekend gaps of  |
//|  the chart symbol, gives the offset of each week. Three clock    |
//|  conventions are fitted to those weeks:                          |
//|    EU : server = GMT + c, +1 in European summer (MetaQuotes:     |
//|         c = 2, checked on its gold history 2016-2026)            |
//|    NY : server = New York + k (k = 7: GMT+2, GMT+3 in US summer) |
//|    FIX: server = GMT + c all year                                |
//|  The convention that explains the most weeks wins (EU, then NY   |
//|  on a tie; EU +2 when the history shows no weekend). The old     |
//|  rule (US dates) was one hour off in about four weeks a year on  |
//|  MetaQuotes (7 % of the trading hours 2022-2026). The fit runs at|
//|  start and again once a week, so a convention change is followed.|
//|  Live trading does not use it: the terminal knows the offset.    |
//+------------------------------------------------------------------+
#ifndef ASQ_SERVER_CLOCK_MQH
#define ASQ_SERVER_CLOCK_MQH

//--- Sunday number n (1-based) of a month, 00:00 of that day
datetime AsqClkNthSunday(const int y, const int mon, const int n)
  {
   MqlDateTime d;
   ZeroMemory(d);
   d.year = y; d.mon = mon; d.day = 1;
   const datetime first = StructToTime(d);
   TimeToStruct(first, d);
   return first + (datetime)(((7 - d.day_of_week) % 7) + 7 * (n - 1)) * 86400;
  }
//--- last Sunday of a month, 00:00 of that day
datetime AsqClkLastSunday(const int y, const int mon)
  {
   MqlDateTime d;
   ZeroMemory(d);
   d.year = y + (mon == 12 ? 1 : 0); d.mon = (mon % 12) + 1; d.day = 1;
   const datetime t = StructToTime(d) - 86400;
   TimeToStruct(t, d);
   return t - (datetime)d.day_of_week * 86400;
  }
//--- US summer time at a GMT instant (02:00 local on the change days)
bool AsqClkUsDst(const datetime utc)
  {
   MqlDateTime d;
   TimeToStruct(utc, d);
   datetime a, b;
   if(d.year >= 2007) { a = AsqClkNthSunday(d.year, 3, 2); b = AsqClkNthSunday(d.year, 11, 1); }
   else               { a = AsqClkNthSunday(d.year, 4, 1); b = AsqClkLastSunday(d.year, 10); }
   return (utc >= a + 7 * 3600 && utc < b + 6 * 3600);
  }
//--- European summer time at a GMT instant (01:00 GMT on the change days)
bool AsqClkEuDst(const datetime utc)
  {
   MqlDateTime d;
   TimeToStruct(utc, d);
   return (utc >= AsqClkLastSunday(d.year, 3) + 3600 && utc < AsqClkLastSunday(d.year, 10) + 3600);
  }

#define ASQ_CLK_NY  0
#define ASQ_CLK_EU  1
#define ASQ_CLK_FIX 2

int      g_asqClkModel   = ASQ_CLK_EU;   // fitted convention
int      g_asqClkParam   = 2;            // NY: server minus New York (h); EU / FIX: server minus GMT in winter (h)
int      g_asqClkWeeks   = 0;            // weekend closes found
int      g_asqClkMatch   = 0;            // of them, explained by the convention
bool     g_asqClkFound   = false;        // false: default (no weekend in the history)
long     g_asqClkFitWeek = -1;           // week of the last fit (server clock)
datetime g_asqClkLastGap = 0;            // last weekend close already recorded
datetime g_asqClkTimes[];                // server time of each weekly close
int      g_asqClkOffs[];                 // server minus GMT (h) measured at that close
string   g_asqClkSymbol  = "";

//--- offset (h) a convention gives at a GMT instant
int AsqClkModelOffsetH(const int model, const int param, const datetime utc)
  {
   if(model == ASQ_CLK_NY)  return param - 5 + (AsqClkUsDst(utc) ? 1 : 0);
   if(model == ASQ_CLK_EU)  return param + (AsqClkEuDst(utc) ? 1 : 0);
   return param;
  }

//--- reads the weekend closes of the symbol between `from` and `to` (server time) into the list
void AsqClkScan(const string sym, const datetime from, const datetime to)
  {
   MqlRates r[];
   const int n = CopyRates(sym, PERIOD_H1, from, to, r);
   for(int i = 1; i < n; i++)
     {
      const datetime closeSrv = r[i - 1].time + 3600;
      const long gap = (long)r[i].time - (long)closeSrv;
      //--- a normal weekend lasts 48 to 49 hours (Friday 17:00 to Sunday 17:00 or 18:00 New York);
      //--- holidays and early closes make it longer and are skipped
      if(gap < 167400 || gap > 181800) continue;
      if(closeSrv <= g_asqClkLastGap) continue;
      int best = -100;
      long bestDiff = 1801;
      for(int h = -12; h <= 14; h++)
        {
         const datetime g = closeSrv - h * 3600;
         MqlDateTime d;
         TimeToStruct(g, d);
         if(d.day_of_week != 5) continue;
         const long sod = d.hour * 3600 + d.min * 60 + d.sec;
         const long diff = MathAbs(sod - (AsqClkUsDst(g) ? 21 : 22) * 3600);
         if(diff < bestDiff) { bestDiff = diff; best = h; }
        }
      if(best == -100) continue;
      const int k = ArraySize(g_asqClkTimes);
      ArrayResize(g_asqClkTimes, k + 1, 256);
      ArrayResize(g_asqClkOffs, k + 1, 256);
      g_asqClkTimes[k] = closeSrv;
      g_asqClkOffs[k] = best;
      g_asqClkLastGap = closeSrv;
     }
  }

//--- fits the three conventions on the weeks found
void AsqClkFit(void)
  {
   const int n = ArraySize(g_asqClkTimes);
   g_asqClkWeeks = n;
   if(n < 3) { g_asqClkFound = false; g_asqClkModel = ASQ_CLK_EU; g_asqClkParam = 2; g_asqClkMatch = 0; return; }
   int bestModel = ASQ_CLK_EU, bestParam = 2, bestScore = -1;
   const int order[3] = {ASQ_CLK_EU, ASQ_CLK_NY, ASQ_CLK_FIX};
   for(int o = 0; o < 3; o++)
     {
      const int model = order[o];
      //--- parameter = the most frequent value it takes on the weeks
      int cnt[40];
      ArrayInitialize(cnt, 0);
      for(int i = 0; i < n; i++)
        {
         const datetime utc = g_asqClkTimes[i] - g_asqClkOffs[i] * 3600;
         const int p = g_asqClkOffs[i] - AsqClkModelOffsetH(model, 0, utc);
         if(p >= -20 && p < 20) cnt[p + 20]++;
        }
      int pm = 0;
      for(int j = 1; j < 40; j++) if(cnt[j] > cnt[pm]) pm = j;
      const int param = pm - 20;
      int score = 0;
      for(int i = 0; i < n; i++)
        {
         const datetime utc = g_asqClkTimes[i] - g_asqClkOffs[i] * 3600;
         if(AsqClkModelOffsetH(model, param, utc) == g_asqClkOffs[i]) score++;
        }
      if(score > bestScore) { bestScore = score; bestModel = model; bestParam = param; }   // ties: EU, then NY
     }
   //--- a convention that explains under 60 % of the weeks is not trusted
   if(bestScore * 10 < n * 6) { g_asqClkFound = false; g_asqClkModel = ASQ_CLK_EU; g_asqClkParam = 2; g_asqClkMatch = bestScore; return; }
   g_asqClkFound = true;
   g_asqClkModel = bestModel;
   g_asqClkParam = bestParam;
   g_asqClkMatch = bestScore;
  }

//--- refresh: at the first call (about 400 days of history before now) and once per new week
void AsqClkRefresh(void)
  {
   const datetime now = TimeCurrent();
   if(now <= 0) return;
   const long wk = ((long)now + 3 * 86400) / 604800;   // weeks start on Monday 00:00 (server clock)
   if(wk == g_asqClkFitWeek && g_asqClkSymbol == _Symbol) return;
   if(g_asqClkSymbol != _Symbol)
     {
      g_asqClkSymbol = _Symbol;
      ArrayResize(g_asqClkTimes, 0);
      ArrayResize(g_asqClkOffs, 0);
      g_asqClkLastGap = 0;
      AsqClkScan(_Symbol, now - 400 * 86400, now);
     }
   else
      AsqClkScan(_Symbol, now - 10 * 86400, now);
   g_asqClkFitWeek = wk;
   AsqClkFit();
  }

//--- server minus GMT (minutes) at a server time, in the Strategy Tester
int AsqClkTesterOffsetMin(const datetime server)
  {
   AsqClkRefresh();
   //--- the convention is defined on the GMT clock: one pass with the winter offset, then the exact one
   const int h0 = AsqClkModelOffsetH(g_asqClkModel, g_asqClkParam, server - 2 * 3600);
   const int h1 = AsqClkModelOffsetH(g_asqClkModel, g_asqClkParam, server - h0 * 3600);
   return h1 * 60;
  }

//--- one line for the log
string AsqClkDescribe(void)
  {
   AsqClkRefresh();
   string conv;
   if(g_asqClkModel == ASQ_CLK_NY)
     {
      const int w = g_asqClkParam - 5;
      conv = StringFormat("GMT%+d, GMT%+d in US summer (New York %+d h)", w, w + 1, g_asqClkParam);
     }
   else if(g_asqClkModel == ASQ_CLK_EU)
      conv = StringFormat("GMT%+d, GMT%+d in European summer", g_asqClkParam, g_asqClkParam + 1);
   else
      conv = StringFormat("GMT%+d all year", g_asqClkParam);
   if(!g_asqClkFound)
      return "server clock " + conv + ": the MetaQuotes convention (" +
             (g_asqClkWeeks < 3 ? "no clear weekend in the history" : StringFormat("%d of %d weekends fit", g_asqClkMatch, g_asqClkWeeks)) +
             "); set the tester GMT input if your broker differs";
   return StringFormat("server clock %s, found from %d of %d weekend closes", conv, g_asqClkMatch, g_asqClkWeeks);
  }

#endif
