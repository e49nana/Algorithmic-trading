# ASQ Learn on M5 — three scalping tracks, 2001-2026

30.11.2026. Data from MetaQuotes-Demo, exported with [`ASQ_ExportRates.mq5`](../../mql5/Scripts/AlgoSphere/ASQ_ExportRates.mq5): M5 from 2001 for 5 currency pairs, from June 2004 for gold, about 1.9 million bars per pair. Code: [`python/research/`](../../python/research), reproduced with `python research/run_research.py <export folder>`.

**Results are out of sample.** Every year is traded by a model fitted only on the years before it, and the model and its settings are chosen on their past out-of-sample record. The yearly results run from 2007 to 2025 for the engines and from 2009 to 2025 for the US-Open study.

**Costs.** An all-in cost per entry is deducted (spread plus commission, in points): EURUSD 10, GBPUSD 13, USDJPY 12, USDCHF 13, AUDUSD 11, XAUUSD 25. The historical median spreads of this server are 8, 14, 10, 15, 16 and 14 points.

**R** is the result in ATR(100) units for the engines, and in risk units (2 ATR(14)) for the US-Open trades.

**Cross-check.** The Python research engine reproduces `ASQ_LearnLab` in MetaTrader exactly on these data, year by year and model by model. For example, EURUSD gives −3,861.548 R and t −3.510 on both sides.

## Track 3: engine v1, history from 2001

The bars before 1999 on this server look daily rather than M5, so the runs start in 2001.

| Market | Years | Result (R) | Positive years | t |
|---|---|---|---|---|
| EURUSD | 19 | −3,861 | 5 | −3.51 |
| GBPUSD | 19 | −2,656 | 7 | −2.22 |
| USDJPY | 19 | +796 | 11 | +0.78 |
| USDCHF | 19 | −6,933 | 1 | −8.26 |
| AUDUSD | 19 | −1,805 | 4 | −2.74 |
| XAUUSD | 16 | +333 | 7 | +0.41 |

## Track 2: engine v2 with trading windows

Each candidate also gets one of five trading windows in server hours: all day, Asia 02-09, London 09-15, New York 15-21, and London + New York 09-21. The candidate learns and trades only inside its window, and the walk-forward chooses the window like any other setting. That gives 480 candidates.

| Market | Result (R) | Positive years | t | Window chosen for 2026 |
|---|---|---|---|---|
| EURUSD | −1,204 | 5 | −2.41 | New York |
| GBPUSD | −2,051 | 5 | −4.07 | Asia |
| USDJPY | +972 | 11 | +0.95 | all day |
| USDCHF | −4,441 | 4 | −5.25 | London |
| AUDUSD | −1,831 | 6 | −2.69 | all day |
| XAUUSD | +43 | 7 | +0.06 | all day |

## Track 1: learned filter on the US-Open breakout (XAUUSD)

**Primary model: the SafeScalperPro 4.2 rules.**

- 15-minute range from 14:00 GMT.
- Entry when an M5 close crosses the range within 240 minutes.
- EMA 50/200 trend filter.
- SL 2 ATR(14), TP 3 ATR(14), time exit after 96 bars.
- At most one long and one short per day.

This server follows US daylight saving time (GMT+2 / GMT+3): every week opens on Monday at 00:00 server time, including the weeks between the US and EU clock changes. The range therefore starts at 16:00 or 17:00 server time.

**Secondary model: a ridge regression on the 25 features, adjusted for the trade's direction.** It adds the range width and the breakout distance, both in ATR. It is trained only on trades closed before the year it filters. The walk-forward chooses between taking every signal and 16 filters (4 ridge strengths × 4 thresholds).

| Variant | Take every signal | Learned filter |
|---|---|---|
| Trend filter on (Pro 4.2) | −250.7 R, t −2.75 | −1.4 R, t −0.07 (16 to 38 trades/yr instead of about 190) |
| Trend filter off | −406.4 R, t −4.30 | −15.1 R, t −0.35 |

How the primary model's result splits by period and cost:

| Cost per entry | 2004-2021 | 2022-2025 |
|---|---|---|
| 0 points | +4.6 R | +81.8 R |
| 14 points | −217.3 R | +58.2 R |
| 25 points | −391.7 R | +39.6 R |

## Conclusions

