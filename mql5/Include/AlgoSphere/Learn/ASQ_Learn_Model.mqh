//+------------------------------------------------------------------+
//|                                             ASQ_Learn_Model.mqh  |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  Ridge regression learned from running sums (sufficient          |
//|  statistics): adding a year of data costs one pass, solving for  |
//|  a new regularisation costs a 25 x 25 system. This is what makes |
//|  a year-by-year walk-forward over 25+ years affordable, in the   |
//|  script and inside an EA.                                        |
//|                                                                  |
//|  A model is either LEARNED (weights + threshold) or a RULE (one  |
//|  of the 12 rule signals). Models are saved as plain text in      |
//|  Common\Files\ASQ_Learn\ so the tester agents can read them.     |
//+------------------------------------------------------------------+
#ifndef ASQ_LEARN_MODEL_MQH
#define ASQ_LEARN_MODEL_MQH

#include "ASQ_Learn_Teacher.mqh"

#define ASQ_LEARN_LAMBDAS   4
#define ASQ_LEARN_CONFIGS   28     // 4 lambdas x 7 threshold settings
#define ASQ_LEARN_LEARNED   84     // 3 teachers x 28 configs
#define ASQ_LEARN_CANDS     96     // 84 learned models + 12 rules
#define ASQ_LEARN_FF        625    // ASQ_LEARN_F * ASQ_LEARN_F

enum ENUM_ASQ_LEARN_KIND
  {
   ASQ_LEARN_KIND_NONE    = 0,   // No model
   ASQ_LEARN_KIND_LEARNED = 1,   // Learned linear model
   ASQ_LEARN_KIND_RULE    = 2    // Simple rule
  };

//--- ridge strength, in correlation units (1.0 = strong shrinkage)
double ASQL_Lambda(const int li)
  {
   if(li == 0) return 0.001;
   if(li == 1) return 0.01;
   if(li == 2) return 0.1;
   return 1.0;
  }

//--- config 0..27 -> lambda index, threshold (in score SD), mode (1 hold, 0 flat)
void ASQL_DecodeConfig(const int cfg, int &li, double &theta, int &mode)
  {
   li = cfg / 7;
   const int r = cfg % 7;
   switch(r)
     {
      case 0:  theta = 0.0;  mode = 1; break;
      case 1:  theta = 0.25; mode = 1; break;
      case 2:  theta = 0.25; mode = 0; break;
      case 3:  theta = 0.5;  mode = 1; break;
      case 4:  theta = 0.5;  mode = 0; break;
      case 5:  theta = 1.0;  mode = 1; break;
      default: theta = 1.0;  mode = 0; break;
     }
  }

//+------------------------------------------------------------------+
//| A trained model. Simple structure: copied with '='.               |
//+------------------------------------------------------------------+
struct SASQLearnModel
  {
   int               kind;          // ENUM_ASQ_LEARN_KIND
   int               rule;          // rule index when kind = RULE
   int               teacher;       // teacher index when kind = LEARNED
   double            swingK;        // teacher scale (ATR multiples)
   double            lambda;        // ridge strength
   double            theta;         // threshold in score standard deviations
   int               mode;          // 1 = hold position inside the band, 0 = go flat
   double            bias;          // score = bias + sum(w * x)
   double            w[ASQ_LEARN_F];
   double            scoreSD;       // standard deviation of the score on training data
   int               useTime;       // hour features used (0/1)
   int               timeframe;     // ENUM_TIMEFRAMES as integer
   datetime          dataStart;     // first bar of the history used
   datetime          trainedUntil;  // labels known before this time were used
   long              samples;       // training samples (teacher of the model)
   double            oosSumR;       // walk-forward evidence behind the choice
   int               oosYears;
   int               oosPositive;
  };

