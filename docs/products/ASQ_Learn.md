# ASQ Learn 1.00 — walk-forward learning engine for MetaTrader 5

ASQ Learn learns from the whole history of the terminal and never sees the future. It replaces in-sample rule mining (pick the rule that did best on the past), which memorises the past and fails on what comes next.

| File | Role |
|---|---|
| [`Include/AlgoSphere/Learn/ASQ_Learn.mqh`](../../mql5/Include/AlgoSphere/Learn/ASQ_Learn.mqh) | Single include for EAs and scripts |
| [`Scripts/AlgoSphere/ASQ_LearnLab.mq5`](../../mql5/Scripts/AlgoSphere/ASQ_LearnLab.mq5) | Learns on the whole history, prints the yearly table, saves the models |
| [`Experts/AlgoSphere/ASQ_LearnTrader.mq5`](../../mql5/Experts/AlgoSphere/ASQ_LearnTrader.mq5) | Trades a model, from a file or by learning inside the EA |

## How it learns

The engine works one calendar year at a time, from the first bar the terminal has:

1. For every year Y, 84 linear models are fitted on everything before Y: 3 teacher scales x 4 ridge strengths x 7 threshold settings.
2. These 84 models and 12 simple rules (moving-average crosses, breakouts, momentum) all trade year Y. Their out-of-sample results are recorded.
3. The engine trades year Y with the candidate that has the best out-of-sample record on the years **before** Y. The model and its settings are therefore chosen with past information only.
4. The holdout (2026 by default) is never used for any of this. It is tested once, at the end, with a model learned until 31.12.2025.

**Teacher.** The models learn to imitate perfect trades measured in ATR(100). A swing leg ends when price comes back K x ATR from its extreme, with K = 3, 6 or 12. A label enters training only once the swing is confirmed, never earlier. A fixed filter in points means different things on gold at $400 and at $4,000; ATR does not.

**Features.** There are 25, all causal and free of price scale:

- 12 rule signals;
- distances to moving averages;
- momentum and RSI;
- position in the range;
- volatility regime;
- candle body.

Every window has finite memory, so an EA that reads 3,000 bars computes exactly what the script learned on 25 years.

**Ridge from running sums.** Adding a year of data costs one pass, and solving for a new ridge strength is a 25 x 25 system. This keeps a yearly walk-forward over 25 years cheap enough to run inside an EA.

**R** is the net result in ATR(100) units, which makes 2004 and 2025 comparable. Results in points are also reported, spread deducted.

## Workflow

**Before the first run:** set Tools > Options > Charts > Max bars in chart to Unlimited, then restart the terminal. Otherwise `CopyRates` cuts the history. The script warns when it sees a cut.

**1. Learn.** Run `ASQ_LearnLab` on a chart of the symbol (defaults since 1.03: M5 for scalping, history from 2001.01.01, holdout from 2026.01.01, current spread; on many brokers M5 bars before 2001 are daily bars). To learn several markets in one run, list them in `Symbols` (for example `EURUSD:10,XAUUSD:25,GBPUSD:13`, where the number is the all-in cost per entry in points: spread plus commission; without it, the current spread of the symbol is used). Each symbol keeps its own cost, report and files, and the run ends with a summary table per symbol (`summary_<TF>.csv`). Symbol names depend on the broker (`XAUUSD`, `GOLD`, `XAUUSD.m`): a name the broker does not have is reported, not guessed. The Experts tab shows one row per year:

- **ENGINE**: out-of-sample result of the engine, and the model it chose that year;
- **BEST PAST RULE**: the old method done honestly, i.e. the best rule so far, applied to the following year;
- **BUY&HOLD** and **PERFECT**: reference points (PERFECT uses the future);
- **TEST** rows: the holdout.

A final verdict says whether the edge is consistent, weak or absent. Files go to `Common\Files\ASQ_Learn\`:

| File | Use |
|---|---|
| `<SYM>_<TF>_test.model` | learned until the holdout start, for the holdout backtest |
| `<SYM>_<TF>_live.model` | learned on everything, for demo and live |
| `<SYM>_<TF>_live_model.mqh` | the live model as MQL5 code, to compile into a product |
| `<SYM>_<TF>_years.csv`, `<SYM>_<TF>_candidates.csv` | details per year and per candidate |
| `summary_<TF>.csv` | one line per symbol when several symbols are learned in one run |

**2. Backtest — which one proves what.**

| Backtest | What it proves |
|---|---|
| `live` model over the years it learned | Nothing: the model has seen those years. The EA logs a warning. |
| `test` model on the holdout only | Honest but short. Mainly checks that the EA reproduces the TEST row of the script. |
| **SELF mode from the earliest date** | The real test. The EA learns by itself, relearns every 3 months and only ever knows the past, with the tester's real spread, swaps and commissions. |

Settings for the SELF backtest:

- `ASQ_LearnTrader`, Source = SELF, learning timeframe M5 (default since 1.01);
- dates from the earliest the broker has to today. The tester gives only about one year of history before the start date, so a test started in 2015 cannot learn from 2003;
- modelling "Open prices only" is enough, because the EA decides once per bar, at the open.

The EA does not trade until it has 3 years to learn and 2 test years to judge its candidates: with history from 2000, trading starts in 2005-2006. If the result is clearly worse than the ENGINE column of the script, real costs are eating the edge.

Do not run the MetaTrader optimiser over the EA inputs on the same period: choosing the relearning interval or the minimum years by their past result is overfitting one level up.

## Integration in an EA

```cpp
#include <AlgoSphere/Learn/ASQ_Learn.mqh>

