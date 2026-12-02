"""Final ASQ Learn v4 model: rung D (63 leaves, 400 trees), entry margin 1.25, trained on every bar known
today (8 markets, H = 12), exported to ONNX, with the calibration slope over all walk-forward years."""

import json

import gbm3
import gbm4
import lightgbm as lgb
import numpy as np
import onnxmltools
import onnxruntime as ort
from onnxmltools.convert.common.data_types import FloatTensorType

RUNG, MARGIN, H = "D", 1.25, 12
data = [gbm3.build3(s, H) for s in gbm3.MARKETS]
Xs, ys = [], []
for d in data:
    m = d["tradable"] & np.isfinite(d["y"])
    idx = np.nonzero(m)[0][:: gbm4.STEP]
    Xs.append(d["X"][idx])
    ys.append(d["y"][idx])
X, y = np.concatenate(Xs), np.concatenate(ys)
model = lgb.LGBMRegressor(**gbm4.params(RUNG)).fit(X, y)
P = np.load(f"gbm4_pred_{RUNG}.npz")
num = den = 0.0
for d in data:
    p = P[f"wf_{d['sym']}"].astype(np.float64)
    m = d["tradable"] & np.isfinite(p) & np.isfinite(d["y"])
    num += float(np.sum(p[m] * d["y"][m]))
    den += float(np.sum(p[m] ** 2))
slope = num / den
onx = onnxmltools.convert_lightgbm(
    model, initial_types=[("input", FloatTensorType([None, X.shape[1]]))], target_opset=12
)
open("ASQ_Learn4_D.onnx", "wb").write(onx.SerializeToString())
sample = X[np.random.default_rng(0).choice(len(X), 20000, replace=False)]
diff = np.max(
    np.abs(
        ort.InferenceSession("ASQ_Learn4_D.onnx").run(None, {"input": sample})[0].ravel()
        - model.predict(sample)
    )
)
print(f"trained on {len(y)} rows | slope {slope:.4f} | ONNX vs LightGBM max diff {diff:.2e}")
json.dump(
    dict(rung=RUNG, margin=MARGIN, H=H, slope=slope, params=gbm4.params(RUNG)),
    open("ASQ_Learn4_D.json", "w"),
    indent=1,
)