void ASQL_ModelReset(SASQLearnModel &m)
  {
   m.kind = ASQ_LEARN_KIND_NONE;
   m.rule = -1;
   m.teacher = -1;
   m.swingK = 0.0;
   m.lambda = 0.0;
   m.theta = 0.0;
   m.mode = 1;
   m.bias = 0.0;
   for(int j = 0; j < ASQ_LEARN_F; j++)
      m.w[j] = 0.0;
   m.scoreSD = 0.0;
   m.useTime = 0;
   m.timeframe = 0;
   m.dataStart = 0;
   m.trainedUntil = 0;
   m.samples = 0;
   m.oosSumR = 0.0;
   m.oosYears = 0;
   m.oosPositive = 0;
  }

string ASQL_ModelName(const SASQLearnModel &m)
  {
   if(m.kind == ASQ_LEARN_KIND_RULE)
      return "Rule " + ASQL_RuleName(m.rule);
   if(m.kind == ASQ_LEARN_KIND_LEARNED)
      return StringFormat("Learned K%.0f L%g T%.2f %s", m.swingK, m.lambda, m.theta, (m.mode == 1) ? "hold" : "flat");
   return "none";
  }

//--- raw score of row i of X
double ASQL_Score(const SASQLearnModel &m, const float &X[], const int i)
  {
   double s = m.bias;
   const int b = i * ASQ_LEARN_F;
   for(int j = 0; j < ASQ_LEARN_F; j++)
      s += m.w[j] * X[b + j];
   return s;
  }

//--- next position from a score, with the band rule
int ASQL_PosFromScore(const double score, const double sd, const double theta, const int mode, const int prev)
  {
   const double t = theta * sd;
   if(score > t)  return 1;
   if(score < -t) return -1;
   return (mode == 1) ? prev : 0;
  }

//--- position of a model at row i (prev = position after row i-1)
int ASQL_ModelPosition(const SASQLearnModel &m, const float &X[], const int i, const int prev, double &score)
  {
   if(m.kind == ASQ_LEARN_KIND_RULE)
     {
      score = (double)X[i * ASQ_LEARN_F + m.rule];
      return (int)MathRound(score);
     }
   if(m.kind == ASQ_LEARN_KIND_LEARNED)
     {
      score = ASQL_Score(m, X, i);
      return ASQL_PosFromScore(score, m.scoreSD, m.theta, m.mode, prev);
     }
   score = 0.0;
   return 0;
  }

//+------------------------------------------------------------------+
//| Solve A x = rhs for a symmetric positive definite A (n x n)       |
//+------------------------------------------------------------------+
bool ASQL_CholeskySolve(const double &A[], const double &rhs[], const int n, double &x[])
  {
   double L[ASQ_LEARN_FF];
   double z[ASQ_LEARN_F];
   ArrayInitialize(L, 0.0);
   for(int i = 0; i < n; i++)
      for(int j = 0; j <= i; j++)
        {
         double s = A[i * n + j];
         for(int k = 0; k < j; k++)
            s -= L[i * n + k] * L[j * n + k];
         if(i == j)
            L[i * n + i] = MathSqrt((s > 1e-12) ? s : 1e-12);
         else
            L[i * n + j] = s / L[j * n + j];
        }
   for(int i = 0; i < n; i++)
     {
      double s = rhs[i];
      for(int k = 0; k < i; k++)
         s -= L[i * n + k] * z[k];
      z[i] = s / L[i * n + i];
     }
   ArrayResize(x, n);
   for(int i = n - 1; i >= 0; i--)
     {
      double s = z[i];
      for(int k = i + 1; k < n; k++)
         s -= L[k * n + i] * x[k];
      x[i] = s / L[i * n + i];
     }
   for(int i = 0; i < n; i++)
      if(!MathIsValidNumber(x[i]))
         return false;
   return true;
  }

//+------------------------------------------------------------------+
//| One ridge solution                                                |
//+------------------------------------------------------------------+
struct SASQLearnSolution
  {
   bool              ok;
   double            w[ASQ_LEARN_F];
   double            bias;
   double            sd;
  };

