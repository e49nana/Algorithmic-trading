//+------------------------------------------------------------------+
//|                                            ASQ_Learn_Engine.mqh  |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  Anchored yearly walk-forward with nested model selection.       |
//|                                                                  |
//|  96 candidates compete: 84 learned models (3 teachers x 4 ridge  |
//|  strengths x 7 threshold settings) and the 12 simple rules.      |
//|  For every calendar year Y:                                      |
//|   1. every learned model is fitted on labels known before Y      |
//|      (all history since the first bar: anchored window),         |
//|   2. every candidate trades Y: its out-of-sample result is kept, |
//|   3. the engine trades Y with the candidate whose PAST           |
//|      out-of-sample record (years before Y) is the best.          |
//|  Step 3 is the honest track record: model AND settings are       |
//|  chosen with past information only. The holdout (2026 by         |
//|  default) is the same step, done once at the end.                |
//+------------------------------------------------------------------+
#ifndef ASQ_LEARN_ENGINE_MQH
#define ASQ_LEARN_ENGINE_MQH

#include "ASQ_Learn_Model.mqh"

#define ASQ_LEARN_SOLS  12     // ASQ_LEARN_TEACHERS * ASQ_LEARN_LAMBDAS

enum ENUM_ASQ_LEARN_CRITERION
  {
   ASQ_LEARN_CRIT_TSTAT = 0,   // Consistency (mean / SD of yearly results)
   ASQ_LEARN_CRIT_SUM   = 1    // Total of yearly results
  };

struct SASQLearnSettings
  {
   double            spreadPts;      // cost per entry, in points
   double            point;          // symbol point
   int               minTrainYears;  // history required before the first test year
   int               minFolds;       // test years required before the engine trades
   int               criterion;      // ENUM_ASQ_LEARN_CRITERION
   bool              useTime;        // hour-of-day features
   int               minSamples;     // labels required to fit a model
  };

void ASQL_DefaultSettings(SASQLearnSettings &s)
  {
   s.spreadPts = 0.0;
   s.point = 0.00001;
   s.minTrainYears = 3;
   s.minFolds = 2;
   s.criterion = ASQ_LEARN_CRIT_TSTAT;
   s.useTime = false;
   s.minSamples = 1000;
  }

struct SASQLearnPerf
  {
   bool              ok;
   double            r;        // net result in ATR(100) units (comparable across decades)
   double            pts;      // net result in points (spread deducted)
   int               trades;
   int               wins;
  };

void ASQL_PerfReset(SASQLearnPerf &p)
  {
   p.ok = false;
   p.r = 0.0;
   p.pts = 0.0;
   p.trades = 0;
   p.wins = 0;
  }

//--- key figures of a run, for multi-symbol summaries (simple structure)
struct SASQLearnSummary
  {
   bool              ok;            // PrintReport() has been called
   int               years;         // out-of-sample years traded by the engine
   int               positive;
   double            sumR;
   double            tstat;
   double            ruleSumR;      // best past rule on the same years
   int               rulePositive;
   double            ruleT;
   bool              hasHold;
   double            holdR;
   double            holdPts;
   int               holdTrades;
   int               posCand;       // candidates positive over all test years
   int               validCand;
   int               changes;       // model changes between years
   int               verdict;       // 0 no data, 1 consistent, 2 weak, 3 no edge
   int               testCand;
   int               liveCand;
  };

string ASQL_VerdictText(const int v)
  {
   switch(v)
     {
      case 1:  return "Consistent out-of-sample edge. Confirm on the TEST rows and on other symbols.";
      case 2:  return "Positive but not consistent: treat as weak evidence, not as a method.";
      case 3:  return "No out-of-sample edge on this symbol / timeframe: do not trade it.";
     }
   return "No out-of-sample year: history too short.";
  }

string ASQL_VerdictShort(const int v)
  {
   switch(v)
     {
      case 1:  return "CONSISTENT";
      case 2:  return "WEAK";
      case 3:  return "NO EDGE";
     }
   return "NO DATA";
  }

int ASQL_Year(const datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   return d.year;
  }

string ASQL_CandName(const int c)
  {
   if(c < 0)
      return "-";
   if(c >= ASQ_LEARN_LEARNED)
      return "Rule " + ASQL_RuleName(c - ASQ_LEARN_LEARNED);
   const int t = c / ASQ_LEARN_CONFIGS;
   int li, mode;
   double theta;
   ASQL_DecodeConfig(c % ASQ_LEARN_CONFIGS, li, theta, mode);
   return StringFormat("Learned K%.0f L%g T%.2f %s", ASQL_SwingK(t), ASQL_Lambda(li), theta, (mode == 1) ? "hold" : "flat");
  }

