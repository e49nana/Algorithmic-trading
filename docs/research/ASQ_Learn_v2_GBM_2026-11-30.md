# ASQ Learn v2: pooled gradient boosting on M5 (research, 30 Nov 2026)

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
