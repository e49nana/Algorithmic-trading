# Algorithmic Trading — AlgoSphere Quant open-source tools

[![CI](https://github.com/e49nana/algorithmic-trading/actions/workflows/ci.yml/badge.svg)](https://github.com/e49nana/algorithmic-trading/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![MetaTrader 5](https://img.shields.io/badge/MetaTrader_5-MQL5-1f6feb)
![NinjaTrader 8](https://img.shields.io/badge/NinjaTrader_8-C%23-6e40c9)
![Python](https://img.shields.io/badge/Python-3.10%2B-3776ab)

**Open-source tools for MetaTrader 5 and NinjaTrader 8 that handle everything around a trading signal: risk, prop-firm rules, news, costs and walk-forward testing.**

Most of the work in an automated strategy is not the entry signal. It is the lot size, the drawdown limits, the rules of a prop-firm challenge, the news calendar, the spread and commission, and a backtest that never sees the future. This repository holds the programs that take care of those parts, with their source, their tests and the research behind them, including the results that came out negative.

**Highlights**

- **Walk-forward learning engine for MQL5 (ASQ Learn).** Every year is traded by a model fitted on earlier years only. The engine is checked against a Python reference and by a self-test that runs inside MetaTrader.
- **Prop-firm and risk tools.** Challenge monitor (daily and maximum drawdown, target, deadline), drag-and-drop R:R planner, risk-based lot sizing, anti-tilt engine, economic-news filter.
- **Scalping EA for XAUUSD M5 (ASQ Safe Scalping).** Presets and a Monte Carlo report included. No martingale, grid or hedging.
- **Smart Money Concepts for NinjaTrader 8.** 10 indicators (order blocks, fair value gaps, CHoCH, liquidity) and 5 strategies.
- **Python Monte Carlo module.** Drawdown distributions, risk of ruin, Value at Risk; vectorised with NumPy and reproducible.
- **Research and checks in the open.** M5 studies from 2001 to 2026 after spread and commission, negative results included. CI checks every pull request: layout, includes, secrets and 42 Python tests.

<p align="center">
<img src="docs/images/ASQ_CommandDesk_Dashboard.png" width="48%" alt="ASQ CommandDesk: one-click orders, staged take-profits and live metrics"/>
<img src="docs/images/ASQ_PropGuard_Screenshot.png" width="48%" alt="ASQ PropGuard: prop-firm challenge monitor"/>
</p>

Everything here is the free, open-source side of [AlgoSphere Quant](https://www.mql5.com/en/users/robin2.0). Paid products are sold on the MQL5 Market and their source is not in this repository.

| Area | Content | Folder |
|---|---|---|
| MetaTrader 5 | 6 Expert Advisors, 3 example EAs, 3 indicators, 4 scripts, 10 include libraries, a learning engine (6 modules), 5 presets | [`mql5/`](mql5) |
| NinjaTrader 8 | 10 indicators, 5 strategies | [`ninjatrader/`](ninjatrader) |
| Python | Monte Carlo simulations for trading and risk, reference implementation of the ASQ Learn engine, 42 tests | [`python/`](python) |
| Docs | Risk framework, product pages, Monte Carlo report | [`docs/`](docs) |

---

## Quick start — MetaTrader 5

1. Download the repository (**Code → Download ZIP**) or clone it.
2. In MetaTrader 5: **File → Open Data Folder**, then open the `MQL5` folder.
3. Copy the **contents** of this repository's `mql5/` folder into it. `Experts`, `Indicators`, `Scripts`, `Include` and `Presets` merge with the folders already there.
4. In MetaEditor, compile the programs you want under `Experts/AlgoSphere`, `Indicators/AlgoSphere` and `Scripts/AlgoSphere`.

The `mql5/` folder mirrors the terminal's own `MQL5` folder, so every `#include` resolves without editing.

---

## MetaTrader 5 catalogue

### Expert Advisors — `mql5/Experts/AlgoSphere/`

| Program | What it does | Docs |
|---|---|---|
| `ASQ_SafeScalping.mq5` | Breakout scalping EA for XAUUSD M5: EMA 50/200 trend, RSI, breakout, optional H1 confirmation, trailing, partial close at TP1, daily trade cap, peak drawdown stop. No martingale, grid or hedging. Uses `Include/ASQSafeScalping/`. | [product page](docs/products/ASQ_SafeScalping.md) · [Monte Carlo report](docs/reports/ASQ_SafeScalping_MonteCarlo_XAUUSD_M5.html) |
| `ASQ_CommandDesk.mq5` | Command center for manual traders: one-click orders, hotkeys (B/S/X/R), staged multi-TP, adaptive trailing, drawdown guard, live R:R and metrics. | [screenshot](docs/images/ASQ_CommandDesk_Dashboard.png) · [how it works](docs/images/ASQ_CommandDesk_HowItWorks.png) |
| `ASQ_EquityCurve.mq5` | Live equity and balance curve on the chart: 4 display modes, drawdown, high-water mark, daily P&L, profit factor, streaks. | [screenshot](docs/images/ASQ_EquityCurve_Panel.png) |
| `ASQ_LearnTrader.mq5` | Trades the ASQ Learn model, one decision per bar. FILE mode loads the model saved by `ASQ_LearnLab` (`test` for the holdout backtest, `live` to trade); SELF mode learns inside the EA and relearns every N months, a true walk-forward in the Strategy Tester. | [product page](docs/products/ASQ_Learn.md) |
| `ASQ_Learn3.mq5` (folder `ASQ_Learn3/`) | ASQ Learn v3, research EA: a gradient-boosting model learned on the M5 history of 8 markets (2001-2026), embedded as ONNX, 43 causal features, predicts the move of the next hour. Enters when the expected move exceeds spread and commission, no entry from 23:00 to 01:59 server time (rollover), holds 12 bars, one position per symbol, lot sized at 0.5 % risk at the safety stop. The research behind it finds no edge after real retail costs: for study in the Strategy Tester, not for live trading. | [research](docs/research/ASQ_Learn_v2_GBM_2026-11-30.md) |
| `ASQ_LearnDemo.mq5` | Demo of the ASQ Learn engine for the Strategy Tester in visual mode: panel (model, evidence, signal, position, result), end-of-learning and relearning lines, one line per trade. With the default `live` model a backtest of the past is in-sample; the `test` model (learned until 2025) makes 2026 out-of-sample. | [product page](docs/products/ASQ_Learn.md) |

**Examples** — `mql5/Experts/AlgoSphere/Examples/`: each one shows how to wire a library into an EA.

| Program | Library shown |
|---|---|
| `ASQ_NewsFilter_Demo.mq5` | `ASQ_NewsFilter.mqh` |
| `ASQ_RecoveryEngine_Demo.mq5` | `ASQ_RecoveryEngine.mqh` |
| `ASQ_TelegramNotifier_Demo.mq5` | `ASQ_TelegramNotifier.mqh` |

### Indicators — `mql5/Indicators/AlgoSphere/`

| Program | What it does | Docs |
|---|---|---|
| `ASQ_PropGuard.mq5` | Prop-firm challenge monitor: daily and maximum drawdown, profit target, trading days, deadline, 7 firm presets. **The auto-close option does not work yet**, see [Known issues](#known-issues). | [product page](docs/products/ASQ_PropGuard.md) |
| `ASQ_RiskReward.mq5` | Visual trade planner: drag entry/SL/TP lines, live R:R, lot size, up to 3 TPs, risk and reward in account currency. | [product page](docs/products/ASQ_RiskReward.md) |
| `ASQ_SpreadLogger.mq5` | Live spread histogram, statistics panel, threshold alerts and per-tick CSV export. | — |

### Scripts — `mql5/Scripts/AlgoSphere/`

| Program | What it does | Docs |
|---|---|---|
| `ASQ_JournalExport.mq5` | One-click CSV export of the trade history with R:R, win rate, expectancy, streaks, best/worst trade and average duration. | [product page](docs/products/ASQ_JournalExport.md) |
| `ASQ_LearnLab.mq5` | Learns on the whole terminal history, one calendar year at a time and never with the future, then runs a single final test on the holdout (2026 by default). Takes the chart symbol or a list (`EURUSD,XAUUSD,...`) and ends with a summary table per symbol. Prints a yearly out-of-sample table and saves a test model, a live model, the live model as MQL5 code and CSV reports. | [product page](docs/products/ASQ_Learn.md) |
| `ASQ_ExportRates.mq5` | Exports the closed bars of a list of symbols to binary files in `Common\Files\ASQ_Learn\export`, for research outside MetaTrader (`python/research/`). | [research](docs/research/ASQ_Learn_M5_scalping_2026-11-30.md) |
| `ASQ_LearnSelfTest.mq5` | Test program of the compiled ASQ Learn engine: runs it on synthetic prices made by the same integer generator as the Python reference and checks the walk-forward year by year against the Python golden values, plus no look-ahead, no edge on random walks, feature parity, model files. Prints PASS/FAIL per test. | [product page](docs/products/ASQ_Learn.md#test-program) |

### Libraries — `mql5/Include/`

| File | Purpose |
|---|---|
| `AlgoSphere/ASQ_NewsFilter.mqh` | Economic-calendar guard (MQL5 Calendar API): blocks trading around events, cooldowns, intensity score, next-events panel. |
| `AlgoSphere/ASQ_RecoveryEngine.mqh` | Anti-tilt risk control: revenge-trade guard, heat score, risk reduction after losses, martingale protection. |
| `AlgoSphere/ASQ_TelegramNotifier.mqh` | Telegram alerts: trade events, daily/weekly summaries, several chats, silent hours, retry queue. Token and chat ID are inputs, never constants. |
| `AlgoSphere/PositionSizer.mqh` | Risk-based lot sizing from stop distance, tick value and broker volume limits. |
| `AlgoSphere/StopLossManager.mqh` | Stop-loss placement and management helpers. |
| `AlgoSphere/SpreadMonitor.mqh` | Spread statistics and filtering. |
| `AlgoSphere/Learn/ASQ_Learn.mqh` | ASQ Learn: the single include for EAs and scripts. [Product page](docs/products/ASQ_Learn.md). |
| `AlgoSphere/Learn/ASQ_Learn_Features.mqh` | ASQ Learn: 25 causal features in ATR units, finite memory (a 3,000-bar window equals the full history). |
| `AlgoSphere/Learn/ASQ_Learn_Teacher.mqh` | ASQ Learn: the teacher, perfect swing trades of K x ATR(100), each label with the bar where it became known. |
| `AlgoSphere/Learn/ASQ_Learn_Model.mqh` | ASQ Learn: ridge regression from running sums, model save/load, model export as MQL5 code. |
| `AlgoSphere/Learn/ASQ_Learn_Engine.mqh` | ASQ Learn: anchored yearly walk-forward with nested model selection among 96 candidates, holdout, reports. |
| `AlgoSphere/Learn/ASQ_Learn_Agent.mqh` | ASQ Learn: what an EA uses, `Direction()` once per bar, from a file, a compiled model or self-learning. |
| `ASQSafeScalping/ASQCore.mqh` | Safe Scalping: enums, structs, logging, utilities. |
| `ASQSafeScalping/ASQStrategy.mqh` | Safe Scalping: 7-condition signal engine. |
| `ASQSafeScalping/ASQTrading.mqh` | Safe Scalping: execution, risk, break-even, trailing, partial close, peak drawdown. |
| `ASQSafeScalping/ASQDashboard.mqh` | Safe Scalping: on-chart cockpit and analytics panel. |

### Presets — `mql5/Presets/ASQ_SafeScalping/`

The production preset for XAUUSD M5 and the four `.set` files of the optimisation workflow, explained in the [Safe Scalping product page](docs/products/ASQ_SafeScalping.md#preset-files).

### Screenshots

<p align="center">
<img src="docs/images/ASQ_NewsFilter_Dashboard.png" width="48%" alt="ASQ NewsFilter demo"/>
<img src="docs/images/ASQ_RecoveryEngine_Dashboard.png" width="48%" alt="ASQ RecoveryEngine demo"/>
</p>
<p align="center">
<img src="docs/images/ASQ_EquityCurve_Panel.png" width="48%" alt="ASQ EquityCurve panel"/>
<img src="docs/images/ASQ_RiskReward_Screenshot.png" width="48%" alt="ASQ RiskReward planner"/>
</p>

More in [`docs/images/`](docs/images).

---

## NinjaTrader 8 — `ninjatrader/`

**Install:** copy the `.cs` files into `Documents/NinjaTrader 8/bin/Custom/Indicators` (or `Strategies`), then compile from the NinjaScript Editor (F5).

### Indicators

| File | What it does |
|---|---|
| `SMC_LiquidityMaster.cs` | Smart Money Concepts liquidity: sell-side/buy-side liquidity, grabs, traps, points of interest, trendlines, M15 + H4. |
| `LiquidityZonesWithTrendlines.cs` | Buy/sell-side liquidity from equal highs/lows and trendlines. |
| `OrderBlockDetector.cs` | Bullish and bearish order blocks after a break of structure; levels exposed to strategies. |
| `FairValueGapDetector.cs` | Bullish and bearish fair value gaps. |
| `ChangeOfCharacterDetector.cs` | Change of character (CHoCH) with structure-break validation. |
| `PremiumDiscountZones.cs` | Premium and discount zones from Fibonacci levels, automatic trend detection. |
| `Anissa20.cs` | Swing structure: break of structure, order blocks, CHoCH, market structure breaks, session-aware alerts. |
| `Sola1.cs` | Swing breakout on NinjaTrader's native Swing, with CHoCH, volume and retest filters. |
| `DominantMovement.cs` | Dominant directional movement oscillator. |
| `Ichimoku.cs` | Ichimoku cloud (Tenkan, Kijun, Senkou A/B, Chikou). |

### Strategies

| File | What it does |
|---|---|
| `SophonScalpingStrategy.cs` | Multi-pattern scalping on EMA 19 with confluence scoring. |
| `LiquiditySweepProM15_Advanced.cs` | Liquidity-sweep entries on M15 with break-even and trailing. |
| `ZScoreMeanReversionStrategy.cs` | Z-score mean reversion: long at −threshold, short at +threshold, exit near the mean. |
| `DollarBasedSwingBreakStrategy.cs` | Swing-break entries with fixed dollar stop and target. |
| `TwoBarsStrategy.cs` | Two-bar pattern strategy. |

---

## Python — `python/`

`monte_carlo.py` simulates equity curves, final-capital and maximum-drawdown distributions, risk of ruin, GBM price paths, European option prices and Value at Risk. Every function is vectorised with NumPy and reproducible with `seed=`.

```bash
cd python
pip install -r requirements-dev.txt
pytest            # 42 tests, incl. option prices checked against Black-Scholes and the ASQ Learn engine
python monte_carlo.py
python asq_learn_ref.py   # golden values for the MQL5 self-test
```

`asq_learn_ref.py` is the reference implementation of the [ASQ Learn](docs/products/ASQ_Learn.md) engine, operation by operation. `tests/test_asq_learn.py` checks the method through it: no future bar in the features or the labels, no edge found on random walks, an edge found on persistent trends, the choice made for a year unchanged when every later bar is rewritten, the holdout never reaching the test model. It also checks that the golden values in `ASQ_LearnSelfTest.mq5` are the current ones.

`research/` holds the research version of the engine (numba) used on real bars exported by `ASQ_ExportRates.mq5`: the three M5 scalping tracks of 30.11.2026 and their results are in [docs/research](docs/research/ASQ_Learn_M5_scalping_2026-11-30.md). It needs `numba` on top of the requirements and is not run by CI.

```python
from monte_carlo import simulate_drawdown, risk_of_ruin

dd = simulate_drawdown(win_rate=0.55, avg_win=1.5, avg_loss=1.0, n_trades=200, risk_per_trade=0.01, seed=1)
print(f"95th percentile max drawdown: {dd.percentile_95:.1%}")
print(f"P(lose 30% within 500 trades at 2% risk): {risk_of_ruin(0.55, 1.5, 1.0, 0.02, 0.3, 500, seed=1):.2%}")
```

---

## Risk framework

The rules behind the EAs: [`docs/risk/`](docs/risk/README.md) — position sizing, drawdown recovery and Monte Carlo validation.

---

## Repository layout

```
algorithmic-trading/
├── mql5/                    # mirror of the terminal's MQL5 folder
│   ├── Experts/AlgoSphere/  #   EAs, Examples/ for the libraries
│   ├── Indicators/AlgoSphere/
│   ├── Scripts/AlgoSphere/
│   ├── Include/             #   AlgoSphere/ libraries (Learn/ engine), ASQSafeScalping/ modules
│   └── Presets/             #   .set files
├── ninjatrader/             # Indicators/, Strategies/ (NinjaScript C#)
├── python/                  # monte_carlo.py + tests/
├── docs/                    # risk/, products/, reports/, images/
├── tools/check_repo.py      # repository checks, run by CI
├── .github/                 # CI workflow, PR and issue templates
└── CHANGELOG.md, CONTRIBUTING.md, SECURITY.md
```

## Quality gates

Every pull request runs three jobs ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)):

| Job | Checks |
|---|---|
| Repository checks | `tools/check_repo.py`: no archives, binaries or oversized files; no tokens, keys or hard-coded chat IDs; UTF-8 sources; MQL5 files in the right folder with the right event handlers; every `#include` resolves; no trade calls inside indicators; copyright and version present; no broken links; every source file listed in this README. |
| Python tests | `ruff` lint and format, `pytest` (42 tests). |
| Secret scan | gitleaks on the commits of the pull request. |

Run the same checks locally before pushing:

```bash
python tools/check_repo.py
cd python && ruff check . && pytest
```

MetaEditor and NinjaScript compilation are not automated (Windows-only tools): compile before opening a pull request, as the [PR checklist](.github/pull_request_template.md) asks. Builds (`.ex5`, packages) go to [GitHub Releases](https://github.com/e49nana/algorithmic-trading/releases), never into git.

## Known issues

- **`ASQ_PropGuard` auto-close does not run.** It is an indicator, and MetaTrader refuses trade functions inside indicators (error 4014), so its `PositionClose()` calls fail. Monitoring and alerts work; closing positions automatically needs the protection moved to an Expert Advisor. Tracked in `KNOWN_ISSUES` of `tools/check_repo.py`.

## Contributing

Bug reports, fixes and new tools are welcome. [`CONTRIBUTING.md`](CONTRIBUTING.md) explains the layout rules, the local checks and what a pull request needs. Security problems go through the private channel described in [`SECURITY.md`](SECURITY.md).

## Related repositories

- [e49nana/lokus-research](https://github.com/e49nana/lokus-research) — quantitative research on intraday futures (walk-forward backtesting).
- [e49nana/Djibril-AI](https://github.com/e49nana/Djibril-AI) — crude-oil trading system driven by geopolitical analysis (FastAPI, React, MetaTrader 5 EA).

## Disclaimer

Trading involves significant risk of loss. This code is provided for education and research. Backtest and Monte Carlo results describe the past and do not guarantee future results. Test on a demo account before any live use.

## Author and license

**Emmanuel Nana Nana** — AlgoSphere Quant · [MQL5 profile](https://www.mql5.com/en/users/robin2.0) · B.Sc. Applied Mathematics & Physics, TH Nürnberg

Code in this repository: [MIT](LICENSE). AlgoSphere Quant paid products: proprietary.