//+------------------------------------------------------------------+
//| Engine                                                            |
//+------------------------------------------------------------------+
class CASQLearnEngine
  {
private:
   SASQLearnSettings m_set;
   int               m_n;
   datetime          m_time[];
   double            m_open[];
   double            m_atr[];
   float             m_X[];
   char              m_y[];                    // teacher t at offset t * n
   int               m_av[];
   int               m_ord[];
   int               m_ordLen[ASQ_LEARN_TEACHERS];
   int               m_ptr[ASQ_LEARN_TEACHERS];
   CASQLearnStats    m_st[ASQ_LEARN_TEACHERS];
   SASQLearnSolution m_sol[ASQ_LEARN_SOLS];
   double            m_sbuf[];                 // scores per solution on the current range
   int               m_bs;                     // first bar of the scored range
   int               m_blen;

   int               m_end;                    // decision bars are [ASQ_LEARN_WARM, m_end)
   int               m_hold;                   // first holdout bar (= m_end when none)
   int               m_nseg;
   int               m_segS[];
   int               m_segE[];
   bool              m_segFold[];
   bool              m_segHold[];

   SASQLearnPerf     m_res[];                  // candidate c, segment k at c * nseg + k
   SASQLearnPerf     m_hres[ASQ_LEARN_CANDS];  // whole holdout per candidate
   bool              m_hasHold;
   SASQLearnPerf     m_bh[];
   SASQLearnPerf     m_max[];
   SASQLearnPerf     m_track[];
   int               m_trackCand[];
   int               m_rulePick[];
   char              m_trackPos[];
   int               m_folds[];
   int               m_nfolds;

   SASQLearnSummary  m_sum;
   SASQLearnModel    m_test;
   SASQLearnModel    m_live;
   bool              m_hasTest;
   bool              m_hasLive;
   int               m_testCand;
   int               m_liveCand;
   bool              m_prepared;
   string            m_err;

   void              Feed(const int cut);
   bool              SolveAll(void);
   void              ScoreRange(const int s, const int e);
   void              SimRange(const int s, const int e, const int src, const int a, const int mode,
                              const double thr, const bool writeTrack, const int prev0,
                              SASQLearnPerf &out, int &lastPos);
   void              SimCand(const int c, const int s, const int e, const bool writeTrack, SASQLearnPerf &out);
   int               Choose(const bool withHold);
   int               BestRuleBefore(const int s);
   void              FillModel(const int c, const int cut, SASQLearnModel &m);
   double            Crit(const double &v[], const int m);
   int               EvalEnd(const int k) const { return MathMax(m_segS[k], m_segE[k] - 2); }

public:
                     CASQLearnEngine(void);
   bool              Prepare(const MqlRates &r[], const int n, const SASQLearnSettings &s);
   bool              Run(const datetime holdoutStart);
   string            Error(void) const { return m_err; }

   bool              HasTestModel(void) const { return m_hasTest; }
   bool              HasLiveModel(void) const { return m_hasLive; }
   void              GetTestModel(SASQLearnModel &m) const { m = m_test; }
   void              GetLiveModel(SASQLearnModel &m) const { m = m_live; }
   int               BarCount(void) const { return m_n; }
   datetime          FirstTime(void) const { return (m_n > 0) ? m_time[0] : 0; }
   datetime          LastTime(void) const { return (m_n > 0) ? m_time[m_n - 1] : 0; }

   //--- read-only access, used by reports and by ASQ_LearnSelfTest
   int               Segments(void) const { return m_nseg; }
   int               SegmentStart(const int k) const { return m_segS[k]; }
   int               SegmentYear(const int k) const { return ASQL_Year(m_time[m_segS[k]]); }
   bool              SegmentIsHoldout(const int k) const { return m_segHold[k]; }
   int               SegmentCandidate(const int k) const { return m_trackCand[k]; }
   double            SegmentR(const int k) const { return m_track[k].r; }
   bool              CandidateResult(const int c, const int k, double &r) const
     {
      r = m_res[c * m_nseg + k].r;
      return m_res[c * m_nseg + k].ok;
     }
   int               TestCandidate(void) const { return m_testCand; }
   int               LiveCandidate(void) const { return m_liveCand; }
   int               HoldoutStart(void) const { return m_hold; }
   int               DecisionEnd(void) const { return m_end; }
   int               TrackPosition(const int i) const { return (int)m_trackPos[i]; }

   void              PrintReport(const string symbol, const ENUM_TIMEFRAMES tf, string &summary);
   void              GetSummary(SASQLearnSummary &s) const { s = m_sum; }   // filled by PrintReport()
   bool              WriteCsv(const string symbol, const ENUM_TIMEFRAMES tf);
  };

