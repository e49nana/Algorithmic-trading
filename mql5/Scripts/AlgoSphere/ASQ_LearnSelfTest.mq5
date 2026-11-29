//+------------------------------------------------------------------+
//|                                            ASQ_LearnSelfTest.mq5 |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  Test program of the ASQ learning engine, for the COMPILED code. |
//|                                                                  |
//|  It builds synthetic prices with an integer generator written    |
//|  identically in python/asq_learn_ref.py, so both languages start |
//|  from the same prices. The walk-forward must then reproduce the  |
//|  Python golden values year by year. The other tests check the    |
//|  method itself: no future bar is used, no edge is found where    |
//|  there is none, the choice of a year only depends on the years   |
//|  before it. No chart data, no trading. Result in the Experts tab.|
//+------------------------------------------------------------------+
#property copyright   "Copyright 2026, AlgoSphere Quant"
#property version     "1.00"
#property script_show_inputs
#property description "ASQ Learn self-test: runs the compiled engine on synthetic prices and checks it"
#property description "against the Python reference (python/asq_learn_ref.py)."
#property description "Prints PASS or FAIL per test in the Experts tab. No chart data, no trading."

#include <AlgoSphere/Learn/ASQ_Learn.mqh>

input bool InpWalkForwardTests = true;   // Run the walk-forward tests (a few seconds)

//--- golden values from `python asq_learn_ref.py`; python/tests/test_asq_learn.py keeps them in sync
#define GOLD_SEED        20261129
#define GOLD_BARS        32730
#define GOLD_CLOSE_LAST  8.34567
#define GOLD_TEST_CAND   61
#define GOLD_LIVE_CAND   61
int    GOLD_YEARS[] = {2012, 2013, 2014, 2015, 2016, 2017, 2018, 2019, 2020, 2021, 2022, 2023, 2024, 2025, 2026};
int    GOLD_CANDS[] = {84, 5, 52, 94, 43, 95, 87, 87, 87, 87, 87, 87, 87, 61, 61};
double GOLD_R[]     = {95.53474210140664, -1.1522858378242329, 136.65912710825182, -5.921831697342636,
                       204.67980031184297, 222.870588265767, 70.84417767652384, 27.91271102330948,
                       65.37582185444238, 86.16828649224011, 116.5274577073135, 92.90372619310827,
                       -20.165543156703276, 160.51673707453546, 122.1331854104674};

#define T_START   D'2006.01.02 00:00'
#define T_END     D'2026.11.28 00:00'
#define T_POINT   0.00001

int g_pass = 0;
int g_fail = 0;

void Check(const string name, const bool ok, const string detail)
  {
   if(ok)
      g_pass++;
   else
      g_fail++;
   PrintFormat("%s  %-46s %s", ok ? "PASS" : "FAIL", name, detail);
  }

//+------------------------------------------------------------------+
//| SplitMix64, identical to asq_learn_ref.SplitMix64                 |
//+------------------------------------------------------------------+
//--- 64-bit constant from four 16-bit pieces (every literal fits in an int)
ulong ASQLT_U64(const int a, const int b, const int c, const int d)
  {
   return ((ulong)a << 48) | ((ulong)b << 32) | ((ulong)c << 16) | (ulong)d;
  }

class CASQLTestRng
  {
private:
   ulong             m_s;
   ulong             m_gamma;
   ulong             m_m1;
   ulong             m_m2;

public:
                     CASQLTestRng(const ulong seed)
     {
      m_s     = seed;
      m_gamma = ASQLT_U64(0x9E37, 0x79B9, 0x7F4A, 0x7C15);
      m_m1    = ASQLT_U64(0xBF58, 0x476D, 0x1CE4, 0xE5B9);
      m_m2    = ASQLT_U64(0x94D0, 0x49BB, 0x1331, 0x11EB);
     }

   ulong             Next(void)
     {
      m_s += m_gamma;
      ulong z = m_s;
      z = (z ^ (z >> 30)) * m_m1;
      z = (z ^ (z >> 27)) * m_m2;
      return z ^ (z >> 31);
     }

   //--- sum of 12 uniform 20-bit integers, centred: roughly N(0, 2^20)
   long              Gauss(void)
     {
      long g = 0;
      for(int k = 0; k < 12; k++)
         g += (long)(Next() >> 44);
      return g - 6291450;
     }
  };

