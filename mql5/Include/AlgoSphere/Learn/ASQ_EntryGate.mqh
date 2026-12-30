//+------------------------------------------------------------------+
//|                                             ASQ_EntryGate.mqh    |
//|  AlgoSphere Quant - one gate before every classic entry           |
//|  Voters (the AI engine in CO-PILOT or BOTH role) can veto an      |
//|  entry of the other engines. With no voter, or the AI engine in   |
//|  ENGINE role, every entry passes: the EAs behave as before.      |
//+------------------------------------------------------------------+
#ifndef ASQ_ENTRYGATE_MQH
#define ASQ_ENTRYGATE_MQH

class CAsqEntryVoter
  {
public:
   virtual bool      Vote(const string sym, const int dir, string &why) { return true; }
  };

CAsqEntryVoter *g_asqVoters[];

void AsqVoterAdd(CAsqEntryVoter *v)
  {
   if(v == NULL) return;
   for(int i = 0; i < ArraySize(g_asqVoters); i++) if(g_asqVoters[i] == v) return;
   const int n = ArraySize(g_asqVoters);
   ArrayResize(g_asqVoters, n + 1);
   g_asqVoters[n] = v;
  }

void AsqVoterRemove(CAsqEntryVoter *v)
  {
   const int n = ArraySize(g_asqVoters);
   for(int i = 0; i < n; i++)
      if(g_asqVoters[i] == v)
        {
         for(int k = i; k < n - 1; k++) g_asqVoters[k] = g_asqVoters[k + 1];
         ArrayResize(g_asqVoters, n - 1);
         return;
        }
  }

//--- dir +1 buy, -1 sell; why = the reason of a veto ("" when allowed)
bool AsqEntryAllowed(const string sym, const int dir, string &why)
  {
   why = "";
   for(int i = 0; i < ArraySize(g_asqVoters); i++)
     {
      if(CheckPointer(g_asqVoters[i]) == POINTER_INVALID) continue;
      if(!g_asqVoters[i].Vote(sym, dir, why)) return false;
     }
   return true;
  }

#endif