CASQLearnEngine::CASQLearnEngine(void)
  {
   ASQL_DefaultSettings(m_set);
   m_n = 0;
   m_nseg = 0;
   m_nfolds = 0;
   m_bs = 0;
   m_blen = 0;
   m_end = 0;
   m_hold = 0;
   m_hasHold = false;
   m_hasTest = false;
   m_hasLive = false;
   m_testCand = -1;
   m_liveCand = -1;
   m_prepared = false;
   m_err = "";
   ASQL_ModelReset(m_test);
   ASQL_ModelReset(m_live);
   ZeroMemory(m_sum);
  }

//+------------------------------------------------------------------+
//| Features, teachers, availability order                            |
//+------------------------------------------------------------------+
bool CASQLearnEngine::Prepare(const MqlRates &r[], const int n, const SASQLearnSettings &s)
  {
   m_prepared = false;
   m_set = s;
   m_n = n;
   if(n < ASQ_LEARN_WARM + 500)
     {
      m_err = StringFormat("not enough bars (%d)", n);
      return false;
     }
   if(!ASQL_BuildFeatures(r, n, s.useTime, m_X, m_atr))
     {
      m_err = "feature build failed";
      return false;
     }
   ArrayResize(m_time, n);
   ArrayResize(m_open, n);
   for(int i = 0; i < n; i++)
     {
      m_time[i] = r[i].time;
      m_open[i] = r[i].open;
     }

   ArrayResize(m_y, ASQ_LEARN_TEACHERS * n);
   ArrayResize(m_av, ASQ_LEARN_TEACHERS * n);
   ArrayResize(m_ord, ASQ_LEARN_TEACHERS * n);
   char y[];
   int  av[];
   int  cnt[];
   ArrayResize(cnt, n + 1);
   for(int t = 0; t < ASQ_LEARN_TEACHERS; t++)
     {
      ASQL_SwingLabels(r, m_atr, n, ASQL_SwingK(t), ASQ_LEARN_WARM, y, av);
      const int off = t * n;
      for(int i = 0; i < n; i++)
        {
         m_y[off + i]  = y[i];
         m_av[off + i] = av[i];
        }
      //--- counting sort of the usable samples by the bar where their label is known
      ArrayInitialize(cnt, 0);
      for(int i = ASQ_LEARN_WARM; i < n; i++)
         if(y[i] != 0 && av[i] < n)
            cnt[av[i] + 1]++;
      for(int a = 1; a <= n; a++)
         cnt[a] += cnt[a - 1];
      int len = 0;
      for(int i = ASQ_LEARN_WARM; i < n; i++)
         if(y[i] != 0 && av[i] < n)
           {
            m_ord[off + cnt[av[i]]] = i;
            cnt[av[i]]++;
            len++;
           }
      m_ordLen[t] = len;
     }
   m_prepared = true;
   return true;
  }

//--- add every sample whose label is known before bar 'cut'
void CASQLearnEngine::Feed(const int cut)
  {
   for(int t = 0; t < ASQ_LEARN_TEACHERS; t++)
     {
      const int off = t * m_n;
      while(m_ptr[t] < m_ordLen[t])
        {
         const int i = m_ord[off + m_ptr[t]];
         if(m_av[off + i] >= cut)
            break;
         m_st[t].Add(m_X, i, (double)m_y[off + i]);
         m_ptr[t]++;
        }
     }
  }

bool CASQLearnEngine::SolveAll(void)
  {
   for(int t = 0; t < ASQ_LEARN_TEACHERS; t++)
      if(m_st[t].Count() < m_set.minSamples)
         return false;
   for(int t = 0; t < ASQ_LEARN_TEACHERS; t++)
      for(int li = 0; li < ASQ_LEARN_LAMBDAS; li++)
         m_st[t].Solve(ASQL_Lambda(li), m_sol[t * ASQ_LEARN_LAMBDAS + li]);
   return true;
  }

