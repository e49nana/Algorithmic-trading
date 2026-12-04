# ASQ Learn v2: pooled gradient boosting on M5 (research, 30 Nov 2026)

> **Correction (same day, 8 markets).** The fixed cost per entry used below hid two problems. With the recorded spread of each bar plus 7 points of commission, most of the result disappears: see "8 markets and realistic costs" at the end. The tables in between are kept as they were first reported.

## Design, fixed before the first run
- **Markets:** XAUUSD, EURUSD, GBPUSD, USDJPY, USDCHF (5 of the 8 Prime markets; USDCAD, NZDUSD and XAGUSD are still to export). MetaQuotes-Demo M5 from 2001 (gold from 2004).
- **Features (43, causal, scale-free):** the 23 non-time ASQ Learn features, returns over 1/3/12/48/288/1440 bars in ATR, two volatility ratios, position in the daily and weekly range and distance to their high and low, GMT hour (sin/cos), weekday, spread / ATR, candle wicks.
- **Target:** move from the next open over H bars, in ATR(100).
- **Model:** one LightGBM regression pooled over all markets, fixed settings (200 trees, 31 leaves, at least 5000 samples per leaf, L2 10), every 5th bar.
- **Walk-forward:** each year from 2005 is predicted by a model trained only on labels that ended before 1 January of that year.
- **Trade rule:** enter at the next open when |prediction| x ATR > all-in cost, hold H bars, one position per market, no trade across a market close. Costs per entry: EURUSD 10, GBPUSD 13, USDJPY 12, USDCHF 13, XAUUSD 25 points.
- **Added after the first run:** calibration. The prediction is multiplied by the slope of realised moves on predictions over the previous years' out-of-sample predictions only (pooled). The first run showed the raw predictions are about 1.3 to 2 times too large; the break-even rule then trades where the expected net is negative.

## Results (out-of-sample years, costs deducted, R = ATR(100))

| Variant | Portfolio | Trades | Positive years | t |
|---|---|---|---|---|
| H = 12 bars (1 h), raw | +1361 R | 187,299 | 13/22 | +0.81 |
| H = 48 bars (4 h), raw | -8744 R | 133,367 | 10/22 | -2.46 |
| H = 48, calibrated | +1707 R | 91,105 | 12/21 | +0.73 |
| **H = 12, calibrated** | **+5679 R** | **107,439** | **16/21** | **+3.36** |

H = 12 calibrated, by market: EURUSD +3121 R (20 of 21 years positive), GBPUSD +2022 R (15/21), USDCHF +753 R (11/21), USDJPY +449 R (12/21), XAUUSD -668 R (11/21).

Yearly portfolio R: 2006 +138, 2007 +120, 2008 -73, 2009 +1097, 2010 +1066, 2011 -55, 2012 +573, 2013 +168, 2014 +206, 2015 +337, 2016 +47, 2017 +385, 2018 -71, 2019 -325, 2020 +360, 2021 -19, 2022 +14, 2023 +642, 2024 +408, 2025 +623, 2026 +39.

## Checks (python/research/gbm_checks.py)

| Check | Portfolio | t |
|---|---|---|
| Costs x1.5, known to the rule | +1194 R | +1.21 |
| Costs x2, known to the rule | +539 R | +0.80 |
| Costs x1.5 paid, rule still at x1 | -3873 R | -2.47 |
| Entry one bar late | +1962 R | +1.32 |
| Predictions shuffled inside each market-year | -0.195 R per trade (the cost) | |

The model predicts: the correlation between prediction and realised move is about +0.04 in every market and every year, and the gross result is positive every year. **The net result depends on the cost.** The edge is about +0.05 R per trade after costs, against a cost of about 0.2 R per trade. One extra bar of delay removes two thirds of it.

## Limits
- Calibration was added after seeing the first run, and 4 variants were run: the t of the best variant is optimistic.
- The 2026 holdout had already been seen on these markets.
- One broker's demo data. The costs are assumptions; a real-tick backtest at the user's broker is the deciding test.
- Gold loses at 25 points per entry.

## Next
1. Add USDCAD, NZDUSD and XAGUSD and rerun the same design (no change).
2. Port to MQL5: the 43 features and the model as ONNX in the EA, then a real-tick backtest at the user's broker.

## 8 markets and realistic costs (added after the 5-market report)

USDCAD, NZDUSD and XAGUSD were added (costs 15, 15, 30 points, fixed before the run); the design is unchanged.