//+------------------------------------------------------------------+
//| Running sums of x, x x', y, x y                                   |
//+------------------------------------------------------------------+
class CASQLearnStats
  {
private:
   long              m_cnt;
   double            m_sx[ASQ_LEARN_F];
   double            m_sxx[ASQ_LEARN_FF];
   double            m_sy;
   double            m_sxy[ASQ_LEARN_F];

public:
                     CASQLearnStats(void) { Reset(); }

   void              Reset(void)
     {
      m_cnt = 0;
      m_sy = 0.0;
      ArrayInitialize(m_sx, 0.0);
      ArrayInitialize(m_sxx, 0.0);
      ArrayInitialize(m_sxy, 0.0);
     }

   long              Count(void) const { return m_cnt; }

   void              Add(const float &X[], const int i, const double y)
     {
      const int b = i * ASQ_LEARN_F;
      double x[ASQ_LEARN_F];
      for(int a = 0; a < ASQ_LEARN_F; a++)
         x[a] = (double)X[b + a];
      m_cnt++;
      m_sy += y;
      for(int a = 0; a < ASQ_LEARN_F; a++)
        {
         m_sx[a]  += x[a];
         m_sxy[a] += x[a] * y;
         const int ra = a * ASQ_LEARN_F;
         for(int c = a; c < ASQ_LEARN_F; c++)
            m_sxx[ra + c] += x[a] * x[c];
        }
     }

   //--- ridge on standardised features; returns raw weights and bias
   bool              Solve(const double lambda, SASQLearnSolution &sol) const
     {
      sol.ok = false;
      sol.bias = 0.0;
      sol.sd = 0.0;
      for(int a = 0; a < ASQ_LEARN_F; a++)
         sol.w[a] = 0.0;
      if(m_cnt < 2)
         return false;

      const double n = (double)m_cnt;
      double mu[ASQ_LEARN_F], sd[ASQ_LEARN_F], rhs[ASQ_LEARN_F];
      double R[ASQ_LEARN_FF], A[ASQ_LEARN_FF];
      bool   act[ASQ_LEARN_F];
      const double ybar = m_sy / n;
      for(int a = 0; a < ASQ_LEARN_F; a++)
         mu[a] = m_sx[a] / n;
      for(int a = 0; a < ASQ_LEARN_F; a++)
        {
         const double v = m_sxx[a * ASQ_LEARN_F + a] / n - mu[a] * mu[a];
         sd[a]  = MathSqrt((v > 0.0) ? v : 0.0);
         act[a] = (sd[a] > 1e-9);
        }
      for(int a = 0; a < ASQ_LEARN_F; a++)
        {
         for(int c = 0; c < ASQ_LEARN_F; c++)
           {
            const int lo = (a < c) ? a : c;
            const int hi = (a < c) ? c : a;
            double v = 0.0;
            if(act[a] && act[c])
               v = (m_sxx[lo * ASQ_LEARN_F + hi] / n - mu[a] * mu[c]) / (sd[a] * sd[c]);
            R[a * ASQ_LEARN_F + c] = v;
            A[a * ASQ_LEARN_F + c] = v;
           }
         A[a * ASQ_LEARN_F + a] = act[a] ? (R[a * ASQ_LEARN_F + a] + lambda) : 1.0;
         rhs[a] = act[a] ? (m_sxy[a] / n - mu[a] * ybar) / sd[a] : 0.0;
        }
      double wz[];
      if(!ASQL_CholeskySolve(A, rhs, ASQ_LEARN_F, wz))
         return false;

      double bias = ybar;
      for(int a = 0; a < ASQ_LEARN_F; a++)
        {
         sol.w[a] = act[a] ? wz[a] / sd[a] : 0.0;
         bias -= sol.w[a] * mu[a];
        }
      double var = 0.0;
      for(int a = 0; a < ASQ_LEARN_F; a++)
         for(int c = 0; c < ASQ_LEARN_F; c++)
            var += wz[a] * wz[c] * R[a * ASQ_LEARN_F + c];
      sol.bias = bias;
      sol.sd = MathSqrt((var > 0.0) ? var : 0.0);
      sol.ok = (sol.sd > 0.0);
      return sol.ok;
     }
  };