//--- scores of every solution on bars [s, e)
void CASQLearnEngine::ScoreRange(const int s, const int e)
  {
   m_bs = s;
   m_blen = e - s;
   ArrayResize(m_sbuf, ASQ_LEARN_SOLS * m_blen);
   for(int q = 0; q < ASQ_LEARN_SOLS; q++)
     {
      if(!m_sol[q].ok)
         continue;
      const int off = q * m_blen;
      for(int i = s; i < e; i++)
        {
         double v = m_sol[q].bias;
         const int b = i * ASQ_LEARN_F;
         for(int j = 0; j < ASQ_LEARN_F; j++)
            v += m_sol[q].w[j] * m_X[b + j];
         m_sbuf[off + i - s] = v;
        }
     }
  }

//+------------------------------------------------------------------+
//| Trade bars [s, e): decision at the close of i, filled at the open |
//| of i+1, held until the open of i+2. Spread paid on every entry.   |
//| src 0 learned (a = solution, thr = band), 1 rule a, 2 always long,|
//| 3 perfect trades of teacher a, 4 the engine track                 |
//+------------------------------------------------------------------+
void CASQLearnEngine::SimRange(const int s, const int e, const int src, const int a, const int mode,
                               const double thr, const bool writeTrack, const int prev0,
                               SASQLearnPerf &out, int &lastPos)
  {
   ASQL_PerfReset(out);
   out.ok = true;
   const double cost = m_set.spreadPts * m_set.point;
   int    p0 = prev0;
   double tp = 0.0;
   for(int i = s; i < e; i++)
     {
      int p = 0;
      switch(src)
        {
         case 0:
           {
            const double v = m_sbuf[a * m_blen + i - m_bs];
            if(v > thr)       p = 1;
            else if(v < -thr) p = -1;
            else              p = (mode == 1) ? p0 : 0;
            break;
           }
         case 1:  p = (int)MathRound(m_X[i * ASQ_LEARN_F + a]); break;
         case 2:  p = 1; break;
         case 3:  p = (int)m_y[a * m_n + i]; break;
         default: p = (int)m_trackPos[i]; break;
        }
      double c = 0.0;
      if(p != p0)
        {
         if(p0 != 0)
           {
            out.trades++;
            if(tp > 0.0)
               out.wins++;
           }
         tp = 0.0;
         if(p != 0)
            c = cost;
        }
      const double mv = p * (m_open[i + 2] - m_open[i + 1]) - c;
      if(m_atr[i] > 0.0)
         out.r += mv / m_atr[i];
      out.pts += mv / m_set.point;
      tp += mv;
      p0 = p;
      if(writeTrack)
         m_trackPos[i] = (char)p;
     }
   if(p0 != 0)
     {
      out.trades++;
      if(tp > 0.0)
         out.wins++;
     }
   lastPos = p0;
  }

//--- candidate c on [s, e); learned candidates need ScoreRange(s, e) first
void CASQLearnEngine::SimCand(const int c, const int s, const int e, const bool writeTrack, SASQLearnPerf &out)
  {
   int last = 0;
   if(c >= ASQ_LEARN_LEARNED)
     {
      SimRange(s, e, 1, c - ASQ_LEARN_LEARNED, 1, 0.0, writeTrack, 0, out, last);
      return;
     }
   const int t = c / ASQ_LEARN_CONFIGS;
   int li, mode;
   double theta;
   ASQL_DecodeConfig(c % ASQ_LEARN_CONFIGS, li, theta, mode);
   const int q = t * ASQ_LEARN_LAMBDAS + li;
   if(!m_sol[q].ok)
     {
      ASQL_PerfReset(out);
      return;
     }
   SimRange(s, e, 0, q, mode, theta * m_sol[q].sd, writeTrack, 0, out, last);
  }

double CASQLearnEngine::Crit(const double &v[], const int m)
  {
   if(m <= 0)
      return -DBL_MAX;
   double sum = 0.0;
   for(int k = 0; k < m; k++)
      sum += v[k];
   if(m_set.criterion == ASQ_LEARN_CRIT_SUM || m < 2)
      return sum;
   const double mean = sum / m;
   double ss = 0.0;
   for(int k = 0; k < m; k++)
      ss += (v[k] - mean) * (v[k] - mean);
   const double sd = MathSqrt(ss / (m - 1));
   return mean / MathMax(sd, 1e-9) * MathSqrt((double)m);
  }