| Same model, H = 12, calibrated | Portfolio | Trades | Positive years | t |
|---|---|---|---|---|
| Fixed cost per market (as above) | +6798 R | 98,684 | 17/21 | +6.13 |
| Cost = max(fixed cost, recorded spread of the bar + 7 points), in the rule and in the result | **+1842 R** | 44,022 | 17/21 | +1.99 |
| Same, 2013-2026 only (spreads recorded for every market) | **+666 R** | | 10/14 | |

Where the fixed-cost result came from (`gbm_hours.py`):
- **Server midnight:** trades opened at server hour 0 make +3616 R with the fixed cost, but the median recorded spread at that hour is 36 points (rollover). With the bar's spread they lose 1601 R. The model learned the rollover spike of the bid price, which cannot be traded.
- **Early years:** recorded spreads were 20 to 50 points on EURUSD and USDCAD until about 2010, far above the fixed cost. NZDUSD has no spread recorded (0) before 2009 except 2006; its +1922 R of 2006-2009 rests on that gap.
- **Gold:** -884 R from 2013 to 2026 with realistic costs, -1282 R in 2024-2026 alone.

**Conclusion.** With realistic costs there is no robust edge in this design. What remains from 2013 to 2026 (+666 R over 14 years, mostly USDJPY and EURUSD) is small and comes after several variants were tried. The table costs of `gbm.py` must not be used again without the bar spread; any next design should learn and trade with the cost of each bar and keep out of the rollover hours from the start.

## v3: costs and rollover built in from the start (`gbm3.py`)

Rules fixed before the run (also in the script docstring): cost = max(table cost, larger spread of the entry and exit bars + 7 points), decision on the spread of the last closed bar; no entry and no learning from 23:00 to 01:59 server time; same model, walk-forward and past-only calibration; horizons 1, 2 and 4 hours; each year the horizon and the markets are chosen from the previous out-of-sample years only (a market trades if its own past result is above zero). Main judgement 2013-2026.

| | Full period | 2013-2026 |
|---|---|---|
| H = 1 h, all markets | +845 R, 10/21 years, t +0.94 | +204 R, 6/14 years, t +0.29 |
| H = 2 h, all markets | +666 R, 9/21, t +0.39 | -988 R, 4/14, t -0.75 |
| H = 4 h, all markets | -3208 R, 9/21, t -1.31 | -4692 R, 4/14, t -2.75 |
| **Walk-forward choice of horizon and markets** | +1801 R, 14/21, t +1.65 | **+297 R, 9/14, t +0.43** |

The walk-forward system keeps EURUSD and NZDUSD, adds USDJPY and USDCAD in some years, and drops the metals. Its gains come from 2006-2010 (when NZDUSD has no spread recorded); from 2013 the curve is flat (11,117 trades, 49.5 % winners).

**Conclusion of v2 and v3:** the model has some predictive power, but on M5 it is smaller than the real cost of a retail account. With costs and the rollover handled from the start, there is no edge to sell.

## v4: settings tuned on the past, up to the edge of overfitting (`gbm4.py`, 2 Dec 2026)

Fixed before the run: a capacity ladder of the model (A: 7 leaves, 100 trees; B: 15, 200; C: 31, 200 = v3; D: 63, 400; E: 127, 600), entry margins of 1, 1.25, 1.5 and 2 times the cost, 2-year walk-forward blocks, choice on 2009-2018, final test on 2019-2026 (never used for the choice). Costs include 7 points of commission.

| Rung, margin | In-sample 2009-2018 | Walk-forward 2009-2018 | Test 2019-2026 |
|---|---|---|---|
| C, 1.0 (v3) | +2712 R | +674 R (7/10) | -1096 R (0/8) |
| **D, 1.25 (chosen)** | **+3284 R** | **+1195 R (9/10)** | **-635 R (3/8)** |
| E, 1.5 | +2703 R | +558 R (10/10) | -48 R (5/8) |

The walk-forward result rises from A to D and falls at E, while the in-sample result keeps rising: D is the most complex rung that still generalises on 2009-2018. On 2019-2026 every setting loses with 7 points of commission; with the spread only (the MetaQuotes-Demo tester), D at 1.25 makes +263 R (6/8 years). By market on the test, with the spread only: USDJPY +342 R, EURUSD +249 R, gold -227 R, silver -62 R, the other pairs between -33 and +23 R.

Backtest simulation of the EA with this model (`gbm3_tester.py`: open prices, spread of each bar, no commission, 10 000 USD per market, risk 0.5 % at the 5-ATR stop), walk-forward 2010-2026: EURUSD +153 % (max DD 7 %), USDJPY +113 % (8 %), GBPUSD +35 % (11 %), XAUUSD +15 % (25 %), USDCHF +14 %, NZDUSD +9 %, USDCAD +8 %, XAGUSD -16 %.