//--- arithmetic shift right that only shifts a positive number (same result as Python)
long ASQLT_Asr(const long x, const int k)
  {
   const long off = (long)1 << 62;
   return ((x + off) >> k) - (off >> k);
  }

//--- weekday H4 bars in integer points, four sub-steps per bar (asq_learn_ref.make_bars)
int ASQLT_MakeBars(const ulong seed, const bool trend, const datetime start, const datetime end, MqlRates &r[])
  {
   CASQLTestRng rng(seed);
   long p  = 1000000;
   long mu = 0;
   int  n  = 0;
   ArrayResize(r, 0, 40000);
   for(datetime t = start; t < end; t += 4 * 3600)
     {
      if(((long)t / 86400 + 3) % 7 >= 5)
         continue;
      if(trend)
         mu = mu - ASQLT_Asr(mu, 8) + ASQLT_Asr(rng.Gauss() * 14500, 20);
      const long o = p;
      long hi = p;
      long lo = p;
      for(int k = 0; k < 4; k++)
        {
         p += ASQLT_Asr(rng.Gauss() * 50, 20) + ASQLT_Asr(mu, 16);
         if(p > hi) hi = p;
         if(p < lo) lo = p;
        }
      ArrayResize(r, n + 1, 40000);
      r[n].time        = t;
      r[n].open        = o * T_POINT;
      r[n].high        = hi * T_POINT;
      r[n].low         = lo * T_POINT;
      r[n].close       = p * T_POINT;
      r[n].tick_volume = 1;
      r[n].spread      = 10;
      r[n].real_volume = 0;
      n++;
     }
   return n;
  }

//--- bars 0..k from base, the rest from other, shifted to continue from base's close
void ASQLT_Splice(const MqlRates &base[], const MqlRates &other[], const int n, const int k, MqlRates &out[])
  {
   ArrayResize(out, n);
   const double shift = base[k].close - other[k].close;
   for(int i = 0; i < n; i++)
     {
      out[i] = base[i];
      if(i > k)
        {
         out[i].open  = other[i].open + shift;
         out[i].high  = other[i].high + shift;
         out[i].low   = other[i].low + shift;
         out[i].close = other[i].close + shift;
        }
     }
  }

int ASQLT_IndexBefore(const MqlRates &r[], const int n, const datetime t)
  {
   int k = 0;
   while(k < n && r[k].time < t)
      k++;
   return k - 1;
  }

void ASQLT_Settings(SASQLearnSettings &s)
  {
   ASQL_DefaultSettings(s);
   s.spreadPts = 10.0;
   s.point = T_POINT;
  }

//--- t-stat of the engine's yearly results outside the holdout
double ASQLT_TStat(CASQLearnEngine *eng, int &years, int &positive)
  {
   double v[];
   years = 0;
   positive = 0;
   for(int k = 0; k < eng.Segments(); k++)
     {
      if(eng.SegmentCandidate(k) < 0 || eng.SegmentIsHoldout(k))
         continue;
      ArrayResize(v, years + 1);
      v[years] = eng.SegmentR(k);
      if(v[years] > 0.0)
         positive++;
      years++;
     }
   if(years < 2)
      return 0.0;
   double mean = 0.0;
   for(int q = 0; q < years; q++)
      mean += v[q];
   mean /= years;
   double ss = 0.0;
   for(int q = 0; q < years; q++)
      ss += (v[q] - mean) * (v[q] - mean);
   return mean / MathMax(MathSqrt(ss / (years - 1)), 1e-9) * MathSqrt((double)years);
  }