//--- best candidate on the past folds (and the holdout when withHold)
int CASQLearnEngine::Choose(const bool withHold)
  {
   if(m_nfolds < m_set.minFolds)
      return -1;
   double v[];
   ArrayResize(v, m_nfolds + 1);
   int    best = -1;
   double bv = -DBL_MAX;
   for(int c = 0; c < ASQ_LEARN_CANDS; c++)
     {
      int  m = 0;
      bool ok = true;
      for(int f = 0; f < m_nfolds; f++)
        {
         const SASQLearnPerf p = m_res[c * m_nseg + m_folds[f]];
         if(!p.ok)
           {
            ok = false;
            break;
           }
         v[m] = p.r;
         m++;
        }
      if(!ok)
         continue;
      if(withHold && m_hasHold)
        {
         if(!m_hres[c].ok)
            continue;
         v[m] = m_hres[c].r;
         m++;
        }
      const double cv = Crit(v, m);
      if(cv > bv)
        {
         bv = cv;
         best = c;
        }
     }
   return best;
  }

//--- the old method done honestly: the rule with the best result before bar s
int CASQLearnEngine::BestRuleBefore(const int s)
  {
   int    best = 0;
   double bv = -DBL_MAX;
   for(int r = 0; r < ASQ_LEARN_RULES; r++)
     {
      const int c = ASQ_LEARN_LEARNED + r;
      double v = 0.0;
      for(int k = 0; k < m_nseg; k++)
         if(m_segE[k] <= s)
            v += m_res[c * m_nseg + k].r;
      if(v > bv)
        {
         bv = v;
         best = r;
        }
     }
   return best;
  }

void CASQLearnEngine::FillModel(const int c, const int cut, SASQLearnModel &m)
  {
   ASQL_ModelReset(m);
   m.useTime = m_set.useTime ? 1 : 0;
   m.dataStart = m_time[0];
   m.trainedUntil = m_time[MathMin(cut, m_n) - 1];      // open time of the last bar it could use
   if(c >= ASQ_LEARN_LEARNED)
     {
      m.kind = ASQ_LEARN_KIND_RULE;
      m.rule = c - ASQ_LEARN_LEARNED;
     }
   else
     {
      const int t = c / ASQ_LEARN_CONFIGS;
      int li, mode;
      double theta;
      ASQL_DecodeConfig(c % ASQ_LEARN_CONFIGS, li, theta, mode);
      const int q = t * ASQ_LEARN_LAMBDAS + li;
      m.kind = ASQ_LEARN_KIND_LEARNED;
      m.teacher = t;
      m.swingK = ASQL_SwingK(t);
      m.lambda = ASQL_Lambda(li);
      m.theta = theta;
      m.mode = mode;
      m.bias = m_sol[q].bias;
      for(int j = 0; j < ASQ_LEARN_F; j++)
         m.w[j] = m_sol[q].w[j];
      m.scoreSD = m_sol[q].sd;
      m.samples = m_st[t].Count();
     }
   //--- the evidence behind the choice: its out-of-sample years
   for(int f = 0; f < m_nfolds; f++)
     {
      const SASQLearnPerf p = m_res[c * m_nseg + m_folds[f]];
      m.oosSumR += p.r;
      m.oosYears++;
      if(p.r > 0.0)
         m.oosPositive++;
     }
  }

