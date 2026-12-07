# Changelog

Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Each product keeps its own version in `#property version`; this file records repository-level changes.

## 2026-12-07 — Presentation and contribution guide

### Changed
- README: the introduction now says which problem the repository addresses (everything around a trading signal: risk, prop-firm rules, news, costs, walk-forward testing), followed by six highlights and two screenshots. Platform badges added. The screenshot section shows the other panels instead of repeating the two at the top. The overview table counted 4 Expert Advisors instead of 6.

### Added
- `CONTRIBUTING.md`: how to report a bug or propose a tool, the layout rules enforced by `tools/check_repo.py`, the local checks and what a pull request needs.
- Feature request form in `.github/ISSUE_TEMPLATE/`, next to the bug report form.

## 2026-11-30 — ASQ Learn MT5 package

### Added
- `ASQ_LearnDemo` 1.01, a demo EA to watch ASQ Learn in the Strategy Tester (visual mode). It trades the engine's decision like `ASQ_LearnTrader` and shows a panel (model, walk-forward evidence, in-sample or out-of-sample data, decision, strength, position, trades, result), the end-of-learning line, one line per relearning in SELF mode, entry arrows and one line per trade. Default: model `live`, learned on the whole history, so a backtest of the past is in-sample (the panel says so in red); model `test` makes 2026 out-of-sample. Optional safety stop in ATR.

### Changed
- `ASQ_LearnLab` 1.03 and `ASQ_LearnTrader` 1.01 default to M5 (scalping). `ASQ_LearnLab` starts its history on 2001.01.01, because many brokers store M5 bars before 2001 as daily bars.

### Removed from known issues
- ASQ Learn compiles in MetaEditor with 0 errors and 0 warnings, and `ASQ_LearnSelfTest` passes on the compiled engine.

## 2026-11-29 — ASQ Learn 1.00

### Added
- **ASQ Learn**, a walk-forward learning engine for MQL5 (`mql5/Include/AlgoSphere/Learn/`), with the script `ASQ_LearnLab` and the EA `ASQ_LearnTrader`. It replaces in-sample rule mining: every calendar year is traded by a model fitted on the years before it only, and the model and its settings are chosen on their past out-of-sample record. The holdout (2026 by default) is tested once at the end. 96 candidates: 84 ridge models that imitate perfect swing trades in ATR units, and 12 simple rules. Models can be loaded from a file, compiled into an EA (for Market products) or learned inside the EA. See the [product page](docs/products/ASQ_Learn.md).
- **`ASQ_LearnLab` 1.02** learns a list of symbols in one run (`InpSymbols`, e.g. `EURUSD:10,XAUUSD:25,GBPUSD:13`, with an optional all-in cost per entry in points for each symbol, which matters most for scalping timeframes). It waits up to 60 s per symbol for a long M1/M5 history to download. Each symbol uses its own cost and gets its own report, models and CSV files. The run ends with a summary table and `summary_<TF>.csv`: out-of-sample years, engine and best-past-rule results, holdout and verdict.
- **Test program for ASQ Learn.**
  - `python/asq_learn_ref.py` is a reference implementation of the engine, operation by operation.
  - `python/tests/test_asq_learn.py` adds 13 tests: no look-ahead in features and labels, no edge on random walks, an edge on persistent trends, a year's choice unchanged when the future is rewritten, a holdout that never reaches the test model, and golden values kept in sync with the MQL5 self-test.
  - `mql5/Scripts/AlgoSphere/ASQ_LearnSelfTest.mq5` runs the compiled engine on the same synthetic prices (identical integer generator) and compares it year by year with the Python golden values.

- `ASQ_ExportRates.mq5`, which exports bars for research, and `python/research/`, the research version of the engine on real bars. Results: [ASQ Learn on M5, three scalping tracks](docs/research/ASQ_Learn_M5_scalping_2026-11-30.md).
  - On M5 after costs, from 2001, no consistent out-of-sample edge, whether with engine v1, engine v2 with trading windows, or a learned filter on the US-Open breakout.
  - The US-Open breakout on gold had no gross edge from 2004 to 2021 on these data; its results come from 2022-2025.

### Fixed
- ASQ Learn: a year's out-of-sample result, used to choose the model of the next year, included the result of its last two bars, which is realised in the next year. The evidence now stops two bars before the end of the year.

### Known issues
- ASQ Learn has not been compiled in MetaEditor yet. Its logic was checked against a Python reference (identical yearly results) and on synthetic data (no edge on a random walk, edge on persistent trends), not on market data.

## 2026-11-27 — Repository restructure

### Changed
- `mql5/` now mirrors the terminal's `MQL5` folder (`Experts/`, `Indicators/`, `Scripts/`, `Include/`, `Presets/`): copy it as is and every `#include` resolves. Example EAs include libraries with `<AlgoSphere\...>`.
- `ninjatrader/` split into `Indicators/` and `Strategies/`; `DollarBasedSwingBreakStrategy.cs` moved to `Strategies/`, `Sola1.cs` to `Indicators/`.
- Risk notes moved to `docs/risk/` (Monte Carlo note renumbered 03); product pages in `docs/products/`, screenshots in `docs/images/`.
- Version suffix dropped from file names (`ASQ_CommandDesk_v1.00.mq5` → `ASQ_CommandDesk.mq5`); versions live in `#property version`.
- `python/monte_carlo.py` rewritten: vectorised with NumPy (risk of ruin on 10,000 × 500 trades: 1.2 s → 0.07 s), reproducible with `seed=`, input validation, no SciPy dependency. `monte_carlo()` now passes a `numpy.random.Generator` to the simulated function.

### Added
- Sources of ASQ PropGuard v2, ASQ RiskReward v2, ASQ JournalExport v2 and ASQ Safe Scalping v1.10, previously only inside zip files, with their presets, Monte Carlo report and product pages.
- `tools/check_repo.py` and a GitHub Actions workflow (repository checks, Python lint and 29 tests, gitleaks).
- `.gitattributes`, `.editorconfig`, `SECURITY.md`, pull-request and bug-report templates.

### Fixed
- **ASQ Safe Scalping 1.11** — in risk mode, a lot below the broker minimum was raised to the minimum, so the trade risked more than the configured percentage. The trade is now skipped and logged; the risk lot is rounded down to the volume step. Fixed-lot mode (the default) is unchanged.
- `docs/risk/README.md` — the NinjaScript sizing example ignored the instrument's point value and over-sized futures positions (5× on MES).
- Broken links between the risk notes.

### Removed from the public tree (kept in git history and in a private export)
- Commercial packages and third-party or co-owned code: AlgoSphere Quant suite v2.10, Sophon packages, CorrelationMatrixPro, TradingAnalyticsSuite, AVGoldAsianBreakout, SMC_LiquidityMap, ExMachina legacy sources and screenshots, AnaCristina screenshots.
- Superseded versions: SafeScalperPro v3 (replaced by ASQ Safe Scalping 1.11), ASQ PropDashboard (replaced by ASQ PropGuard v2), ASQ_Legacy tools, single-file Safe Scalping Code Base copy.
- Archives (`*.zip`, `*.tar.gz`), the empty `VWAPx.cs` and `Torpedo.md`, marketing texts for products not in this repository, the Solidity learning contract.

### Known issues
- `ASQ_PropGuard` auto-close does not run: trade functions are refused inside indicators (error 4014).
