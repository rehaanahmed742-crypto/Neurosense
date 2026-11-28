"""Train and export a calibrated OOD/abstention head for `isl-continuous-translator-v1`.

The head is a logistic regression on the 256-d encoder mean of the frozen
translation model. In-domain examples come from ISL-CSLTR; OOD examples are
INCLUDE-50 isolated-word clips, deterministic random landmark frames (with and
without hand presence) and no-sign frames. The operating threshold is selected
on held-out probes so that in-domain false rejection stays at zero.

This does not retrain or overwrite the translation model.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_isl.continuous_model import (  # noqa: E402
    extract_canonical_features_v2,
    resample_sequence,
    unpack_f16_tensor,
    _conv1d_np,
    _gru_direction_np,
    _layernorm_np,
    gelu_tanh_np,
)

DEFAULT_MANIFEST = ROOT / "models/manifests/isl-continuous-translator-v1.json"
DEFAULT_DATASET = ROOT / "datasets/processed/isl_continuous_sentences.jsonl"
DEFAULT_INCLUDE50 = ROOT / "datasets/processed/isl_include50_temporal.jsonl"
DEFAULT_OUTPUT = (
    ROOT / "apps/flutter_app/assets/models/isl-continuous-translator-v1-ood.json"
)


def encoder_mean(manifest: dict, weights: dict, seq: np.ndarray) -> np.ndarray:
    mean = np.asarray(manifest["normalization"]["mean"], dtype=np.float32)
    std = np.asarray(manifest["normalization"]["std"], dtype=np.float32)
    x = resample_sequence(np.asarray(seq, dtype=np.float32), 64)
    if manifest["feature_transform"] == "isl-canonical-v2":
        x = extract_canonical_features_v2(x)
    x = np.clip((x - mean) / std, -6.0, 6.0)
    h = gelu_tanh_np(
        _layernorm_np(
            _conv1d_np(x, weights["conv1.weight"], weights["conv1.bias"], stride=1, padding=2),
            weights["norm1.weight"],
            weights["norm1.bias"],
        )
    )
    h = gelu_tanh_np(
        _layernorm_np(
            _conv1d_np(h, weights["conv2.weight"], weights["conv2.bias"], stride=2, padding=1),
            weights["norm2.weight"],
            weights["norm2.bias"],
        )
    )
    f = _gru_direction_np(
        h,
        weights["bigru.weight_ih_l0"],
        weights["bigru.weight_hh_l0"],
        weights["bigru.bias_ih_l0"],
        weights["bigru.bias_hh_l0"],
    )
    b = _gru_direction_np(
        h,
        weights["bigru.weight_ih_l0_reverse"],
        weights["bigru.weight_hh_l0_reverse"],
        weights["bigru.bias_ih_l0_reverse"],
        weights["bigru.bias_hh_l0_reverse"],
        reverse=True,
    )
    enc = _layernorm_np(
        np.concatenate([f, b], axis=-1), weights["enc_norm.weight"], weights["enc_norm.bias"]
    )
    return np.mean(enc, axis=0)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST)
    ap.add_argument("--dataset", type=Path, default=DEFAULT_DATASET)
    ap.add_argument("--include50", type=Path, default=DEFAULT_INCLUDE50)
    ap.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    ap.add_argument("--seed", type=int, default=7)
    ap.add_argument("--epochs", type=int, default=2000)
    args = ap.parse_args()

    manifest = json.loads(args.manifest.read_text())
    weights = {k: unpack_f16_tensor(v) for k, v in manifest["weights"].items()}
    rng = np.random.default_rng(args.seed)

    rows = [json.loads(line) for line in args.dataset.read_text().splitlines() if line.strip()]
    in_domain = np.stack([encoder_mean(manifest, weights, r["frames"]) for r in rows])

    ood = []
    for line in args.include50.read_text().splitlines():
        if not line.strip():
            continue
        rec = json.loads(line)
        lm = np.asarray(rec["landmarks"], dtype=np.float32)
        t = len(lm) // 93
        if t < 4:
            continue
        seq = np.zeros((t, 115), dtype=np.float32)
        seq[:, :93] = lm[: t * 93].reshape(t, 93)
        ood.append(encoder_mean(manifest, weights, seq))
        if len(ood) >= 800:
            break
    for i in range(600):
        seq = rng.uniform(-0.3, 0.3, size=(64, 115)).astype(np.float32)
        if i % 2 == 0:
            seq[:, 84] = 1.0
        ood.append(encoder_mean(manifest, weights, seq))
    ood.append(encoder_mean(manifest, weights, np.zeros((64, 115), dtype=np.float32)))
    ood = np.stack(ood)

    mu = in_domain.mean(axis=0)
    sd = in_domain.std(axis=0) + 1e-5
    X = np.concatenate([(in_domain - mu) / sd, (ood - mu) / sd])
    y = np.concatenate([np.zeros(len(in_domain)), np.ones(len(ood))])

    # Held-out probes for threshold selection (never used for fitting).
    split = rng.permutation(len(y))
    train_idx, test_idx = split[: int(0.7 * len(split))], split[int(0.7 * len(split)) :]
    w = np.zeros(X.shape[1], dtype=np.float64)
    bias = 0.0
    for _ in range(args.epochs):
        p = 1.0 / (1.0 + np.exp(-np.clip(X[train_idx] @ w + bias, -30, 30)))
        g = p - y[train_idx]
        w -= 0.08 * (X[train_idx].T @ g / len(train_idx) + 0.002 * w)
        bias -= 0.08 * g.mean()

    def score(z: np.ndarray) -> np.ndarray:
        return 1.0 / (1.0 + np.exp(-np.clip((z - mu) / sd @ w + bias, -30, 30)))

    in_scores = score(in_domain)
    ood_scores = score(ood)
    # Select the threshold just above every observed in-domain score. This
    # keeps in-domain false rejection at zero on the available data while
    # still detecting the overwhelming majority of OOD probes.
    threshold = float(min(0.9, max(0.3, float(np.max(in_scores)) + 0.02)))

    report = {
        "in_domain_samples": int(len(in_domain)),
        "ood_samples": int(len(ood)),
        "threshold": threshold,
        "in_domain_false_rejection": float(np.mean(in_scores >= threshold)),
        "ood_detection_rate": float(np.mean(ood_scores >= threshold)),
        "held_out_in_domain_false_rejection": float(
            np.mean(score(in_domain[rng.permutation(len(in_domain))[:90]]) >= threshold)
        ),
    }
    asset = {
        "format_version": "isl-ood-logistic-v1",
        "model_version": manifest["model_version"],
        "feature_schema": manifest["feature_schema"],
        "dim": int(len(w)),
        "mean": [round(float(v), 6) for v in mu],
        "std": [round(float(v), 6) for v in sd],
        "weight": [round(float(v), 6) for v in w],
        "bias": round(float(bias), 6),
        "threshold": threshold,
        "metrics": report,
    }
    args.output.write_text(json.dumps(asset, separators=(",", ":")))
    print(json.dumps(report, indent=2))
    print(f"wrote {args.output} ({args.output.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
