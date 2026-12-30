"""Model set for the EAs from the AI v7 winner (ai7_choice.json): one rung-D model per 2-year block from
2007, each trained only on labels that ended before 1 January of its first year, with the calibration slope
of the walk-forward predictions made before that date, plus the final model trained on every bar known
today with the slope over all walk-forward years. Same layout as gbm5_models.py and gbm4_final.py, so the
EAs load the files the same way. Each block model is checked against the research predictions of its block.

Usage: python3 ai7_models.py
"""

import json
import time

import ai7
import gbm3
import gbm4
import lightgbm as lgb
import numpy as np
import onnxmltools
import onnxruntime as ort
from onnxmltools.convert.common.data_types import FloatTensorType

CUTS = list(range(2007, 2027, 2))


def to_onnx(model, name):
    onx = onnxmltools.convert_lightgbm(
        model, initial_types=[("input", FloatTensorType([None, 43]))], target_opset=12
    )
    open(name, "wb").write(onx.SerializeToString())
    return ort.InferenceSession(name)


def main():
    t0 = time.time()
    choice = json.load(open("ai7_choice.json"))
    name, H = choice["winner"], choice["horizon"]
    data = [gbm3.build3(s, H) for s in gbm3.MARKETS]
    raw = [d["y"].copy() for d in data]
    if name == "DZ":
        for d in data:
            c = np.where(d["atr"] > 0, d["cost_dec"] / np.where(d["atr"] > 0, d["atr"], 1.0), 0.0)
            d["y"] = np.sign(d["y"]) * np.maximum(np.abs(d["y"]) - c, 0.0)
    P = np.load(ai7.pred_file(name))
    meta = []
    for y0 in CUTS:
        model = gbm4.train(data, gbm4.ts(y0), "D")
        num = den = 0.0
        for d, y in zip(data, raw, strict=True):
            p = P[f"wf_{d['sym']}"].astype(np.float64)
            m = d["tradable"] & np.isfinite(p) & np.isfinite(y) & (d["years"] < y0)
            num += float(np.sum(p[m] * y[m]))
            den += float(np.sum(p[m] ** 2))
        fname = f"ASQ_LearnWF_{y0}.onnx"
        sess = to_onnx(model, fname)
        worst = 0.0
        for d in data:
            sel = np.nonzero((d["years"] >= y0) & (d["years"] <= y0 + 1))[0][::50]
            if len(sel):
                q = sess.run(None, {"input": d["X"][sel]})[0].ravel()
                worst = max(worst, float(np.max(np.abs(q - P[f"wf_{d['sym']}"][sel]))))
        meta.append(dict(cut=y0, slope=num / den, file=fname, research_max_diff=worst))
        print(
            f"cut {y0}: slope {num / den:.4f}, max diff vs research {worst:.2e}, {time.time() - t0:.0f}s",
            flush=True,
        )
    # final model: every bar known today
    Xs, ys = [], []
    for d in data:
        m = d["tradable"] & np.isfinite(d["y"])
        idx = np.nonzero(m)[0][:: gbm4.STEP]
        Xs.append(d["X"][idx])
        ys.append(d["y"][idx])
    X, y = np.concatenate(Xs), np.concatenate(ys)
    model = lgb.LGBMRegressor(**gbm4.params("D")).fit(X, y)
    num = den = 0.0
    for d, yr in zip(data, raw, strict=True):
        p = P[f"wf_{d['sym']}"].astype(np.float64)
        m = d["tradable"] & np.isfinite(p) & np.isfinite(yr)
        num += float(np.sum(p[m] * yr[m]))
        den += float(np.sum(p[m] ** 2))
    sess = to_onnx(model, "ASQ_AI_Final.onnx")
    sample = X[np.random.default_rng(0).choice(len(X), 20000, replace=False)]
    diff = float(np.max(np.abs(sess.run(None, {"input": sample})[0].ravel() - model.predict(sample))))
    meta.append(dict(cut="final", slope=num / den, file="ASQ_AI_Final.onnx", onnx_max_diff=diff))
    print(
        f"final: {len(y)} rows, slope {num / den:.4f}, ONNX vs LightGBM {diff:.2e}, {time.time() - t0:.0f}s"
    )
    json.dump(
        dict(model=name, horizon=H, margins=choice["margins"], models=meta),
        open("ai7_models.json", "w"),
        indent=1,
    )


if __name__ == "__main__":
    main()