//+------------------------------------------------------------------+
//| The walk-forward                                                  |
//+------------------------------------------------------------------+
bool CASQLearnEngine::Run(const datetime holdoutStart)
  {
   if(!m_prepared)
     {
      m_err = "Prepare() first";
      return false;
     }
   const int n = m_n;
   m_end = n - 2;
   m_hold = m_end;
   for(int i = ASQ_LEARN_WARM; i < m_end; i++)
      if(m_time[i] >= holdoutStart)
        {
         m_hold = i;
         break;
        }

   //--- segments: calendar years, plus a cut at the holdout
   ArrayResize(m_segS, 0);
   ArrayResize(m_segE, 0);
   m_nseg = 0;
   int s0 = ASQ_LEARN_WARM;
   for(int i = ASQ_LEARN_WARM + 1; i <= m_end; i++)
     {
      const bool cut = (i == m_end) || (i == m_hold) || (ASQL_Year(m_time[i]) != ASQL_Year(m_time[i - 1]));
      if(!cut)
         continue;
      ArrayResize(m_segS, m_nseg + 1);
      ArrayResize(m_segE, m_nseg + 1);
      m_segS[m_nseg] = s0;
      m_segE[m_nseg] = i;
      m_nseg++;
      s0 = i;
     }
   ArrayResize(m_segFold, m_nseg);
   ArrayResize(m_segHold, m_nseg);
   const double minSecs = m_set.minTrainYears * 365.25 * 86400.0;
   for(int k = 0; k < m_nseg; k++)
     {
      m_segHold[k] = (m_segS[k] >= m_hold);
      m_segFold[k] = !m_segHold[k] && ((double)(m_time[m_segS[k]] - m_time[ASQ_LEARN_WARM]) >= minSecs);
     }

   //--- result tables
   ArrayResize(m_res, ASQ_LEARN_CANDS * m_nseg);
   for(int q = 0; q < ASQ_LEARN_CANDS * m_nseg; q++)
      ASQL_PerfReset(m_res[q]);
   for(int c = 0; c < ASQ_LEARN_CANDS; c++)
      ASQL_PerfReset(m_hres[c]);
   ArrayResize(m_bh, m_nseg);
   ArrayResize(m_max, m_nseg);
   ArrayResize(m_track, m_nseg);
   ArrayResize(m_trackCand, m_nseg);
   ArrayResize(m_rulePick, m_nseg);
   ArrayInitialize(m_trackCand, -1);
   ArrayInitialize(m_rulePick, -1);
   ArrayResize(m_trackPos, n);
   ArrayInitialize(m_trackPos, (char)0);
   ArrayResize(m_folds, m_nseg);
   m_nfolds = 0;
   m_hasHold = false;
   m_hasTest = false;
   m_hasLive = false;
   m_testCand = -1;
   m_liveCand = -1;

   //--- rules and references need no training: every segment
   int last = 0;
   for(int k = 0; k < m_nseg; k++)
     {
      //--- evidence stops 2 bars before the segment end: its last result is realised on the
      //--- next segment's first bars, which the choice for that segment must not see
      for(int r = 0; r < ASQ_LEARN_RULES; r++)
         SimRange(m_segS[k], EvalEnd(k), 1, r, 1, 0.0, false, 0, m_res[(ASQ_LEARN_LEARNED + r) * m_nseg + k], last);
      SimRange(m_segS[k], m_segE[k], 2, 0, 1, 0.0, false, 0, m_bh[k], last);
      SimRange(m_segS[k], m_segE[k], 3, 1, 1, 0.0, false, 0, m_max[k], last);
     }

   for(int t = 0; t < ASQ_LEARN_TEACHERS; t++)
     {
      m_st[t].Reset();
      m_ptr[t] = 0;
     }

   //--- yearly folds
   for(int k = 0; k < m_nseg; k++)
     {
      if(!m_segFold[k])
         continue;
      const int s = m_segS[k];
      const int e = m_segE[k];
      Feed(s);
      if(!SolveAll())
         continue;
      ScoreRange(s, e);
      for(int c = 0; c < ASQ_LEARN_LEARNED; c++)
         SimCand(c, s, EvalEnd(k), false, m_res[c * m_nseg + k]);
      m_rulePick[k] = BestRuleBefore(s);
      const int pick = Choose(false);
      if(pick >= 0)
        {
         SimCand(pick, s, e, true, m_track[k]);
         m_trackCand[k] = pick;
        }
      m_folds[m_nfolds] = k;
      m_nfolds++;
     }

   //--- holdout: trained on everything known before it, chosen on the folds only
   if(m_hold < m_end)
     {
      Feed(m_hold);
      if(SolveAll())
        {
         ScoreRange(m_hold, m_end);
         for(int c = 0; c < ASQ_LEARN_CANDS; c++)
            SimCand(c, m_hold, m_end, false, m_hres[c]);
         m_hasHold = true;
         const int pick = Choose(false);
         if(pick >= 0)
           {
            SASQLearnPerf tmp;
            SimCand(pick, m_hold, m_end, true, tmp);
            FillModel(pick, m_hold, m_test);
            m_hasTest = true;
            m_testCand = pick;
           }
        }
      const int rp = BestRuleBefore(m_hold);
      for(int k = 0; k < m_nseg; k++)
         if(m_segHold[k])
           {
            m_rulePick[k] = rp;
            m_trackCand[k] = m_testCand;
           }
     }

   //--- live model: every label known today, chosen on folds + holdout
   Feed(n);
   if(SolveAll())
     {
      const int pick = Choose(true);
      if(pick >= 0)
        {
         FillModel(pick, n, m_live);
         m_hasLive = true;
         m_liveCand = pick;
        }
     }

   //--- the engine track as one continuous account, split by segment
   int prev = 0;
   for(int k = 0; k < m_nseg; k++)
      SimRange(m_segS[k], m_segE[k], 4, 0, 1, 0.0, false, prev, m_track[k], prev);

   if(!m_hasLive)
      m_err = StringFormat("not enough history: %d test years, %d needed (history starts %s)",
                           m_nfolds, m_set.minFolds, TimeToString(m_time[0], TIME_DATE));
   return true;
  }

