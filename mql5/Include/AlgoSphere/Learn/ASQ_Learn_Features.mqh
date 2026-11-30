//+------------------------------------------------------------------+
//|                                          ASQ_Learn_Features.mqh  |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  Causal, scale-free features for the ASQ learning engine.        |
//|  Every value at bar i uses bars 0..i only (decided at the close  |
//|  of bar i, executed at the open of bar i+1).                     |
//|  Prices are divided by ATR so 2003 and 2026 speak the same unit. |
//|  All windows have finite memory: a 3000-bar window in an EA      |
//|  gives the same features as the full history in the script.      |
//+------------------------------------------------------------------+
#ifndef ASQ_LEARN_FEATURES_MQH
#define ASQ_LEARN_FEATURES_MQH

#define ASQ_LEARN_VERSION   "1.00"
#define ASQ_LEARN_FEATSET   1      // bump when the feature list changes
#define ASQ_LEARN_F         25     // number of features
#define ASQ_LEARN_RULES     12     // features 0..11 are rule signals (-1/0/+1)
#define ASQ_LEARN_WARM      201    // first bar with every feature defined

//--- rule names (features 0..11), used in reports and model files
string ASQL_RuleName(const int r)
  {
   switch(r)
     {
      case 0:  return "MA 10/50";
      case 1:  return "MA 20/100";
      case 2:  return "MA 50/200";
      case 3:  return "MA 20/200";
      case 4:  return "Breakout 20";
      case 5:  return "Breakout 55";
      case 6:  return "Breakout 100";
      case 7:  return "Momentum 10";
      case 8:  return "Momentum 20";
      case 9:  return "Momentum 50";
      case 10: return "Momentum 100";
      case 11: return "Momentum 200";
     }
   return "?";
  }

double ASQL_Clip(const double v, const double lo, const double hi)
  {
   if(v < lo) return lo;
   if(v > hi) return hi;
   return v;
  }

//--- simple moving average of x over p bars, out[i] = 0 before the window is full
void ASQL_RollingMean(const double &x[], const int n, const int p, double &out[])
  {
   ArrayResize(out, n);
   double s = 0.0;
   for(int i = 0; i < n; i++)
     {
      s += x[i];
      if(i >= p)
         s -= x[i - p];
      out[i] = (i >= p - 1) ? s / p : 0.0;
     }
  }

//--- rolling max (isMax) or min of x over bars [i-p+1, i], O(n) with a monotonic deque
void ASQL_RollingExtreme(const double &x[], const int n, const int p, const bool isMax, double &out[])
  {
   ArrayResize(out, n);
   int dq[];
   ArrayResize(dq, n);
   int head = 0;
   int tail = 0;
   for(int i = 0; i < n; i++)
     {
      while(tail > head && (isMax ? (x[dq[tail - 1]] <= x[i]) : (x[dq[tail - 1]] >= x[i])))
         tail--;
      dq[tail] = i;
      tail++;
      while(dq[head] <= i - p)
         head++;
      out[i] = x[dq[head]];
     }
  }

//--- shift by one bar: out[i] = in[i-1] (channel that excludes the current bar)
void ASQL_ShiftOne(const double &in[], const int n, double &out[])
  {
   ArrayResize(out, n);
   if(n == 0)
      return;
   out[0] = 0.0;
   for(int i = 1; i < n; i++)
      out[i] = in[i - 1];
  }