1. **No track finds a consistent out-of-sample edge on M5 after costs.** The best case is USDJPY: t +0.8 with engine v1 and +0.95 with v2, below the bar of t ≥ 2. The engines pick the slowest teacher and the highest threshold almost every year: they trade as little as they can, because the costs dominate.
2. **Trading windows do not create an edge.** They reduce the losses on EURUSD and USDCHF, increase them on GBPUSD, and leave gold flat.
3. **The learned filter turns a losing primary model into a flat one, not into a profitable one.**
4. **The US-Open breakout on gold had no gross edge from 2004 to 2021 on these data** (+4.6 R before costs over 18 years). Its results come from 2022-2025, when gold rose strongly. The validation of September 2026 covered 2023-2026 only. The engine of SafeScalperPro 4.x and Prime 2.x should be presented and monitored as a recent-regime effect, not as a 20-year property.
5. **The holdout (2026) has now been seen for these six markets.** Any new method must be judged on the walk-forward years and on forward demo trading from December 2026.

## Caveats

- **Data.** These are one broker's demo data. A raw-spread account with low commission changes the cost line, not the gross result.
- **Exits.** For the US-Open study, a bar that touches both the stop and the target counts as a stop. The M5 bars hide the order of the two inside the bar.
- **Spread.** The cost per entry is constant over 25 years. Spreads on gold were wider in 2004-2010, so the costs of those years are, if anything, understated.

## Addendum: the Scalp Engine of SafeScalperPro 4.2 over 22 years

`python/research/scalp.py` replays the rules of `SSPScalp.mqh` (4.2) on the same M5 exports: 07:00-20:00 GMT, Bollinger (20, 2) + RSI(2) mean reversion, EMA 50/200 trend filter from 13:00 GMT, stop 1.5 / 2 ATR(14), target the Bollinger middle line, time stop 12 / 24 bars, spread filter 12 % of ATR, one position at a time. The cost of each trade is the recorded spread of its entry bar, plus 7 points of commission in the second line (a raw-spread account at $7 per lot). Trailing stop and partial close of 4.2 only manage US-Open positions, so they do not apply here.

| Market | Cost | R per trade | PF | to 2021 | 2022-2025 | 2026 | Positive years |
|---|---|---|---|---|---|---|---|
| XAUUSD (from 2004) | spread | +0.006 | 1.04 | +59 R | −13 R | +82 R | 12/21 |
| XAUUSD | spread + 7 | −0.049 | 0.99 | −946 R | −181 R | +68 R | 7/21 |
| EURUSD | spread | −0.010 | 0.96 | −270 R | +2 R | +70 R | 8/19 |
| GBPUSD | spread | −0.032 | 0.93 | −327 R | −226 R | +12 R | 3/19 |
| USDJPY | spread | −0.030 | 0.96 | −294 R | −187 R | +31 R | 2/15 |
| USDCHF | spread | −0.011 | 0.98 | −221 R | +108 R | −13 R | 6/15 |
| AUDUSD | spread | −0.025 | 0.96 | −175 R | −88 R | −15 R | 5/17 |

With 7 points of commission every forex pair loses in at least 15 of its years (PF 0.80-0.84).

Three changes were declared before they were run, on gold:

| Change | Cost | R per trade | PF | to 2021 | 2022-2025 | 2026 |
|---|---|---|---|---|---|---|
| Spread filter 6 % of ATR instead of 12 % | spread | −0.002 | 1.03 | −27 R | −97 R | +83 R |
| Only in the direction of the D1 trend (close vs SMA 100) | spread | +0.001 | 1.04 | −26 R | +3 R | +35 R |
| Trade only if the engine's own trades of the last 12 months are positive | spread | +0.022 | 1.05 | +230 R | −50 R | +82 R |
| same | spread + 7 | +0.009 | 1.05 | 0 R | −9 R | +59 R |
| same, last 3 months | spread + 7 | −0.007 | 1.02 | +16 R | −125 R | +66 R |

**Conclusion.** The Scalp Engine is close to break-even on gold before commission and loses after it; it loses on the five forex pairs. 2026 is positive on gold in every variant, which is what a backtest over the last months shows. None of the three changes creates an edge; the filter on the engine's own results only cuts the losses of the bad years. Years 2011-2019 on gold have few trades because the recorded spread of those years is often above 12 % of ATR(14).