//+------------------------------------------------------------------+
//| Files                                                             |
//+------------------------------------------------------------------+
string ASQL_TfName(const ENUM_TIMEFRAMES tf)
  {
   const string s = EnumToString(tf);
   return (StringFind(s, "PERIOD_") == 0) ? StringSubstr(s, 7) : s;
  }

//--- Common\Files\ASQ_Learn\<symbol>_<tf>_<tag>.model ; tag "test" or "live"
string ASQL_ModelFile(const string symbol, const ENUM_TIMEFRAMES tf, const string tag)
  {
   return "ASQ_Learn\\" + symbol + "_" + ASQL_TfName(tf) + "_" + tag + ".model";
  }

string ASQL_Num(const double v)
  {
   return StringFormat("%.15g", v);
  }

bool ASQL_SaveModel(const string file, const string symbol, const SASQLearnModel &m)
  {
   ResetLastError();
   FolderCreate("ASQ_Learn", FILE_COMMON);
   const int h = FileOpen(file, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE)
     {
      PrintFormat("ASQ Learn: cannot write %s (error %d)", file, GetLastError());
      return false;
     }
   FileWriteString(h, "# ASQ Learn model - AlgoSphere Quant - do not edit by hand\r\n");
   FileWriteString(h, "format=1\r\n");
   FileWriteString(h, "engine=" + ASQ_LEARN_VERSION + "\r\n");
   FileWriteString(h, "featset=" + IntegerToString(ASQ_LEARN_FEATSET) + "\r\n");
   FileWriteString(h, "features=" + IntegerToString(ASQ_LEARN_F) + "\r\n");
   FileWriteString(h, "symbol=" + symbol + "\r\n");
   FileWriteString(h, "timeframe=" + IntegerToString(m.timeframe) + "\r\n");
   FileWriteString(h, "name=" + ASQL_ModelName(m) + "\r\n");
   FileWriteString(h, "kind=" + IntegerToString(m.kind) + "\r\n");
   FileWriteString(h, "rule=" + IntegerToString(m.rule) + "\r\n");
   FileWriteString(h, "teacher=" + IntegerToString(m.teacher) + "\r\n");
   FileWriteString(h, "swingK=" + ASQL_Num(m.swingK) + "\r\n");
   FileWriteString(h, "lambda=" + ASQL_Num(m.lambda) + "\r\n");
   FileWriteString(h, "theta=" + ASQL_Num(m.theta) + "\r\n");
   FileWriteString(h, "mode=" + IntegerToString(m.mode) + "\r\n");
   FileWriteString(h, "bias=" + ASQL_Num(m.bias) + "\r\n");
   for(int j = 0; j < ASQ_LEARN_F; j++)
      FileWriteString(h, "w" + IntegerToString(j) + "=" + ASQL_Num(m.w[j]) + "\r\n");
   FileWriteString(h, "scoreSD=" + ASQL_Num(m.scoreSD) + "\r\n");
   FileWriteString(h, "useTime=" + IntegerToString(m.useTime) + "\r\n");
   FileWriteString(h, "dataStart=" + IntegerToString((long)m.dataStart) + "\r\n");
   FileWriteString(h, "trainedUntil=" + IntegerToString((long)m.trainedUntil) + "\r\n");
   FileWriteString(h, "samples=" + IntegerToString(m.samples) + "\r\n");
   FileWriteString(h, "oosSumR=" + ASQL_Num(m.oosSumR) + "\r\n");
   FileWriteString(h, "oosYears=" + IntegerToString(m.oosYears) + "\r\n");
   FileWriteString(h, "oosPositive=" + IntegerToString(m.oosPositive) + "\r\n");
   FileWriteString(h, "# trained until " + TimeToString(m.trainedUntil, TIME_DATE) +
                   ", history from " + TimeToString(m.dataStart, TIME_DATE) + "\r\n");
   FileClose(h);
   return true;
  }