//+------------------------------------------------------------------+
//| Build the feature matrix X (row-major, n x ASQ_LEARN_F, float)    |
//| and ATR(100). Rows before ASQ_LEARN_WARM are zero.                |
//|  0..3   MA cross sign      10/50, 20/100, 50/200, 20/200          |
//|  4..6   Breakout state     20, 55, 100 (holds until opposite)      |
//|  7..11  Momentum sign      10, 20, 50, 100, 200                    |
//|  12..14 (close - SMA p) / ATR100        p = 20, 50, 200            |
//|  15..17 (close - close[i-p]) / (ATR100 * sqrt p)   p = 5, 20, 60   |
//|  18     RSI 14 (simple averages), centred to [-1, 1]               |
//|  19..20 position in the 20 / 100 bar high-low range, [-1, 1]       |
//|  21     ATR14 / ATR100 - 1                                         |
//|  22     candle body / ATR14                                        |
//|  23..24 hour of day (sin, cos), zero when useTime is false         |
//+------------------------------------------------------------------+
bool ASQL_BuildFeatures(const MqlRates &r[], const int n, const bool useTime,
                        float &X[], double &atr100[])
  {
   if(n <= ASQ_LEARN_WARM + 10)
      return false;

   double o[], h[], l[], c[];
   ArrayResize(o, n);
   ArrayResize(h, n);
   ArrayResize(l, n);
   ArrayResize(c, n);
   for(int i = 0; i < n; i++)
     {
      o[i] = r[i].open;
      h[i] = r[i].high;
      l[i] = r[i].low;
      c[i] = r[i].close;
     }

   //--- true range and ATRs (simple averages: finite memory)
   double tr[];
   ArrayResize(tr, n);
   tr[0] = h[0] - l[0];
   for(int i = 1; i < n; i++)
      tr[i] = MathMax(h[i] - l[i], MathMax(MathAbs(h[i] - c[i - 1]), MathAbs(l[i] - c[i - 1])));
   double atr14[];
   ASQL_RollingMean(tr, n, 14, atr14);
   ASQL_RollingMean(tr, n, 100, atr100);

   //--- moving averages
   double sma10[], sma20[], sma50[], sma100[], sma200[];
   ASQL_RollingMean(c, n, 10, sma10);
   ASQL_RollingMean(c, n, 20, sma20);
   ASQL_RollingMean(c, n, 50, sma50);
   ASQL_RollingMean(c, n, 100, sma100);
   ASQL_RollingMean(c, n, 200, sma200);

   //--- RSI 14 with simple averages (Cutler)
   double gain[], loss[];
   ArrayResize(gain, n);
   ArrayResize(loss, n);
   gain[0] = 0.0;
   loss[0] = 0.0;
   for(int i = 1; i < n; i++)
     {
      const double d = c[i] - c[i - 1];
      gain[i] = (d > 0.0) ? d : 0.0;
      loss[i] = (d < 0.0) ? -d : 0.0;
     }
   double ag[], al[];
   ASQL_RollingMean(gain, n, 14, ag);
   ASQL_RollingMean(loss, n, 14, al);

   //--- ranges including the current bar (position features)
   double hh20[], ll20[], hh100[], ll100[];
   ASQL_RollingExtreme(h, n, 20, true, hh20);
   ASQL_RollingExtreme(l, n, 20, false, ll20);
   ASQL_RollingExtreme(h, n, 100, true, hh100);
   ASQL_RollingExtreme(l, n, 100, false, ll100);

   //--- breakout channels exclude the current bar: [i-p, i-1]
   double tmp[];
   double bh20[], bl20[], bh55[], bl55[], bh100[], bl100[];
   ASQL_ShiftOne(hh20, n, bh20);
   ASQL_ShiftOne(ll20, n, bl20);
   ASQL_RollingExtreme(h, n, 55, true, tmp);
   ASQL_ShiftOne(tmp, n, bh55);
   ASQL_RollingExtreme(l, n, 55, false, tmp);
   ASQL_ShiftOne(tmp, n, bl55);
   ASQL_ShiftOne(hh100, n, bh100);
   ASQL_ShiftOne(ll100, n, bl100);

   ArrayResize(X, n * ASQ_LEARN_F);
   ArrayInitialize(X, 0.0f);

   double prev[ASQ_LEARN_RULES];
   double sig[ASQ_LEARN_RULES];
   ArrayInitialize(prev, 0.0);
   const double sq5  = MathSqrt(5.0);
   const double sq20 = MathSqrt(20.0);
   const double sq60 = MathSqrt(60.0);

   for(int i = 0; i < n; i++)
     {
      ArrayInitialize(sig, 0.0);
      //--- MA crosses (the slow period sets the warm-up)
      if(i >= 49)  sig[0] = (sma10[i] > sma50[i])  ? 1.0 : ((sma10[i] < sma50[i])  ? -1.0 : prev[0]);
      if(i >= 99)  sig[1] = (sma20[i] > sma100[i]) ? 1.0 : ((sma20[i] < sma100[i]) ? -1.0 : prev[1]);
      if(i >= 199) sig[2] = (sma50[i] > sma200[i]) ? 1.0 : ((sma50[i] < sma200[i]) ? -1.0 : prev[2]);
      if(i >= 199) sig[3] = (sma20[i] > sma200[i]) ? 1.0 : ((sma20[i] < sma200[i]) ? -1.0 : prev[3]);
      //--- breakouts: state holds until the opposite breakout
      if(i >= 20)  sig[4] = (c[i] > bh20[i])  ? 1.0 : ((c[i] < bl20[i])  ? -1.0 : prev[4]);
      if(i >= 55)  sig[5] = (c[i] > bh55[i])  ? 1.0 : ((c[i] < bl55[i])  ? -1.0 : prev[5]);
      if(i >= 100) sig[6] = (c[i] > bh100[i]) ? 1.0 : ((c[i] < bl100[i]) ? -1.0 : prev[6]);
      //--- momentum
      if(i >= 10)  sig[7]  = (c[i] > c[i - 10])  ? 1.0 : ((c[i] < c[i - 10])  ? -1.0 : prev[7]);
      if(i >= 20)  sig[8]  = (c[i] > c[i - 20])  ? 1.0 : ((c[i] < c[i - 20])  ? -1.0 : prev[8]);
      if(i >= 50)  sig[9]  = (c[i] > c[i - 50])  ? 1.0 : ((c[i] < c[i - 50])  ? -1.0 : prev[9]);
      if(i >= 100) sig[10] = (c[i] > c[i - 100]) ? 1.0 : ((c[i] < c[i - 100]) ? -1.0 : prev[10]);
      if(i >= 200) sig[11] = (c[i] > c[i - 200]) ? 1.0 : ((c[i] < c[i - 200]) ? -1.0 : prev[11]);
      for(int k = 0; k < ASQ_LEARN_RULES; k++)
         prev[k] = sig[k];

      if(i < ASQ_LEARN_WARM)
         continue;

      const double a100 = (atr100[i] > 0.0) ? atr100[i] : 1e-12;
      const double a14  = (atr14[i]  > 0.0) ? atr14[i]  : 1e-12;
      const int    b    = i * ASQ_LEARN_F;
      for(int k = 0; k < ASQ_LEARN_RULES; k++)
         X[b + k] = (float)sig[k];
      X[b + 12] = (float)ASQL_Clip((c[i] - sma20[i])  / a100, -8.0, 8.0);
      X[b + 13] = (float)ASQL_Clip((c[i] - sma50[i])  / a100, -8.0, 8.0);
      X[b + 14] = (float)ASQL_Clip((c[i] - sma200[i]) / a100, -8.0, 8.0);
      X[b + 15] = (float)ASQL_Clip((c[i] - c[i - 5])  / (a100 * sq5),  -6.0, 6.0);
      X[b + 16] = (float)ASQL_Clip((c[i] - c[i - 20]) / (a100 * sq20), -6.0, 6.0);
      X[b + 17] = (float)ASQL_Clip((c[i] - c[i - 60]) / (a100 * sq60), -6.0, 6.0);
      const double den = ag[i] + al[i];
      const double rsi = (den > 0.0) ? 100.0 * ag[i] / den : 50.0;
      X[b + 18] = (float)((rsi - 50.0) / 50.0);
      double rng = hh20[i] - ll20[i];
      X[b + 19] = (float)((rng > 0.0) ? 2.0 * (c[i] - ll20[i]) / rng - 1.0 : 0.0);
      rng = hh100[i] - ll100[i];
      X[b + 20] = (float)((rng > 0.0) ? 2.0 * (c[i] - ll100[i]) / rng - 1.0 : 0.0);
      X[b + 21] = (float)ASQL_Clip(a14 / a100 - 1.0, -1.0, 3.0);
      X[b + 22] = (float)ASQL_Clip((c[i] - o[i]) / a14, -4.0, 4.0);
      if(useTime)
        {
         const double hr = (double)((long)r[i].time % 86400) / 3600.0;
         X[b + 23] = (float)MathSin(2.0 * M_PI * hr / 24.0);
         X[b + 24] = (float)MathCos(2.0 * M_PI * hr / 24.0);
        }
     }
   return true;
  }

#endif
