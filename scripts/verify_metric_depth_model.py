"""Sanity-check the Depth Anything V2 metric (Hypersim) TFLite model.

Runs the model on one or more images and prints per-zone nearest distances
(metres) plus a drop-off cue. Requires: ai-edge-litert, opencv-python-headless,
numpy.

Usage:
    python scripts/verify_metric_depth_model.py --image path/to/photo.jpg
    python scripts/verify_metric_depth_model.py --dir path/to/photos/
"""
import argparse
import glob
import os
import sys

import cv2
import numpy as np
from ai_edge_litert.interpreter import Interpreter

MODEL_PATH = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
    "apps", "flutter_app", "assets", "models",
    "depth_anything_v2_metric_hypersim_small.tflite",
)
INPUT = 518


def preprocess(bgr):
    h, w = bgr.shape[:2]
    side = min(h, w)
    top, left = (h - side) // 2, (w - side) // 2
    crop = bgr[top:top + side, left:left + side]
    rgb = cv2.cvtColor(crop, cv2.COLOR_BGR2RGB) / 255.0
    rgb = cv2.resize(rgb, (INPUT, INPUT), interpolation=cv2.INTER_CUBIC)
    rgb = (rgb - np.array([0.485, 0.456, 0.406])) / np.array([0.229, 0.224, 0.225])
    return np.ascontiguousarray(rgb.transpose(2, 0, 1)[None], dtype=np.float32)


def zones(depth):
    H, W = depth.shape
    ys, ye = int(H * 0.15), int(H * 0.85)
    thirds = [depth[ys:ye, :W // 3], depth[ys:ye, W // 3:2 * W // 3], depth[ys:ye, 2 * W // 3:]]
    out = []
    for t in thirds:
        v = t[np.isfinite(t) & (t > 0.1) & (t < 20.0)]
        out.append(float(np.percentile(v, 10)) if v.size else float("inf"))
    return out


def dropoff(depth):
    H, W = depth.shape
    xs, xe = int(W * 0.2), int(W * 0.8)
    us, ue = int(H * 0.4), int(H * 0.6)
    ls, le = int(H * 0.75), int(H * 0.95)
    upper = depth[us:ue, xs:xe]
    lower = depth[ls:le, xs:xe]
    u = upper[np.isfinite(upper)]
    l = lower[np.isfinite(lower)]
    if u.size == 0 or l.size == 0:
        return False, 0.0
    du, dl = float(u.mean()), float(l.mean())
    diff = dl - du
    return (diff >= 0.5 and du <= 8.0), diff


def run_one(path, interp, run):
    bgr = cv2.imread(path)
    if bgr is None:
        print(f"  ! cannot read {path}")
        return
    pv = preprocess(bgr)
    t0 = __import__("time").time()
    depth = run(pixel_values=pv)["depth_metres"][0]
    ms = (__import__("time").time() - t0) * 1000
    L, C, R = zones(depth)
    has_drop, diff = dropoff(depth)
    print(f"  {os.path.basename(path)}: L={L:.2f}m C={C:.2f}m R={R:.2f}m  "
          f"min={depth.min():.2f} max={depth.max():.2f}  ({ms:.0f} ms)"
          + ("  DROP-OFF" if has_drop else ""))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--image", help="single image")
    ap.add_argument("--dir", help="directory of images")
    ap.add_argument("--model", default=MODEL_PATH)
    args = ap.parse_args()

    paths = []
    if args.image:
        paths.append(args.image)
    if args.dir:
        for ext in ("*.jpg", "*.jpeg", "*.png"):
            paths += glob.glob(os.path.join(args.dir, ext))
    if not paths:
        print("Provide --image or --dir", file=sys.stderr)
        sys.exit(2)

    interp = Interpreter(model_path=args.model, num_threads=4)
    interp.allocate_tensors()
    run = interp.get_signature_runner("main")

    print(f"Model: {args.model}")
    for p in paths:
        run_one(p, interp, run)


if __name__ == "__main__":
    main()