//--- identifier-safe version of a symbol name (EURUSD.m -> EURUSD_m)
string ASQL_Ident(const string s)
  {
   string out = "";
   for(int i = 0; i < StringLen(s); i++)
     {
      const ushort ch = StringGetCharacter(s, i);
      const bool ok = (ch >= '0' && ch <= '9') || (ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z');
      out += ok ? ShortToString(ch) : "_";
     }
   return out;
  }

//+------------------------------------------------------------------+
//| Export a model as MQL5 code, to compile it INTO a product.        |
//| A Market product cannot ship a model file: include this .mqh and  |
//| call agent.InitFromModel(...) with the generated function.        |
//+------------------------------------------------------------------+
bool ASQL_ExportModelMqh(const string file, const string symbol, const SASQLearnModel &m, string &funcName)
  {
   funcName = "ASQL_Model_" + ASQL_Ident(symbol) + "_" + ASQL_TfName((ENUM_TIMEFRAMES)m.timeframe);
   const string guard = "ASQL_MODEL_" + ASQL_Ident(symbol) + "_" + ASQL_TfName((ENUM_TIMEFRAMES)m.timeframe) + "_MQH";
   FolderCreate("ASQ_Learn", FILE_COMMON);
   const int h = FileOpen(file, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE)
      return false;
   FileWriteString(h, "//+------------------------------------------------------------------+\r\n");
   FileWriteString(h, "//| Generated by ASQ_LearnLab - Copyright 2026, AlgoSphere Quant      |\r\n");
   FileWriteString(h, "//| " + symbol + " " + ASQL_TfName((ENUM_TIMEFRAMES)m.timeframe) + " - " + ASQL_ModelName(m) + "\r\n");
   FileWriteString(h, "//| learned until " + TimeToString(m.trainedUntil, TIME_DATE) + ", history from " +
                   TimeToString(m.dataStart, TIME_DATE) + "\r\n");
   FileWriteString(h, "//+------------------------------------------------------------------+\r\n");
   FileWriteString(h, "#ifndef " + guard + "\r\n#define " + guard + "\r\n\r\n");
   FileWriteString(h, "#include <AlgoSphere/Learn/ASQ_Learn.mqh>\r\n\r\n");
   FileWriteString(h, "void " + funcName + "(SASQLearnModel &m)\r\n  {\r\n");
   FileWriteString(h, "   ASQL_ModelReset(m);\r\n");
   FileWriteString(h, "   m.kind = " + IntegerToString(m.kind) + ";\r\n");
   FileWriteString(h, "   m.rule = " + IntegerToString(m.rule) + ";\r\n");
   FileWriteString(h, "   m.teacher = " + IntegerToString(m.teacher) + ";\r\n");
   FileWriteString(h, "   m.swingK = " + ASQL_Num(m.swingK) + ";\r\n");
   FileWriteString(h, "   m.lambda = " + ASQL_Num(m.lambda) + ";\r\n");
   FileWriteString(h, "   m.theta = " + ASQL_Num(m.theta) + ";\r\n");
   FileWriteString(h, "   m.mode = " + IntegerToString(m.mode) + ";\r\n");
   FileWriteString(h, "   m.bias = " + ASQL_Num(m.bias) + ";\r\n");
   for(int j = 0; j < ASQ_LEARN_F; j++)
      FileWriteString(h, "   m.w[" + IntegerToString(j) + "] = " + ASQL_Num(m.w[j]) + ";\r\n");
   FileWriteString(h, "   m.scoreSD = " + ASQL_Num(m.scoreSD) + ";\r\n");
   FileWriteString(h, "   m.useTime = " + IntegerToString(m.useTime) + ";\r\n");
   FileWriteString(h, "   m.timeframe = " + IntegerToString(m.timeframe) + ";\r\n");
   FileWriteString(h, "   m.dataStart = (datetime)" + IntegerToString((long)m.dataStart) + ";\r\n");
   FileWriteString(h, "   m.trainedUntil = (datetime)" + IntegerToString((long)m.trainedUntil) + ";\r\n");
   FileWriteString(h, "   m.samples = " + IntegerToString(m.samples) + ";\r\n");
   FileWriteString(h, "   m.oosSumR = " + ASQL_Num(m.oosSumR) + ";\r\n");
   FileWriteString(h, "   m.oosYears = " + IntegerToString(m.oosYears) + ";\r\n");
   FileWriteString(h, "   m.oosPositive = " + IntegerToString(m.oosPositive) + ";\r\n");
   FileWriteString(h, "  }\r\n\r\n#endif\r\n");
   FileClose(h);
   return true;
  }

//--- loads a model; symbolOut receives the symbol it was trained on
bool ASQL_LoadModel(const string file, SASQLearnModel &m, string &symbolOut, string &err)
  {
   ASQL_ModelReset(m);
   symbolOut = "";
   err = "";
   ResetLastError();
   const int h = FileOpen(file, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE)
     {
      err = StringFormat("model file not found: Common\\Files\\%s (error %d). Run the ASQ_LearnLab script first.", file, GetLastError());
      return false;
     }
   int featset = -1;
   int nfeat = -1;
   int format = -1;
   while(!FileIsEnding(h))
     {
      const string line = FileReadString(h);
      if(StringLen(line) == 0 || StringGetCharacter(line, 0) == '#')
         continue;
      const int eq = StringFind(line, "=");
      if(eq <= 0)
         continue;
      const string key = StringSubstr(line, 0, eq);
      const string val = StringSubstr(line, eq + 1);
      if(key == "format")            format = (int)StringToInteger(val);
      else if(key == "featset")      featset = (int)StringToInteger(val);
      else if(key == "features")     nfeat = (int)StringToInteger(val);
      else if(key == "symbol")       symbolOut = val;
      else if(key == "timeframe")    m.timeframe = (int)StringToInteger(val);
      else if(key == "kind")         m.kind = (int)StringToInteger(val);
      else if(key == "rule")         m.rule = (int)StringToInteger(val);
      else if(key == "teacher")      m.teacher = (int)StringToInteger(val);
      else if(key == "swingK")       m.swingK = StringToDouble(val);
      else if(key == "lambda")       m.lambda = StringToDouble(val);
      else if(key == "theta")        m.theta = StringToDouble(val);
      else if(key == "mode")         m.mode = (int)StringToInteger(val);
      else if(key == "bias")         m.bias = StringToDouble(val);
      else if(key == "scoreSD")      m.scoreSD = StringToDouble(val);
      else if(key == "useTime")      m.useTime = (int)StringToInteger(val);
      else if(key == "dataStart")    m.dataStart = (datetime)StringToInteger(val);
      else if(key == "trainedUntil") m.trainedUntil = (datetime)StringToInteger(val);
      else if(key == "samples")      m.samples = StringToInteger(val);
      else if(key == "oosSumR")      m.oosSumR = StringToDouble(val);
      else if(key == "oosYears")     m.oosYears = (int)StringToInteger(val);
      else if(key == "oosPositive")  m.oosPositive = (int)StringToInteger(val);
      else if(StringGetCharacter(key, 0) == 'w')
        {
         const int j = (int)StringToInteger(StringSubstr(key, 1));
         if(j >= 0 && j < ASQ_LEARN_F)
            m.w[j] = StringToDouble(val);
        }
     }
   FileClose(h);

   if(format != 1)
     {
      err = "unknown model format";
      return false;
     }
   if(featset != ASQ_LEARN_FEATSET || nfeat != ASQ_LEARN_F)
     {
      err = "model built with another feature set: run ASQ_LearnLab again";
      return false;
     }
   if(m.kind == ASQ_LEARN_KIND_RULE && (m.rule < 0 || m.rule >= ASQ_LEARN_RULES))
     {
      err = "invalid rule index in model";
      return false;
     }
   if(m.kind == ASQ_LEARN_KIND_LEARNED && m.scoreSD <= 0.0)
     {
      err = "invalid learned model (score SD)";
      return false;
     }
   if(m.kind == ASQ_LEARN_KIND_NONE)
     {
      err = "empty model";
      return false;
     }
   return true;
  }

#endif