The model in the EA (`ASQ_Learn4_D.onnx`, 1.9 MB, not in git) is rung D trained on every bar to 30 Nov 2026, calibration slope 0.3776, margin 1.25.

## Confirmation filter and engine settings, tuned up to the edge of overfitting (2 Dec 2026)

**Confirmation filter** (`confirm_filter.py`): the 15 market features of the former Overfit module plus direction and engine, a regression tree on the result of each past trade of the two Pro 4.2 engines on XAUUSD M5 (25,638 trades, 2004-2026), active the same way in backtest and live. Depth ladder 1 to unlimited, yearly walk-forward, choice on 2009-2018, test 2019-2026.

| Depth | In-sample 2009-2018 | Walk-forward 2009-2018 | Test 2019-2026 |
|---|---|---|---|
| no filter | | -154 R (2/10) | -176 R (2/8) |
| 6 | +185 R | -38 R | +69 R |
| **12 (chosen)** | +612 R | **+11 R (6/10)** | **-26 R (3/8)** |
| unlimited | +1235 R | -63 R | -86 R |

The in-sample result keeps rising with the depth; out of sample every depth stays near zero. The filter cuts the losses of the engines by trading less; it does not create an edge.

**Engine settings** (`opt_engines.py`), each year the setting with the best result over all previous years:

| Engine | Pro 4.2 setting, 2009-2018 / 2019-2026 | Walk-forward, 2009-2018 / 2019-2026 | Setting chosen for 2027 |
|---|---|---|---|
| US-Open (24 settings, 25 points) | -236 R / -4 R | -186 R / -9 R | range 30 min, window 120 min, SL 2, TP 4 ATR |
| Scalp (48 settings, spread + 7 points) | +82 R / -172 R | +84 R (8/10) / -16 R (2/8) | RSI(2) 5/95, Bollinger 2.0, SL 1.5/2 ATR, 12/24 bars, US session only |

Even the setting chosen after seeing every year (pure overfit) stays near zero for the US-Open engine (-161 R / +6 R). The walk-forward scalp setting cuts the 2019-2026 loss from -172 R to -16 R.

## v5: trading rules re-tuned and a walk-forward model set inside the EAs (4 Dec 2026)

**Rules** (`gbm5.py`), on the walk-forward predictions of rung D, choice on 2009-2018, test 2019-2026. Two exits were compared: "fixed" (out after 12 bars, v4) and "extend" (a new signal in the same direction pushes the exit 12 bars further, a signal in the other direction closes and reverses). The entry margin was then chosen per market among 1.0, 1.25, 1.5, 2.0 and 3.0 times the cost. Costs: "real" = max(floor, spread paid + 7 points); "tester" = the spread only.

| Exit, margin for all | Validation 2009-2018 (real costs) |
|---|---|
| fixed, 1.25 | +1224 R |
| **extend, 1.25** | **+1456 R** |
| extend, 1.0 | +1445 R |

| Market | Margin | Test 2019-2026, v4 (real) | Test v5 (real) | Test v5 (tester) | Tester 2015-2026, 0.5 % risk | Max DD |
|---|---|---|---|---|---|---|
| XAUUSD | 1.0 | -534 R | -363 R | +225 R | +18.5 % | 19.9 % |
| XAGUSD | 1.0 | -87 R | -172 R | -154 R | -26.1 % | 33.2 % |
| EURUSD | 1.25 | +129 R | +179 R | +328 R | +97.7 % | 8.0 % |
| GBPUSD | 1.25 | -56 R | -60 R | +80 R | +30.1 % | 9.0 % |
| USDJPY | 1.25 | +336 R | +306 R | +465 R | +77.4 % | 6.5 % |
| USDCHF | 1.25 | +8 R | +6 R | +35 R | +9.7 % | 3.5 % |
| USDCAD | 1.25 | -53 R | -58 R | -9 R | +17.9 % | 12.1 % |
| NZDUSD | 1.0 | -22 R | -47 R | -21 R | +3.0 % | 5.8 % |
| **Portfolio** | | **-278 R** | **-209 R** | **+950 R** | | |

(The v4 figure is recomputed here with the safety stop and bid/ask costs of the EA; `gbm4.py` reported -635 R without them.)