//+------------------------------------------------------------------+
//| Tests                                                             |
//+------------------------------------------------------------------+
void TestGenerator(void)
  {
   CASQLTestRng rng(0);
   const ulong a  = rng.Next();
   const ulong b  = rng.Next();
   const ulong ea = ASQLT_U64(0xE220, 0xA839, 0x7B1D, 0xCDAF);
   const ulong eb = ASQLT_U64(0x6E78, 0x9E6A, 0xA1B9, 0x65F4);
   Check("generator: SplitMix64 test vector", a == ea && b == eb, "");

   MqlRates r[];
   const int n = ASQLT_MakeBars(GOLD_SEED, true, T_START, T_END, r);
   const bool ok = (n == GOLD_BARS) && MathAbs(r[n - 1].close - GOLD_CLOSE_LAST) < 1e-9;
   Check("generator: same series as Python", ok,
         StringFormat("%d bars (expected %d), last close %.5f (expected %.5f)", n, GOLD_BARS, r[n - 1].close, GOLD_CLOSE_LAST));
  }

void TestFeaturesCausal(void)
  {
   MqlRates base[], other[], mix[];
   const int n = ASQLT_MakeBars(1, false, T_START, D'2009.01.01 00:00', base);
   ASQLT_MakeBars(99, true, T_START, D'2009.01.01 00:00', other);
   const int k = 4000;
   ASQLT_Splice(base, other, n, k, mix);
   float  xa[], xb[];
   double atr[];
   ASQL_BuildFeatures(base, n, false, xa, atr);
   ASQL_BuildFeatures(mix, n, false, xb, atr);
   bool same = true;
   for(int i = 0; i < (k + 1) * ASQ_LEARN_F && same; i++)
      same = (xa[i] == xb[i]);
   bool moved = false;
   for(int i = (k + 1) * ASQ_LEARN_F; i < n * ASQ_LEARN_F && !moved; i++)
      moved = (xa[i] != xb[i]);
   Check("features: no future bar used", same && moved,
         StringFormat("bars 0..%d unchanged when every later bar is rewritten", k));
  }

void TestFeaturesFiniteMemory(void)
  {
   MqlRates r[], w[];
   const int n = ASQLT_MakeBars(2, true, T_START, D'2010.01.01 00:00', r);
   float  full[], win[];
   double atr[];
   ASQL_BuildFeatures(r, n, false, full, atr);
   bool ok = true;
   int  ends[2];
   ends[0] = 5000;
   ends[1] = n;
   for(int q = 0; q < 2 && ok; q++)
     {
      const int e = ends[q];
      ArrayResize(w, 3000);
      for(int i = 0; i < 3000; i++)
         w[i] = r[e - 3000 + i];
      ASQL_BuildFeatures(w, 3000, false, win, atr);
      for(int i = 0; i < 100 && ok; i++)
         for(int j = 0; j < ASQ_LEARN_F && ok; j++)
            ok = (win[(2900 + i) * ASQ_LEARN_F + j] == full[(e - 100 + i) * ASQ_LEARN_F + j]);
     }
   Check("features: 3000-bar window = full history", ok, "last 100 rows, two window ends");
  }

void TestLabels(void)
  {
   MqlRates r[];
   const int n = ASQLT_MakeBars(3, true, T_START, D'2010.01.01 00:00', r);
   float  X[];
   double atr[];
   ASQL_BuildFeatures(r, n, false, X, atr);
   char y[], yk[];
   int  av[], ak[];
   ASQL_SwingLabels(r, atr, n, 6.0, ASQ_LEARN_WARM, y, av);
   const int k = 6000;
   ASQL_SwingLabels(r, atr, k + 1, 6.0, ASQ_LEARN_WARM, yk, ak);
   int  labelled = 0, known = 0;
   bool after = true, stable = true;
   for(int i = 0; i < n; i++)
     {
      if(y[i] == 0 || av[i] >= n)
         continue;
      labelled++;
      if(av[i] <= i)
         after = false;
      if(av[i] <= k)
        {
         known++;
         if(yk[i] != y[i] || ak[i] != av[i])
            stable = false;
        }
     }
   Check("teacher: a label is known after its bar", after && labelled > 1000, StringFormat("%d labels", labelled));
   Check("teacher: known labels ignore later bars", stable && known > 500, StringFormat("%d labels known at bar %d", known, k));
  }

