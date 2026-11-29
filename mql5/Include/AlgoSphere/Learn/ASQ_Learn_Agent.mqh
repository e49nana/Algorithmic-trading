//+------------------------------------------------------------------+
//|                                             ASQ_Learn_Agent.mqh  |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  What an EA uses. One object, two ways to get a model:           |
//|                                                                  |
//|   FILE : loads the model saved by the ASQ_LearnLab script        |
//|          (learned on the whole history of the terminal).         |
//|          InitFromModel() takes the same model compiled into the  |
//|          EA (exported .mqh): the way for Market products.        |
//|   SELF : learns inside the EA on the history it can see, and     |
//|          learns again every N months. In the Strategy Tester     |
//|          this is a true walk-forward: at every date the EA only  |
//|          knows the past. Start the test early (the tester only   |
//|          gives about one year of history before the start date). |
//|                                                                  |
//|  Call Update() on every tick; it works once per new bar of the   |
//|  agent timeframe (which can differ from the chart timeframe).    |
//|  Direction(): +1 long, -1 short, 0 flat / not ready.             |
//+------------------------------------------------------------------+
#ifndef ASQ_LEARN_AGENT_MQH
#define ASQ_LEARN_AGENT_MQH

#include "ASQ_Learn_Engine.mqh"

enum ENUM_ASQ_LEARN_SOURCE
  {
   ASQ_LEARN_SOURCE_FILE = 0,   // Model file from ASQ_LearnLab
   ASQ_LEARN_SOURCE_SELF = 1    // Learn inside the EA (walk-forward)
  };

class CASQLearnAgent
  {
private:
   string            m_sym;
   ENUM_TIMEFRAMES   m_tf;
   SASQLearnModel    m_model;
   bool              m_ready;
   bool              m_self;
   SASQLearnSettings m_set;
   int               m_relearnMonths;
   int               m_maxBars;
   datetime          m_nextLearn;
   datetime          m_lastBar;
   int               m_window;
   int               m_dir;
   double            m_strength;
   string            m_status;
   int               m_learnCount;

   bool              Relearn(const datetime bar);
   bool              Decide(void);
   datetime          AddMonths(const datetime t, const int months) const;

public:
                     CASQLearnAgent(void);
   bool              InitFromFile(const string symbol, const ENUM_TIMEFRAMES tf, const string file);
   bool              InitFromModel(const string symbol, const ENUM_TIMEFRAMES tf, const SASQLearnModel &m);
   bool              InitSelfLearning(const string symbol, const ENUM_TIMEFRAMES tf, const SASQLearnSettings &s,
                                      const int relearnMonths, const int maxBars);
   bool              Update(void);

   int               Direction(void) const { return m_dir; }
   double            Strength(void) const { return m_strength; }   // score in SD units (learned) or +-1 (rule)
   bool              Ready(void) const { return m_ready; }
   string            Status(void) const { return m_status; }
   string            ModelName(void) const { return ASQL_ModelName(m_model); }
   int               LearnCount(void) const { return m_learnCount; }
   void              GetModel(SASQLearnModel &m) const { m = m_model; }
   void              SetWindow(const int bars) { m_window = MathMax(bars, ASQ_LEARN_WARM + 500); }
  };

CASQLearnAgent::CASQLearnAgent(void)
  {
   m_sym = "";
   m_tf = PERIOD_H1;
   ASQL_ModelReset(m_model);
   m_ready = false;
   m_self = false;
   ASQL_DefaultSettings(m_set);
   m_relearnMonths = 3;
   m_maxBars = 0;
   m_nextLearn = 0;
   m_lastBar = 0;
   m_window = 3000;
   m_dir = 0;
   m_strength = 0.0;
   m_status = "not initialised";
   m_learnCount = 0;
  }

bool CASQLearnAgent::InitFromFile(const string symbol, const ENUM_TIMEFRAMES tf, const string file)
  {
   m_sym = symbol;
   m_tf = (tf == PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)Period() : tf;
   m_self = false;
   m_ready = false;
   string fileSym, err;
   if(!ASQL_LoadModel(file, m_model, fileSym, err))
     {
      m_status = "model error: " + err;
      return false;
     }
   if(m_model.timeframe != (int)m_tf)
     {
      m_status = StringFormat("model error: learned on %s, agent runs on %s",
                              ASQL_TfName((ENUM_TIMEFRAMES)m_model.timeframe), ASQL_TfName(m_tf));
      ASQL_ModelReset(m_model);
      return false;
     }
   if(fileSym != symbol)
      PrintFormat("ASQ Learn: model learned on %s, used on %s", fileSym, symbol);
   m_ready = true;
   m_status = StringFormat("model %s, learned until %s", ASQL_ModelName(m_model), TimeToString(m_model.trainedUntil, TIME_DATE));
   return true;
  }