**Walk-forward model set** (`gbm5_models.py`). The EAs used one model trained up to 30 Nov 2026: a customer backtest of any earlier year was traded by a model that had learned it, so the curve was better than what live trading can deliver. The EAs now carry ten rung-D models, one per 2-year block from 2007, each trained only on labels that ended before 1 January of its first year, with the calibration slope of the walk-forward predictions made before that date (0.38 to 0.46), plus the final model. On every bar the engine uses the newest model whose training ended before the bar: a Strategy Tester run is out-of-sample year by year, live trading uses the final model, and the code is the same in both. Each exported model reproduces the research predictions of its block (largest difference 0.014 in ATR units). The ten models weigh 18.8 MB (not in git); each compiled EA grows to about 6 MB.

**In the EAs** (`ASQ_LearnML.mqh` v5): the extend exit, the per-market margins, the model set, and a Machine Learning panel shared by Pro, Prime, AnaCristina and Quant Valencia Gold: model in use and the date its training ended, one row per symbol (expected move, gauge of the move against the entry threshold, state), an out-of-sample check of the last 300 bars (signals scored on the move that followed, each with the model valid at its bar), buttons ML ON/OFF, VIEW (chart drawings), SCORE and minimise, read by polling so they work in the visual Strategy Tester too. On the chart: the expected path of the next hour against the no-trade zone, and a dotted line where the training of the model in use ended.

## The ML engine as a co-pilot of the classic engines (4 Dec 2026)

**Question.** In a backtest most trades come from the ML engine. On XAUUSD (real costs) it takes 465 to 3 702 trades a year from 2020 against about 190 for the US-Open Range engine and 1 100 to 1 600 for the Scalp Engine; in 2026 it is 3 702 against 172 and 1 463. Pro, AnaCristina and Valencia count only their own magic number for their position limits, so the classic engines are never blocked by an ML position; they are only outnumbered. Prime was the exception: its ML positions counted in the 2 % portfolio risk cap and could starve the other engines (fixed in Prime 2.2: the ML engine has its own budget, 1 % by default, and at most half of the maximum positions).

**Test** (`ml_copilot.py`). Can the forecast filter the entries of the SafeScalperPro 4.2 engines (replicas of `confirm_filter.py`, XAUUSD M5) instead of only trading on its own? The forecast is the walk-forward prediction used by the EAs, known at the close of the bar before the classic entry. Rules fixed before the run, no parameter fitted; choice on 2009-2018, test 2019-2026.

| Rule | Validation 2009-2018 | Test 2019-2026 |
|---|---|---|
| none (every classic trade) | -154.0 R (2/10 years, 5 531 trades) | -175.6 R (2/8, 12 050) |
| veto_strong (skip when the forecast points the other way with edge >= 1) | -132.6 R (2/10, 5 242) | -178.5 R (2/8, 11 078) |
| veto_any (skip when the forecast points the other way) | +30.8 R (5/10, 2 226) | +45.7 R (4/8, 6 244) |
| **confirm (keep only when the forecast agrees with edge >= 0.5)** | **+76.9 R (8/10, 475)** | **+113.4 R (5/8, 2 591)** |

By engine with the chosen rule: US-Open +7.0 R / +12.0 R, Scalp +69.9 R / +101.5 R (validation / test). The classic engines become positive in both windows, at the price of far fewer trades (9 % of the classic trades kept in validation, 21 % in test). This is measured on the two Pro engines only: the strategies of Valencia, AnaCristina and the Prime classic engine have no replica, so the rule is not validated for them.

**Trade count against curve quality** (`ml_balance.py`, XAUUSD, 0.5 % risk per classic trade, ML at 0.5 % x 0.5 at its 5-ATR stop, returns added without compounding). "Tester" = the spread only, as the MT5 Strategy Tester charges it on an account without commission; "real" = what live trading pays.

| Setting, 2015-2026 | Trades / year | Tester: return, max DD, positive years | Real: return, max DD, positive years | ML share |
|---|---|---|---|---|
| classic engines alone | 1 079 | +63 %, 54 %, 7/12 | -119 %, 190 %, 2/12 | 0 % |
| ML engine alone | 799 | +12 %, 11 %, 8/12 | -19 %, 24 %, 3/12 | 100 % |
| both, nothing filtered (today) | 1 879 | +75 %, 57 %, 7/12 | -138 %, 202 %, 2/12 | 43 % |
| ML + classic not contradicted | 1 353 | +118 %, 43 %, 8/12 | -7 %, 68 %, 5/12 | 59 % |
| **ML + classic confirmed** | **1 017** | **+100 %, 33 %, 10/12** | **+42 %, 38 %, 9/12** | 79 % |
| classic confirmed, no ML trade | 218 | +88 %, 24 %, 10/12 | +61 %, 27 %, 9/12 | 0 % |

ML + confirmed classic trades is the only setting that keeps about four trades a day and stays positive with real costs; in 2009-2018 it is positive every year with both cost models.
