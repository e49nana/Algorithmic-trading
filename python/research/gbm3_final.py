"""Final ASQ Learn v3 model for live trading: trained on every bar known today (8 markets, H = 12),
exported to ONNX for MetaTrader 5, with the past-only calibration slope and the market choice."""

import json

import gbm
import gbm3
import lightgbm as lgb
import numpy as np
import onnxmltools
import onnxruntime as ort
from onnxmltools.convert.common.data_types import FloatTensorType

H = 12
SELECTED = ["EURUSD", "NZDUSD", "USDCAD", "USDJPY"]
data = [gbm3.build3(s, H) for s in gbm3.MARKETS]
Xs, ys = [], []
for d in data:
    m = d["tradable"] & np.isfinite(d["y"])
    idx = np.nonzero(m)[0][:: gbm.STEP]
    Xs.append(d["X"][idx])
    ys.append(d["y"][idx])
X, y = np.concatenate(Xs), np.concatenate(ys)
model = lgb.LGBMRegressor(**gbm.PARAMS).fit(X, y)
print("trained on", len(y), "rows, until", max(int(d["t"][-1]) for d in data))

# calibration slope from all out-of-sample predictions of the walk-forward (tradable bars)
P = np.load(f"gbm3_pred_H{H}.npz")
num = den = 0.0
for d in data:
    p = P[d["sym"]].astype(np.float64)
    m = d["tradable"] & np.isfinite(p) & np.isfinite(d["y"])
    num += float(np.sum(p[m] * d["y"][m]))
    den += float(np.sum(p[m] ** 2))
slope = num / den
print("calibration slope", round(slope, 4))

onx = onnxmltools.convert_lightgbm(
    model, initial_types=[("input", FloatTensorType([None, X.shape[1]]))], target_opset=12
)
open("ASQ_Learn3_H12.onnx", "wb").write(onx.SerializeToString())
print(
    "opsets", [(o.domain, o.version) for o in onx.opset_import], "outputs", [o.name for o in onx.graph.output]
)
sess = ort.InferenceSession("ASQ_Learn3_H12.onnx")
sample = X[np.random.default_rng(0).choice(len(X), 20000, replace=False)]
a = sess.run(None, {"input": sample})[0].ravel()
b = model.predict(sample)
print("ONNX vs LightGBM max abs diff", float(np.max(np.abs(a - b))))
json.dump(
    dict(
        H=H,
        slope=slope,
        selected=SELECTED,
        features=int(X.shape[1]),
        commission_pts=gbm3.COMMISSION_PTS,
        block_hours=list(gbm3.BLOCK_HOURS),
        floors=gbm.COST_PTS,
    ),
    open("ASQ_Learn3_H12.json", "w"),
    indent=1,
)

# reference rows for checking the MQL5 features: last 400 bars of EURUSD
d = data[2]
n = len(d["t"])
with open("ASQ_Learn3_reference_EURUSD.csv", "w") as f:
    f.write("time;" + ";".join(f"f{k}" for k in range(X.shape[1])) + ";pred\n")
    rows = d["X"][n - 400 :]
    pr = model.predict(rows)
    for t, r, p in zip(d["t"][n - 400 :], rows, pr, strict=True):
        f.write(f"{int(t)};" + ";".join(f"{v:.6g}" for v in r) + f";{p:.6g}\n")
print("reference written")