//+------------------------------------------------------------------+
//| Report                                                            |
//+------------------------------------------------------------------+
void CASQLearnEngine::PrintReport(const string symbol, const ENUM_TIMEFRAMES tf, string &summary)
  {
   PrintFormat("=== ASQ Learn %s | %s %s | %d bars %s -> %s | spread %.0f pts ===",
               ASQ_LEARN_VERSION, symbol, ASQL_TfName(tf), m_n,
               TimeToString(m_time[0], TIME_DATE), TimeToString(m_time[m_n - 1], TIME_DATE), m_set.spreadPts);
   Print("R = net result in ATR(100) units (comparable across decades); pts = net points, spread deducted.");
   Print("Year  | ENGINE  R      pts  trades win% chosen model                  || BEST PAST RULE  R  rule          || BUY&HOLD R | PERFECT R");

   double eng[], rul[];
   ArrayResize(eng, m_nseg);
   ArrayResize(rul, m_nseg);
   int    m = 0;
   int    engPos = 0;
   int    rulPos = 0;
   int    changes = 0;
   int    prevCand = -2;
   for(int k = 0; k < m_nseg; k++)
     {
      if(m_trackCand[k] < 0)
         continue;
      const SASQLearnPerf tr = m_track[k];
      const int rp = m_rulePick[k];
      const double rr = (rp >= 0) ? m_res[(ASQ_LEARN_LEARNED + rp) * m_nseg + k].r : 0.0;
      const string tag = m_segHold[k] ? "TEST" : "    ";
      PrintFormat("%d %s | %+7.1f %+8.0f %6d %3.0f%% %-30s || %+7.1f  %-13s || %+8.1f | %+8.1f",
                  ASQL_Year(m_time[m_segS[k]]), tag, tr.r, tr.pts, tr.trades,
                  (tr.trades > 0) ? 100.0 * tr.wins / tr.trades : 0.0,
                  ASQL_CandName(m_trackCand[k]), rr, (rp >= 0) ? ASQL_RuleName(rp) : "-",
                  m_bh[k].r, m_max[k].r);
      if(!m_segHold[k])
        {
         eng[m] = tr.r;
         rul[m] = rr;
         m++;
         if(tr.r > 0.0) engPos++;
         if(rr > 0.0)   rulPos++;
         if(prevCand != -2 && m_trackCand[k] != prevCand)
            changes++;
         prevCand = m_trackCand[k];
        }
     }

   double es = 0.0, rs = 0.0;
   for(int q = 0; q < m; q++)
     {
      es += eng[q];
      rs += rul[q];
     }
   const int sv = m_set.criterion;
   m_set.criterion = ASQ_LEARN_CRIT_TSTAT;
   const double et = (m >= 2) ? Crit(eng, m) : 0.0;
   const double rt = (m >= 2) ? Crit(rul, m) : 0.0;
   m_set.criterion = sv;

   //--- robustness: how many candidates are positive over all test years
   int posC = 0, valC = 0;
   for(int c = 0; c < ASQ_LEARN_CANDS; c++)
     {
      double tot = 0.0;
      bool ok = (m_nfolds > 0);
      for(int f = 0; f < m_nfolds; f++)
        {
         const SASQLearnPerf p = m_res[c * m_nseg + m_folds[f]];
         if(!p.ok) { ok = false; break; }
         tot += p.r;
        }
      if(!ok) continue;
      valC++;
      if(tot > 0.0) posC++;
     }

   SASQLearnPerf hold;
   ASQL_PerfReset(hold);
   for(int k = 0; k < m_nseg; k++)
      if(m_segHold[k] && m_trackCand[k] >= 0)
        {
         hold.ok = true;
         hold.r += m_track[k].r;
         hold.pts += m_track[k].pts;
         hold.trades += m_track[k].trades;
         hold.wins += m_track[k].wins;
        }

   int vcode = 3;
   if(m == 0)
      vcode = 0;
   else if(et >= 2.0 && engPos * 3 >= m * 2)
      vcode = 1;
   else if(es > 0.0)
      vcode = 2;
   const string verdict = ASQL_VerdictText(vcode);

   m_sum.ok = true;
   m_sum.years = m;
   m_sum.positive = engPos;
   m_sum.sumR = es;
   m_sum.tstat = et;
   m_sum.ruleSumR = rs;
   m_sum.rulePositive = rulPos;
   m_sum.ruleT = rt;
   m_sum.hasHold = hold.ok;
   m_sum.holdR = hold.r;
   m_sum.holdPts = hold.pts;
   m_sum.holdTrades = hold.trades;
   m_sum.posCand = posC;
   m_sum.validCand = valC;
   m_sum.changes = changes;
   m_sum.verdict = vcode;
   m_sum.testCand = m_hasTest ? m_testCand : -1;
   m_sum.liveCand = m_hasLive ? m_liveCand : -1;

   summary = StringFormat(
                "ASQ Learn %s | %s %s\n"
                "History %s -> %s (%d bars)\n"
                "Out-of-sample years %d: engine %+.1f R (%d positive, t %.2f) | best past rule %+.1f R (%d positive, t %.2f)\n"
                "Holdout from %s: %s\n"
                "Candidates positive over all test years: %d / %d | model changes: %d\n"
                "%s\n"
                "Test model : %s\n"
                "Live model : %s",
                ASQ_LEARN_VERSION, symbol, ASQL_TfName(tf),
                TimeToString(m_time[0], TIME_DATE), TimeToString(m_time[m_n - 1], TIME_DATE), m_n,
                m, es, engPos, et, rs, rulPos, rt,
                (m_hold < m_end) ? TimeToString(m_time[m_hold], TIME_DATE) : "-",
                hold.ok ? StringFormat("%+.1f R, %+.0f pts, %d trades", hold.r, hold.pts, hold.trades) : "none",
                posC, valC, changes, verdict,
                m_hasTest ? ASQL_CandName(m_testCand) : "none",
                m_hasLive ? ASQL_CandName(m_liveCand) : "none");
   Print(summary);
  }