CASQLearnAgent g_learn;

int OnInit()
  {
   // A. model file saved by ASQ_LearnLab
   if(!g_learn.InitFromFile(_Symbol, PERIOD_H1, ASQL_ModelFile(_Symbol, PERIOD_H1, "live")))
      Print(g_learn.Status());
   // B. Market product: model compiled into the EA (exported <SYM>_<TF>_live_model.mqh)
   //    SASQLearnModel m; ASQL_Model_EURUSD_H1(m); g_learn.InitFromModel(_Symbol, PERIOD_H1, m);
   // C. self-learning
   //    SASQLearnSettings s; ASQL_DefaultSettings(s); s.point = _Point; s.spreadPts = 20;
   //    g_learn.InitSelfLearning(_Symbol, PERIOD_H1, s, 3, 0);
   return INIT_SUCCEEDED;
  }

void OnTick()
  {
   g_learn.Update();                      // works once per H1 bar
   if(!g_learn.Ready())
      return;
   const int bias = g_learn.Direction();  // +1, -1 or 0
   // e.g. take a breakout only in the engine's direction
  }
```

The agent runs on its own timeframe. An M5 EA can therefore use it as an H1 direction filter.

**Market products use option B.** A product cannot ship a model file. SELF mode does not trade in the validator, which provides only about one year of history.

## Limits

- **The holdout is used once.** Rerunning the script with other settings after seeing the TEST rows turns the holdout into training data.
- **Simplified costs.** The script charges a constant spread on every entry, with no swaps or commissions; the SELF backtest uses the real ones.
- **The choice can be a simple rule.** The candidates are linear models and simple rules, and the engine may conclude that a simple rule beats every learned model. That is a valid outcome, learned from the evidence.
- **The best candidate on a market without edge is noise.** That is why the verdict asks for consistency (t-stat ≥ 2 and two thirds of the years positive), not just a positive total.

## Test program

Two parts, because CI cannot compile MQL5:

| Part | Where | What it checks |
|---|---|---|
| Python reference + 13 tests | [`python/asq_learn_ref.py`](../../python/asq_learn_ref.py), [`python/tests/test_asq_learn.py`](../../python/tests/test_asq_learn.py), run by CI on every pull request | The method. Features and labels never use a later bar. A 3,000-bar window gives the full-history features exactly. Ridge from running sums equals a direct solution. No edge is found on three random walks (t < 2). An edge is found on persistent trends. Rewriting every bar from 2018 on changes no choice up to 2018. Rewriting the holdout leaves the test model untouched. The golden values in the MQL5 self-test are the current ones. |
| MQL5 self-test | [`Scripts/AlgoSphere/ASQ_LearnSelfTest.mq5`](../../mql5/Scripts/AlgoSphere/ASQ_LearnSelfTest.mq5), run once in MetaTrader after compiling | The compiled code. It builds the same synthetic prices as Python with an identical integer generator, then runs the walk-forward and compares the year, the chosen model and the yearly result (relative difference below 1e-6) with the Python golden values. It also checks causality, window parity, label availability, ridge recovery, model save/load and export, EA-side replay (at least 99% of holdout decisions identical), random walks and trends. |

Run the self-test by dragging it onto any chart. It needs no history and places no order; the result is in the Experts tab, one PASS or FAIL line per test. After a change to the engine, update the reference first, run `python asq_learn_ref.py`, and copy the new golden values into the self-test: CI fails until both agree.

## Verification status

- **Not compiled in MetaEditor yet**, and not run on market data.
- **Python reference**, 27 years of synthetic H1:
  - on a random walk, no edge (t = -0.6, 10 positive years out of 20), so no look-ahead;
  - with persistent trends, 20 positive years out of 20.
- **Line-by-line Python transliteration of the MQL5 engine**: the same yearly results as the reference, with the same candidates chosen.
- **Writing the test program found one leak**, now fixed. A year's evidence included the result of its last two bars, which is realised in the next year, i.e. after the choice it informed.
- **EA-side replay** of a 3,000-bar window: it reproduces 812 of the 813 holdout decisions of the engine. The difference is on the first bar.
