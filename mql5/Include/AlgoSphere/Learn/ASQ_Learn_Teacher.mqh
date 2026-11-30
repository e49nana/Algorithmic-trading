//+------------------------------------------------------------------+
//|                                           ASQ_Learn_Teacher.mqh  |
//|                        Copyright 2026, AlgoSphere Quant          |
//|  The teacher: perfect trades, measured in ATR so the same rule   |
//|  means the same move in 2003 and in 2026.                        |
//|                                                                  |
//|  A swing leg ends when price comes back K x ATR(100) from its    |
//|  extreme. Bars inside an up leg get label +1, inside a down leg  |
//|  -1. Each label also gets the bar at which it became KNOWN       |
//|  (the confirmation bar). Training at time T only uses labels     |
//|  known before T: no future leaks into the past.                  |
//+------------------------------------------------------------------+
#ifndef ASQ_LEARN_TEACHER_MQH
#define ASQ_LEARN_TEACHER_MQH

#include "ASQ_Learn_Features.mqh"

#define ASQ_LEARN_TEACHERS  3

//--- teacher scales in ATR(100) multiples: short, medium, long swings
double ASQL_SwingK(const int t)
  {
   if(t == 0) return 3.0;
   if(t == 1) return 6.0;
   return 12.0;
  }

//+------------------------------------------------------------------+
//| y[i]     : -1 / 0 / +1, direction of the perfect position held   |
//|            from the close of bar i to the close of bar i+1       |
//| avail[i] : index of the bar at which y[i] is known; n = never    |
//|            (the last leg is never confirmed)                     |
//+------------------------------------------------------------------+
void ASQL_SwingLabels(const MqlRates &r[], const double &atr[], const int n, const double k,
                      const int start, char &y[], int &avail[])
  {
   ArrayResize(y, n);
   ArrayResize(avail, n);
   ArrayInitialize(y, (char)0);
   ArrayInitialize(avail, n);
   if(start >= n - 1)
      return;

   int dir = 0;
   int hi  = start;
   int lo  = start;
   int leg = start;
   int ext = start;
   for(int i = start + 1; i < n; i++)
     {
      const double th = k * atr[i];
      const double ci = r[i].close;
      if(dir == 0)
        {
         if(ci > r[hi].close) hi = i;
         if(ci < r[lo].close) lo = i;
         if(th > 0.0 && r[hi].close - r[lo].close >= th)
           {
            if(hi > lo) { dir = 1;  leg = lo; ext = hi; }
            else        { dir = -1; leg = hi; ext = lo; }
           }
         continue;
        }
      if(dir == 1)
        {
         if(ci >= r[ext].close)
            ext = i;
         else if(r[ext].close - ci >= th)
           {
            for(int j = leg; j < ext; j++) { y[j] = (char)1; avail[j] = i; }
            leg = ext;
            dir = -1;
            ext = i;
           }
        }
      else
        {
         if(ci <= r[ext].close)
            ext = i;
         else if(ci - r[ext].close >= th)
           {
            for(int j = leg; j < ext; j++) { y[j] = (char)-1; avail[j] = i; }
            leg = ext;
            dir = 1;
            ext = i;
           }
        }
     }
   //--- last leg: labelled for the "perfect" reference, never used for training
   if(dir != 0)
      for(int j = leg; j < ext; j++)
         y[j] = (char)dir;
  }

#endif