bool CASQLearnEngine::WriteCsv(const string symbol, const ENUM_TIMEFRAMES tf)
  {
   FolderCreate("ASQ_Learn", FILE_COMMON);
   const string base = "ASQ_Learn\\" + symbol + "_" + ASQL_TfName(tf);
   int h = FileOpen(base + "_years.csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE)
      return false;
   FileWriteString(h, "year;segment;engine_R;engine_pts;engine_trades;engine_wins;engine_model;rule_R;rule;buyhold_R;perfect_R\r\n");
   for(int k = 0; k < m_nseg; k++)
     {
      const int rp = m_rulePick[k];
      FileWriteString(h, StringFormat("%d;%s;%.3f;%.1f;%d;%d;%s;%.3f;%s;%.3f;%.3f\r\n",
                                      ASQL_Year(m_time[m_segS[k]]),
                                      m_segHold[k] ? "test" : (m_segFold[k] ? "fold" : "train_only"),
                                      m_track[k].r, m_track[k].pts, m_track[k].trades, m_track[k].wins,
                                      ASQL_CandName(m_trackCand[k]),
                                      (rp >= 0) ? m_res[(ASQ_LEARN_LEARNED + rp) * m_nseg + k].r : 0.0,
                                      (rp >= 0) ? ASQL_RuleName(rp) : "-",
                                      m_bh[k].r, m_max[k].r));
     }
   FileClose(h);

   h = FileOpen(base + "_candidates.csv", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE)
      return false;
   FileWriteString(h, "candidate;test_years;sum_R;positive_years;tstat;holdout_R;holdout_pts\r\n");
   double v[];
   ArrayResize(v, m_nfolds + 1);
   for(int c = 0; c < ASQ_LEARN_CANDS; c++)
     {
      int m = 0, pos = 0;
      double sum = 0.0;
      bool ok = true;
      for(int f = 0; f < m_nfolds; f++)
        {
         const SASQLearnPerf p = m_res[c * m_nseg + m_folds[f]];
         if(!p.ok) { ok = false; break; }
         v[m] = p.r;
         m++;
         sum += p.r;
         if(p.r > 0.0) pos++;
        }
      if(!ok)
         continue;
      const int sv = m_set.criterion;
      m_set.criterion = ASQ_LEARN_CRIT_TSTAT;
      const double ts = Crit(v, m);
      m_set.criterion = sv;
      FileWriteString(h, StringFormat("%s;%d;%.3f;%d;%.3f;%s;%s\r\n", ASQL_CandName(c), m, sum, pos, ts,
                                      m_hres[c].ok ? StringFormat("%.3f", m_hres[c].r) : "",
                                      m_hres[c].ok ? StringFormat("%.1f", m_hres[c].pts) : ""));
     }
   FileClose(h);
   return true;
  }

#endif