void TestRidge(void)
  {
   CASQLTestRng rng(5);
   const int n = 3000;
   double wt[ASQ_LEARN_F];
   for(int j = 0; j < ASQ_LEARN_F; j++)
      wt[j] = (double)rng.Gauss() / 1048576.0;
   float X[];
   ArrayResize(X, n * ASQ_LEARN_F);
   CASQLearnStats st;
   for(int i = 0; i < n; i++)
     {
      double y = 0.5;
      for(int j = 0; j < ASQ_LEARN_F; j++)
        {
         X[i * ASQ_LEARN_F + j] = (j == 3) ? 0.0f : (float)((double)rng.Gauss() / 1048576.0);
         y += wt[j] * X[i * ASQ_LEARN_F + j];
        }
      y += 0.001 * (double)rng.Gauss() / 1048576.0;
      st.Add(X, i, y);
     }
   SASQLearnSolution sol;
   st.Solve(1e-9, sol);
   double err = 0.0;
   for(int j = 0; j < ASQ_LEARN_F; j++)
      if(j != 3)
         err = MathMax(err, MathAbs(sol.w[j] - wt[j]));
   const bool ok = sol.ok && err < 1e-3 && sol.w[3] == 0.0 && MathAbs(sol.bias - 0.5) < 1e-3;
   Check("ridge: recovers known weights", ok, StringFormat("max weight error %.2e, bias %.6f", err, sol.bias));
  }

void TestModelFiles(void)
  {
   SASQLearnModel m;
   ASQL_ModelReset(m);
   m.kind = ASQ_LEARN_KIND_LEARNED;
   m.teacher = 2;
   m.swingK = 12.0;
   m.lambda = 0.001;
   m.theta = 1.0;
   m.mode = 1;
   m.bias = 0.123456789012345;
   for(int j = 0; j < ASQ_LEARN_F; j++)
      m.w[j] = (j - 12) * 0.0123456789012345;
   m.scoreSD = 0.5123456789;
   m.timeframe = (int)PERIOD_H4;
   m.dataStart = D'2006.01.02 00:00';
   m.trainedUntil = D'2025.12.31 20:00';
   m.samples = 123456;
   m.oosSumR = 1.5;
   m.oosYears = 14;
   m.oosPositive = 11;

   const string file = "ASQ_Learn\\ASQ_SelfTest_H4_test.model";
   const bool saved = ASQL_SaveModel(file, "SELFTEST", m);
   SASQLearnModel b;
   string sym, err;
   const bool loaded = ASQL_LoadModel(file, b, sym, err);
   bool same = saved && loaded && sym == "SELFTEST" && b.kind == m.kind && b.teacher == m.teacher &&
               b.mode == m.mode && b.timeframe == m.timeframe && b.dataStart == m.dataStart &&
               b.trainedUntil == m.trainedUntil && b.samples == m.samples && b.oosYears == m.oosYears &&
               b.oosPositive == m.oosPositive;
   double maxRel = 0.0;
   for(int j = 0; j < ASQ_LEARN_F; j++)
      maxRel = MathMax(maxRel, MathAbs(b.w[j] - m.w[j]) / MathMax(MathAbs(m.w[j]), 1e-300));
   maxRel = MathMax(maxRel, MathAbs(b.bias - m.bias) / MathAbs(m.bias));
   maxRel = MathMax(maxRel, MathAbs(b.scoreSD - m.scoreSD) / m.scoreSD);
   same = same && maxRel < 1e-13;
   Check("model file: save then load", same, loaded ? StringFormat("max relative error %.1e", maxRel) : err);
   FileDelete(file, FILE_COMMON);

   const string mqh = "ASQ_Learn\\ASQ_SelfTest_model.mqh";
   string fn = "";
   const bool exported = ASQL_ExportModelMqh(mqh, "SELFTEST.x", m, fn);
   Check("model export as MQL5 code", exported && fn == "ASQL_Model_SELFTEST_x_H4" && FileIsExist(mqh, FILE_COMMON), fn);
   FileDelete(mqh, FILE_COMMON);
  }

