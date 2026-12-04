"""Walk-forward model set for the EAs (ASQ Learn v5): one rung-D model per 2-year block from 2007, each
trained only on labels that ended before 1 January of its first year, with the calibration slope of the
walk-forward predictions made before that date. An EA uses, on each bar, the newest model whose training
ended before the bar: a backtest of any year since 2007 is traded by a model that never saw that year,
and live trading uses the final model (ASQ_Learn4_D.onnx, trained up to 30 Nov 2026). Each model is
checked against the research predictions of its block (gbm4_pred_D.npz)."""

import json
import time

import gbm3
import gbm4
import numpy as np
import onnxmltools
import onnxruntime as ort
from onnxmltools.convert.common.data_types import FloatTensorType

H = 12
CUTS = list(range(2007, 2027, 2))
t0 = time.time()
data = [gbm3.build3(s, H) for s in gbm3.MARKETS]
P = np.load("gbm4_pred_D.npz")
meta = []
for y0 in CUTS:
    model = gbm4.train(data, gbm4.ts(y0), "D")
    num = den = 0.0
    for d in data:
        p = P[f"wf_{d['sym']}"].astype(np.float64)
        m = d["tradable"] & np.isfinite(p) & np.isfinite(d["y"]) & (d["years"] < y0)
        num += float(np.sum(p[m] * d["y"][m]))
        den += float(np.sum(p[m] ** 2))
    slope = num / den
    onx = onnxmltools.convert_lightgbm(
        model, initial_types=[("input", FloatTensorType([None, 43]))], target_opset=12
    )
    name = f"ASQ_LearnWF_{y0}.onnx"
    open(name, "wb").write(onx.SerializeToString())
    sess = ort.InferenceSession(name)
    worst = 0.0
    for d in data:
        sel = np.nonzero((d["years"] >= y0) & (d["years"] <= y0 + 1))[0][::50]
        if len(sel):
            q = sess.run(None, {"input": d["X"][sel]})[0].ravel()
            worst = max(worst, float(np.max(np.abs(q - P[f"wf_{d['sym']}"][sel]))))
    meta.append(dict(cut=y0, slope=slope, file=name, research_max_diff=worst))
    print(
        f"cut {y0}: slope {slope:.4f}, max diff vs research {worst:.2e}, {time.time() - t0:.0f}s", flush=True
    )
json.dump(meta, open("gbm5_models.json", "w"), indent=1)
