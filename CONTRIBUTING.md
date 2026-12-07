# Contributing

Thanks for taking the time to help. This repository holds the free, open-source tools of AlgoSphere Quant for MetaTrader 5, NinjaTrader 8 and Python. Bug reports, fixes, tests and documentation are all welcome.

## Before you start

- **Bug in a free tool:** open an issue with the bug report form. Give the product and version, the platform, the symbol and timeframe, and the lines of the Experts or Journal log around the problem.
- **Idea or new tool:** open an issue with the feature request form first, so we can agree on the scope before you write code.
- **Paid products** (MQL5 Market) are not in this repository. Their support goes through the product page on MQL5.
- **Security problem** (a leaked secret, an unsafe default): do not open a public issue. Follow [`SECURITY.md`](SECURITY.md).

## Layout rules

`tools/check_repo.py` enforces most of these, locally and in CI.

- `mql5/` mirrors the terminal's own `MQL5` folder: programs under `Experts/`, `Indicators/`, `Scripts/`, libraries under `Include/`, presets under `Presets/`. Every `#include` must resolve inside `mql5/Include/` or the MQL5 standard library.
- Every `.mq5` file has `#property copyright` and `#property version "X.YY"`. Bump the version when you change a program.
- Indicators never trade: no `OrderSend`, `CTrade` or `PositionClose` inside `mql5/Indicators/` (MetaTrader refuses them with error 4014). Put trading logic in an Expert Advisor.
- NinjaScript files live in `ninjatrader/Indicators/` or `ninjatrader/Strategies/`, with the matching namespace and base class.
- Every new `.mq5`, `.mqh` or `.cs` file gets a line in the README catalogue.
- No tokens, chat IDs, API keys, account numbers or licence keys in the code. Read them from input parameters (MQL5, NinjaScript) or environment variables (Python).
- No archives, compiled files (`.ex5`, `.dll`) or files over 1 MB in git. Builds go to GitHub Releases.
- Sources are UTF-8, comments in English.

## Checks to run before pushing

```bash
python tools/check_repo.py
cd python
pip install -r requirements-dev.txt
ruff check . && ruff format --check .
pytest
```

MetaEditor and the NinjaScript Editor only run on Windows, so CI cannot compile MQL5 or NinjaScript. Compile your changes yourself and aim for 0 errors and 0 warnings.

## Pull requests

1. Fork the repository and create a branch from `main`.
2. Keep one topic per pull request.
3. Fill in the checklist of the pull request template: compilation, Strategy Tester report when trading logic changes, version bump, `CHANGELOG.md` entry, README catalogue.
4. CI must pass: repository checks, Python lint and tests, secret scan.

Changes to trading logic need evidence: a Strategy Tester report, or a test that fails before the change and passes after it. A backtest on its own does not prove that a change helps, so describe the period, the symbol and the costs you used.

## License

By contributing, you agree that your contribution is published under the [MIT license](LICENSE) of this repository.