void TestGoldenWalkForward(void)
  {
   MqlRates r[];
   const int n = ASQLT_MakeBars(GOLD_SEED, true, T_START, T_END, r);
   SASQLearnSettings s;
   ASQLT_Settings(s);
   CASQLearnEngine *eng = new CASQLearnEngine();
   const uint t0 = GetTickCount();
   const bool ran = eng.Prepare(r, n, s) && eng.Run(D'2026.01.01 00:00');
   const uint ms = GetTickCount() - t0;
   int rows = 0, candDiff = 0;
   double maxDiff = 0.0;
   const int ng = ArraySize(GOLD_YEARS);
   for(int k = 0; ran && k < eng.Segments(); k++)
     {
      if(eng.SegmentCandidate(k) < 0)
         continue;
      if(rows < ng)
        {
         if(eng.SegmentYear(k) != GOLD_YEARS[rows] || eng.SegmentCandidate(k) != GOLD_CANDS[rows])
            candDiff++;
         maxDiff = MathMax(maxDiff, MathAbs(eng.SegmentR(k) - GOLD_R[rows]) / MathMax(1.0, MathAbs(GOLD_R[rows])));
        }
      rows++;
     }
   Check("walk-forward: same years and models as Python", ran && rows == ng && candDiff == 0,
         StringFormat("%d rows (expected %d), %d different, %u ms", rows, ng, candDiff, ms));
   Check("walk-forward: same yearly results as Python", ran && rows == ng && maxDiff < 1e-6,
         StringFormat("max relative difference %.1e", maxDiff));
   Check("walk-forward: same test and live models", ran && eng.TestCandidate() == GOLD_TEST_CAND && eng.LiveCandidate() == GOLD_LIVE_CAND,
         StringFormat("test %s, live %s", ASQL_CandName(eng.TestCandidate()), ASQL_CandName(eng.LiveCandidate())));

   //--- EA side: replay the test model on a 3000-bar window at every holdout bar
   if(ran && eng.HasTestModel())
     {
      SASQLearnModel m;
      eng.GetTestModel(m);
      MqlRates w[];
      ArrayResize(w, 3000);
      float  X[];
      double atr[];
      int agree = 0, total = 0;
      for(int i = eng.HoldoutStart(); i < eng.DecisionEnd(); i++)
        {
         for(int q = 0; q < 3000; q++)
            w[q] = r[i - 2999 + q];
         ASQL_BuildFeatures(w, 3000, false, X, atr);
         int pos = 0;
         double sc = 0.0;
         for(int q = ASQ_LEARN_WARM; q < 3000; q++)
            pos = ASQL_ModelPosition(m, X, q, pos, sc);
         total++;
         if(pos == eng.TrackPosition(i))
            agree++;
        }
      Check("agent: window replay = engine decisions", total > 0 && agree >= total * 0.99,
            StringFormat("%d / %d holdout bars", agree, total));
     }
   delete eng;
  }