//--- model compiled into the EA (see ASQL_ExportModelMqh): the way for Market products
bool CASQLearnAgent::InitFromModel(const string symbol, const ENUM_TIMEFRAMES tf, const SASQLearnModel &m)
  {
   m_sym = symbol;
   m_tf = (tf == PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)Period() : tf;
   m_self = false;
   m_ready = false;
   m_model = m;
   if(m_model.kind == ASQ_LEARN_KIND_NONE || (m_model.kind == ASQ_LEARN_KIND_LEARNED && m_model.scoreSD <= 0.0))
     {
      m_status = "model error: empty model";
      return false;
     }
   if(m_model.timeframe != (int)m_tf)
     {
      m_status = StringFormat("model error: learned on %s, agent runs on %s",
                              ASQL_TfName((ENUM_TIMEFRAMES)m_model.timeframe), ASQL_TfName(m_tf));
      return false;
     }
   m_ready = true;
   m_status = StringFormat("model %s, learned until %s", ASQL_ModelName(m_model), TimeToString(m_model.trainedUntil, TIME_DATE));
   return true;
  }

bool CASQLearnAgent::InitSelfLearning(const string symbol, const ENUM_TIMEFRAMES tf, const SASQLearnSettings &s,
                                      const int relearnMonths, const int maxBars)
  {
   m_sym = symbol;
   m_tf = (tf == PERIOD_CURRENT) ? (ENUM_TIMEFRAMES)Period() : tf;
   m_self = true;
   m_ready = false;
   m_set = s;
   m_relearnMonths = MathMax(relearnMonths, 1);
   m_maxBars = MathMax(maxBars, 0);
   m_nextLearn = 0;
   ASQL_ModelReset(m_model);
   m_status = "self-learning: waiting for the first bar";
   return true;
  }

datetime CASQLearnAgent::AddMonths(const datetime t, const int months) const
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   const int m0 = (d.mon - 1) + months;
   d.year += m0 / 12;
   d.mon = m0 % 12 + 1;
   d.day = 1;
   d.hour = 0;
   d.min = 0;
   d.sec = 0;
   return StructToTime(d);
  }

bool CASQLearnAgent::Relearn(const datetime bar)
  {
   int cnt = Bars(m_sym, m_tf) - 1;
   if(m_maxBars > 0 && cnt > m_maxBars)
      cnt = m_maxBars;
   if(cnt < ASQ_LEARN_WARM + 500)
     {
      m_status = StringFormat("self-learning: %d bars available, more history needed", MathMax(cnt, 0));
      m_nextLearn = AddMonths(bar, 1);
      return false;
     }
   MqlRates r[];
   const int got = CopyRates(m_sym, m_tf, 1, cnt, r);
   if(got < ASQ_LEARN_WARM + 500)
     {
      m_status = "self-learning: history not ready";
      return false;                                   // retry on the next bar
     }
   const uint t0 = GetTickCount();
   CASQLearnEngine *eng = new CASQLearnEngine();
   if(eng == NULL)
     {
      m_status = "self-learning: out of memory";
      return false;
     }
   bool ok = eng.Prepare(r, got, m_set);
   if(ok)
     {
      eng.Run(D'3000.01.01 00:00');
      ok = eng.HasLiveModel();
     }
   if(!ok)
     {
      m_status = "self-learning: " + eng.Error();
      m_nextLearn = AddMonths(bar, 1);
      delete eng;
      return false;
     }
   SASQLearnModel m;
   eng.GetLiveModel(m);
   delete eng;
   m.timeframe = (int)m_tf;
   m_model = m;
   m_ready = true;
   m_learnCount++;
   m_nextLearn = AddMonths(bar, m_relearnMonths);
   m_status = StringFormat("learned #%d on %s: %s (%d test years, %d positive)", m_learnCount,
                           TimeToString(bar, TIME_DATE), ASQL_ModelName(m_model), m_model.oosYears, m_model.oosPositive);
   PrintFormat("ASQ Learn: %s | %d bars since %s | %u ms", m_status, got,
               TimeToString(r[0].time, TIME_DATE), GetTickCount() - t0);
   return true;
  }

bool CASQLearnAgent::Decide(void)
  {
   MqlRates r[];
   const int got = CopyRates(m_sym, m_tf, 1, m_window, r);
   if(got < ASQ_LEARN_WARM + 50)
     {
      m_status = "waiting for history";
      return false;
     }
   float  X[];
   double atr[];
   if(!ASQL_BuildFeatures(r, got, m_model.useTime == 1, X, atr))
      return false;
   //--- replay the window so the band rule starts from the right position
   int    pos = 0;
   double sc = 0.0;
   for(int i = ASQ_LEARN_WARM; i < got; i++)
      pos = ASQL_ModelPosition(m_model, X, i, pos, sc);
   m_dir = pos;
   if(m_model.kind == ASQ_LEARN_KIND_LEARNED && m_model.scoreSD > 0.0)
      m_strength = sc / m_model.scoreSD;
   else
      m_strength = (double)pos;
   return true;
  }

bool CASQLearnAgent::Update(void)
  {
   if(m_sym == "")
      return false;
   const datetime bar = iTime(m_sym, m_tf, 0);
   if(bar == 0 || bar == m_lastBar)
      return false;
   if(m_self && (m_nextLearn == 0 || bar >= m_nextLearn))
      Relearn(bar);
   if(!m_ready)
     {
      m_dir = 0;
      m_strength = 0.0;
      m_lastBar = bar;
      return true;
     }
   if(!Decide())
      return false;                                    // retry on the next tick
   m_lastBar = bar;
   return true;
  }

#endif