void TestChoiceUsesPastOnly(void)
  {
   MqlRates base[], other[], mix[];
   const int n = ASQLT_MakeBars(GOLD_SEED, true, T_START, T_END, base);
   ASQLT_MakeBars(4242, true, T_START, T_END, other);
   ASQLT_Splice(base, other, n, ASQLT_IndexBefore(base, n, D'2018.01.01 00:00'), mix);
   SASQLearnSettings s;
   ASQLT_Settings(s);
   CASQLearnEngine *a = new CASQLearnEngine();
   CASQLearnEngine *b = new CASQLearnEngine();
   const bool ran = a.Prepare(base, n, s) && a.Run(D'2026.01.01 00:00') &&
                    b.Prepare(mix, n, s) && b.Run(D'2026.01.01 00:00');
   bool same = ran && a.Segments() == b.Segments();
   int  checked = 0;
   for(int k = 0; same && k < a.Segments(); k++)
     {
      if(a.SegmentYear(k) > 2018)
         break;
      if(a.SegmentCandidate(k) >= 0)
         checked++;
      same = (a.SegmentCandidate(k) == b.SegmentCandidate(k));
      if(a.SegmentYear(k) < 2018)
         for(int c = 0; c < ASQ_LEARN_CANDS && same; c++)
           {
            double ra = 0.0, rb = 0.0;
            const bool oa = a.CandidateResult(c, k, ra);
            const bool ob = b.CandidateResult(c, k, rb);
            same = (oa == ob) && (ra == rb);
           }
     }
   Check("walk-forward: a year's choice ignores the future", same && checked >= 6,
         StringFormat("every bar from 2018 rewritten, %d choices up to 2018 unchanged", checked));
   delete a;
   delete b;
  }

void TestRandomWalk(void)
  {
   const ulong seeds[3] = {11, 12, 13};
   for(int q = 0; q < 3; q++)
     {
      MqlRates r[];
      const int n = ASQLT_MakeBars(seeds[q], false, T_START, D'2021.01.01 00:00', r);
      SASQLearnSettings s;
      ASQLT_Settings(s);
      CASQLearnEngine *eng = new CASQLearnEngine();
      const bool ran = eng.Prepare(r, n, s) && eng.Run(D'2020.01.01 00:00');
      int years = 0, positive = 0;
      const double t = ran ? ASQLT_TStat(eng, years, positive) : 99.0;
      Check(StringFormat("random walk %d: no edge found", (int)seeds[q]), ran && years >= 8 && t < 2.0,
            StringFormat("%d years, %d positive, t = %.2f", years, positive, t));
      delete eng;
     }
  }

void TestTrend(void)
  {
   MqlRates r[];
   const int n = ASQLT_MakeBars(GOLD_SEED, true, T_START, T_END, r);
   SASQLearnSettings s;
   ASQLT_Settings(s);
   CASQLearnEngine *eng = new CASQLearnEngine();
   const bool ran = eng.Prepare(r, n, s) && eng.Run(D'2026.01.01 00:00');
   int years = 0, positive = 0;
   const double t = ran ? ASQLT_TStat(eng, years, positive) : 0.0;
   Check("persistent trends: edge found", ran && years >= 12 && positive * 3 >= years * 2 && t > 2.0,
         StringFormat("%d years, %d positive, t = %.2f", years, positive, t));
   delete eng;
  }

void OnStart()
  {
   const uint t0 = GetTickCount();
   PrintFormat("=== ASQ Learn %s self-test ===", ASQ_LEARN_VERSION);
   TestGenerator();
   TestFeaturesCausal();
   TestFeaturesFiniteMemory();
   TestLabels();
   TestRidge();
   TestModelFiles();
   if(InpWalkForwardTests)
     {
      TestGoldenWalkForward();
      TestChoiceUsesPastOnly();
      TestRandomWalk();
      TestTrend();
     }
   const string summary = StringFormat("ASQ Learn self-test: %d passed, %d failed (%.1f s)", g_pass, g_fail,
                                       (GetTickCount() - t0) / 1000.0);
   Print(summary);
   Comment(summary);
  }
