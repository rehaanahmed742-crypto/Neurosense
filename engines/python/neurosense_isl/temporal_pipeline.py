"""Temporal ISL training, validation, evaluation, and export pipeline.

Implements the ``isl-bimanual-temporal-30x93-v1`` (2790-float) sequence
representation, deterministic uniform temporal resampling, official/signer-grouped
splitting, vectorized NumPy mini-batch Adam training with L2 weight decay and
early stopping, and NeuroSense JSON v1 export.

Honesty constraint: never fabricates model weights or accuracy numbers. If the
configured dataset file does not exist, ``validate`` and ``run`` exit cleanly
with status ``[no_dataset]`` and write zero artifacts.
"""

from __future__ import annotations

import argparse
import json
import math
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Sequence

import numpy as np

from neurosense_nn import Dense, Sequential
from neurosense_train.dataset import DatasetValidationError

from .landmarks import FEATURE_DIM
from .pipeline import (
    DEFAULT_NEGATIVE_LABELS,
    IslExperimentConfig,
    IslExperimentResult,
    evaluate_isl_predictions,
    load_isl_config,
    signer_video_split,
)

TEMPORAL_FRAMES = 30
TEMPORAL_FEATURE_DIM = TEMPORAL_FRAMES * FEATURE_DIM  # 2790
TEMPORAL_SCHEMA = "isl-bimanual-temporal-30x93-v1"
VALID_OFFICIAL_SPLITS = frozenset({"train", "val", "test"})
SUPPORTED_HIDDEN_ACTIVATIONS = frozenset({"relu", "tanh", "sigmoid", "linear"})


@dataclass(frozen=True)
class TemporalIslSample:
    """Single validated temporal ISL sample (30x93 = 2790 flattened features)."""

    features: list[float]
    label: str
    signer_id: str
    video_id: str | None = None
    official_split: str | None = None


@dataclass(frozen=True)
class TemporalSplitResult:
    """Train/val/test split using either official split tags or signer/video grouping."""

    train: list[TemporalIslSample]
    val: list[TemporalIslSample]
    test: list[TemporalIslSample]
    split_strategy: str


def uniform_sample_indices(
    total_frames: int,
    target_frames: int = TEMPORAL_FRAMES,
) -> list[int]:
    """Deterministically sample up to ``target_frames`` indices uniformly across a video.

    - If ``total_frames == 0``, returns ``[]``.
    - If ``0 < total_frames <= target_frames``, returns ``list(range(total_frames))``
      so short clips avoid redundant frame processing before zero-padding.
    - If ``total_frames > target_frames``, returns ``target_frames`` strictly
      increasing indices spanning ``[0, total_frames - 1]``.
    """
    if isinstance(total_frames, bool) or not isinstance(total_frames, int):
        raise ValueError(f"total_frames must be an int, got {total_frames!r}")
    if isinstance(target_frames, bool) or not isinstance(target_frames, int):
        raise ValueError(f"target_frames must be an int, got {target_frames!r}")
    if total_frames < 0:
        raise ValueError(f"total_frames must be >= 0, got {total_frames}")
    if target_frames < 1:
        raise ValueError(f"target_frames must be >= 1, got {target_frames}")
    if total_frames == 0:
        return []
    if total_frames <= target_frames:
        return list(range(total_frames))
    if target_frames == 1:
        return [total_frames // 2]
    return [
        round(i * (total_frames - 1) / (target_frames - 1))
        for i in range(target_frames)
    ]


def _resolve(root: Path, value: str | Path) -> Path:
    path = Path(value)
    return path if path.is_absolute() else root / path


def load_temporal_isl_dataset(
    dataset_config: dict[str, Any],
    root: str | Path | None = None,
) -> list[TemporalIslSample]:
    """Load and validate a temporal ISL JSONL dataset without downloading anything."""
    raw_path = Path(dataset_config["path"])
    path = raw_path if (raw_path.is_absolute() or root is None) else Path(root) / raw_path
    if not path.is_file():
        raise DatasetValidationError(f"dataset file not found: {path}")

    file_format = str(dataset_config.get("format", "jsonl")).strip().lower()
    if file_format != "jsonl":
        raise DatasetValidationError(f"temporal ISL pipeline requires jsonl format, got {file_format!r}")

    signer_key = str(dataset_config.get("signer_column", "signer_id"))
    video_key = str(dataset_config.get("video_column", "video_id"))
    label_key = str(dataset_config.get("label_column", "label"))
    features_key = str(dataset_config.get("features_key", "landmarks"))
    split_key = str(dataset_config.get("split_column", "official_split"))
    expected_dim = int(dataset_config.get("feature_dim", TEMPORAL_FEATURE_DIM))
    expected_schema = dataset_config.get("schema", TEMPORAL_SCHEMA)

    samples: list[TemporalIslSample] = []
    with path.open(encoding="utf-8") as stream:
        for line_number, line in enumerate(stream, start=1):
            if not line.strip():
                continue
            try:
                item: Any = json.loads(line)
            except json.JSONDecodeError as error:
                raise DatasetValidationError(f"line {line_number}: invalid JSON: {error}") from error
            if not isinstance(item, dict):
                raise DatasetValidationError(f"line {line_number}: expected JSON object")

            row_schema = item.get("schema")
            if row_schema is not None and expected_schema and str(row_schema) != str(expected_schema):
                raise DatasetValidationError(
                    f"line {line_number}: schema {row_schema!r} != expected {expected_schema!r}"
                )

            signer_id = str(item.get(signer_key) or "").strip()
            if not signer_id:
                raise DatasetValidationError(f"line {line_number}: missing {signer_key}")

            label = str(item.get(label_key) or "").strip()
            if not label:
                raise DatasetValidationError(f"line {line_number}: missing {label_key}")

            raw_video = item.get(video_key)
            video_id = str(raw_video).strip() if raw_video is not None and str(raw_video).strip() else None

            raw_split = item.get(split_key)
            official_split: str | None = None
            if raw_split is not None and str(raw_split).strip():
                normalized_split = str(raw_split).strip().lower()
                if normalized_split not in VALID_OFFICIAL_SPLITS:
                    raise DatasetValidationError(
                        f"line {line_number}: invalid {split_key} {raw_split!r}; "
                        f"expected one of {sorted(VALID_OFFICIAL_SPLITS)}"
                    )
                official_split = normalized_split

            raw_features = item.get(features_key)
            if not isinstance(raw_features, list):
                raise DatasetValidationError(f"line {line_number}: {features_key} must be a list")
            if len(raw_features) != expected_dim:
                raise DatasetValidationError(
                    f"line {line_number}: expected {expected_dim} features, got {len(raw_features)}"
                )

            features: list[float] = []
            for idx, value in enumerate(raw_features):
                if isinstance(value, bool):
                    raise DatasetValidationError(
                        f"line {line_number}: feature[{idx}] cannot be boolean"
                    )
                try:
                    numeric = float(value)
                except (TypeError, ValueError) as error:
                    raise DatasetValidationError(
                        f"line {line_number}: invalid feature[{idx}]: {error}"
                    ) from error
                if not math.isfinite(numeric):
                    raise DatasetValidationError(
                        f"line {line_number}: non-finite feature[{idx}]"
                    )
                features.append(numeric)

            samples.append(
                TemporalIslSample(
                    features=features,
                    label=label,
                    signer_id=signer_id,
                    video_id=video_id,
                    official_split=official_split,
                )
            )

    if not samples:
        raise DatasetValidationError("dataset is empty")
    return samples


def split_temporal_samples(
    samples: Sequence[TemporalIslSample],
    train_fraction: float = 0.7,
    val_fraction: float = 0.15,
    test_fraction: float = 0.15,
    seed: int = 42,
) -> TemporalSplitResult:
    """Split temporal samples preserving ``official_split`` when complete, else ``signer_video_split``."""
    if not samples:
        raise ValueError("cannot split an empty dataset")

    present_splits = {sample.official_split for sample in samples}
    if None not in present_splits and VALID_OFFICIAL_SPLITS.issubset(present_splits):
        return TemporalSplitResult(
            train=[s for s in samples if s.official_split == "train"],
            val=[s for s in samples if s.official_split == "val"],
            test=[s for s in samples if s.official_split == "test"],
            split_strategy="official_split",
        )

    fallback = signer_video_split(
        samples,  # type: ignore[arg-type]
        train_fraction,
        val_fraction,
        test_fraction,
        seed,
    )
    return TemporalSplitResult(
        train=list(fallback.train),  # type: ignore[arg-type]
        val=list(fallback.val),      # type: ignore[arg-type]
        test=list(fallback.test),    # type: ignore[arg-type]
        split_strategy="signer_video_split",
    )


def _fit_normalization_numpy(x_train: np.ndarray) -> dict[str, list[float]]:
    if x_train.size == 0:
        raise ValueError("cannot fit normalization on an empty split")
    mean = np.mean(x_train, axis=0)
    std = np.std(x_train, axis=0)
    std = np.where(std < 1e-8, 1.0, std)
    return {
        "mean": [float(v) for v in mean],
        "std": [float(v) for v in std],
    }


def _apply_activation_numpy(name: str, z: np.ndarray) -> np.ndarray:
    if name == "relu":
        return np.maximum(0.0, z)
    if name == "tanh":
        return np.tanh(z)
    if name == "sigmoid":
        return np.where(z >= 0.0, 1.0 / (1.0 + np.exp(-z)), np.exp(z) / (1.0 + np.exp(z)))
    if name == "linear":
        return z
    raise ValueError(f"unsupported hidden activation: {name!r}")


def _activation_derivative_numpy(name: str, z: np.ndarray, a: np.ndarray) -> np.ndarray:
    if name == "relu":
        return (z > 0.0).astype(np.float64)
    if name == "tanh":
        return 1.0 - a * a
    if name == "sigmoid":
        return a * (1.0 - a)
    if name == "linear":
        return np.ones_like(z, dtype=np.float64)
    raise ValueError(f"unsupported hidden activation: {name!r}")


def _softmax_numpy(z: np.ndarray) -> np.ndarray:
    shifted = z - np.max(z, axis=1, keepdims=True)
    exps = np.exp(shifted)
    return exps / np.sum(exps, axis=1, keepdims=True)


def _forward_standardized_numpy(
    x_std: np.ndarray,
    weights: Sequence[np.ndarray],
    biases: Sequence[np.ndarray],
    hidden_activation: str,
) -> tuple[np.ndarray, list[tuple[np.ndarray, np.ndarray]]]:
    cache: list[tuple[np.ndarray, np.ndarray]] = []
    current = x_std
    last_idx = len(weights) - 1
    for idx, (w, b) in enumerate(zip(weights, biases)):
        z = current @ w + b
        a = _softmax_numpy(z) if idx == last_idx else _apply_activation_numpy(hidden_activation, z)
        cache.append((z, a))
        current = a
    return current, cache


def _predict_temporal_mlp_numpy(
    x_raw: np.ndarray,
    mean: np.ndarray,
    std: np.ndarray,
    weights: Sequence[np.ndarray],
    biases: Sequence[np.ndarray],
    hidden_activation: str = "relu",
) -> np.ndarray:
    x_std = (x_raw - mean) / std
    probs, _ = _forward_standardized_numpy(x_std, weights, biases, hidden_activation)
    return probs


def _cross_entropy_numpy(probs: np.ndarray, y_onehot: np.ndarray) -> float:
    clipped = np.clip(probs, 1e-12, 1.0 - 1e-12)
    return float(-np.mean(np.sum(y_onehot * np.log(clipped), axis=1)))


def _train_temporal_mlp_numpy(
    config: IslExperimentConfig,
    train: Sequence[TemporalIslSample],
    val: Sequence[TemporalIslSample],
    labels: Sequence[str],
    normalization: dict[str, list[float]],
) -> tuple[Sequential, dict[str, list[float]]]:
    """Train a temporal MLP using vectorized NumPy mini-batch Adam and export to Sequential."""
    if not train or not val:
        raise ValueError("train and validation splits must both be non-empty")

    seed = int(config.training.get("seed", 42))
    epochs = int(config.training.get("epochs", 60))
    patience = int(config.training.get("early_stopping_patience", 8))
    batch_size = max(1, int(config.training.get("batch_size", 32)))
    learning_rate = float(config.training.get("learning_rate", 0.001))
    weight_decay = float(config.training.get("weight_decay", 1e-4))
    beta1 = float(config.training.get("beta1", 0.9))
    beta2 = float(config.training.get("beta2", 0.999))
    epsilon = float(config.training.get("epsilon", 1e-8))

    hidden_units = [int(u) for u in config.model.get("hidden_units", [128, 64])]
    hidden_activation = str(config.model.get("activation", "relu")).strip().lower()
    if hidden_activation not in SUPPORTED_HIDDEN_ACTIVATIONS:
        raise ValueError(f"unsupported hidden activation: {hidden_activation!r}")

    input_size = len(train[0].features)
    num_classes = len(labels)
    lookup = {label: index for index, label in enumerate(labels)}

    mean = np.asarray(normalization["mean"], dtype=np.float64)
    std = np.asarray(normalization["std"], dtype=np.float64)

    x_train_raw = np.asarray([s.features for s in train], dtype=np.float64)
    x_val_raw = np.asarray([s.features for s in val], dtype=np.float64)
    x_train = (x_train_raw - mean) / std
    x_val = (x_val_raw - mean) / std

    y_train = np.zeros((len(train), num_classes), dtype=np.float64)
    for i, s in enumerate(train):
        y_train[i, lookup[s.label]] = 1.0

    y_val = np.zeros((len(val), num_classes), dtype=np.float64)
    for i, s in enumerate(val):
        y_val[i, lookup[s.label]] = 1.0

    rng = np.random.default_rng(seed)
    layer_dims = [input_size, *hidden_units, num_classes]
    weights: list[np.ndarray] = []
    biases: list[np.ndarray] = []
    for fan_in, fan_out in zip(layer_dims[:-1], layer_dims[1:]):
        limit = math.sqrt(6.0 / (fan_in + fan_out))
        weights.append(rng.uniform(-limit, limit, size=(fan_in, fan_out)).astype(np.float64))
        biases.append(np.zeros(fan_out, dtype=np.float64))

    m_w = [np.zeros_like(w) for w in weights]
    v_w = [np.zeros_like(w) for w in weights]
    m_b = [np.zeros_like(b) for b in biases]
    v_b = [np.zeros_like(b) for b in biases]
    adam_t = 0

    train_probs, _ = _forward_standardized_numpy(x_train, weights, biases, hidden_activation)
    val_probs, _ = _forward_standardized_numpy(x_val, weights, biases, hidden_activation)
    history: dict[str, list[float]] = {
        "train_loss": [_cross_entropy_numpy(train_probs, y_train)],
        "val_loss": [_cross_entropy_numpy(val_probs, y_val)],
    }

    best_val = history["val_loss"][0]
    best_weights = [w.copy() for w in weights]
    best_biases = [b.copy() for b in biases]
    stale = 0
    n_train = len(train)

    for _epoch in range(epochs):
        perm = rng.permutation(n_train)
        for start in range(0, n_train, batch_size):
            batch_idx = perm[start : start + batch_size]
            bx = x_train[batch_idx]
            by = y_train[batch_idx]
            probs, cache = _forward_standardized_numpy(bx, weights, biases, hidden_activation)

            d_z = (probs - by) / len(batch_idx)
            adam_t += 1
            bc1 = 1.0 - (beta1 ** adam_t)
            bc2 = 1.0 - (beta2 ** adam_t)

            for layer_idx in reversed(range(len(weights))):
                a_prev = bx if layer_idx == 0 else cache[layer_idx - 1][1]
                d_w = a_prev.T @ d_z
                if weight_decay > 0.0:
                    d_w = d_w + weight_decay * weights[layer_idx]
                d_b = np.sum(d_z, axis=0)

                if layer_idx > 0:
                    d_a_prev = d_z @ weights[layer_idx].T
                    z_prev, a_prev_act = cache[layer_idx - 1]
                    d_z = d_a_prev * _activation_derivative_numpy(
                        hidden_activation, z_prev, a_prev_act
                    )

                m_w[layer_idx] = beta1 * m_w[layer_idx] + (1.0 - beta1) * d_w
                v_w[layer_idx] = beta2 * v_w[layer_idx] + (1.0 - beta2) * (d_w * d_w)
                m_w_hat = m_w[layer_idx] / bc1
                v_w_hat = v_w[layer_idx] / bc2
                weights[layer_idx] -= learning_rate * m_w_hat / (np.sqrt(v_w_hat) + epsilon)

                m_b[layer_idx] = beta1 * m_b[layer_idx] + (1.0 - beta1) * d_b
                v_b[layer_idx] = beta2 * v_b[layer_idx] + (1.0 - beta2) * (d_b * d_b)
                m_b_hat = m_b[layer_idx] / bc1
                v_b_hat = v_b[layer_idx] / bc2
                biases[layer_idx] -= learning_rate * m_b_hat / (np.sqrt(v_b_hat) + epsilon)

        train_probs, _ = _forward_standardized_numpy(x_train, weights, biases, hidden_activation)
        val_probs, _ = _forward_standardized_numpy(x_val, weights, biases, hidden_activation)
        train_loss = _cross_entropy_numpy(train_probs, y_train)
        val_loss = _cross_entropy_numpy(val_probs, y_val)
        history["train_loss"].append(train_loss)
        history["val_loss"].append(val_loss)

        if val_loss < best_val - 1e-6:
            best_val = val_loss
            best_weights = [w.copy() for w in weights]
            best_biases = [b.copy() for b in biases]
            stale = 0
        else:
            stale += 1
            if patience > 0 and stale >= patience:
                break

    model = Sequential(
        name=config.experiment_id,
        input_size=input_size,
        input_name="landmarks",
        model_version=str(config.model.get("model_version", "isl-temporal-seq-v1")),
    )
    last_idx = len(best_weights) - 1
    for idx, (w, b) in enumerate(zip(best_weights, best_biases)):
        act = "softmax" if idx == last_idx else hidden_activation
        layer = Dense(units=int(w.shape[1]), activation=act)
        layer.weights = [[float(val) for val in row] for row in w]
        layer.biases = [float(val) for val in b]
        model.add(layer)

    model.compile(
        loss="cross_entropy",
        optimizer="adam",
        learning_rate=learning_rate,
        output_activation="softmax",
        labels=list(labels),
        normalization=normalization,
    )
    return model, history


def _model_numpy_params(
    model: Sequential,
) -> tuple[np.ndarray, np.ndarray, list[np.ndarray], list[np.ndarray], str]:
    assert model.normalization is not None
    mean = np.asarray(model.normalization["mean"], dtype=np.float64)
    std = np.asarray(model.normalization["std"], dtype=np.float64)
    weights = [np.asarray(layer.weights, dtype=np.float64) for layer in model.layers]
    biases = [np.asarray(layer.biases, dtype=np.float64) for layer in model.layers]
    hidden_activation = model.layers[0].activation if len(model.layers) > 1 else "relu"
    return mean, std, weights, biases, hidden_activation


def _is_synthetic(source: str) -> bool:
    lowered = source.lower()
    return "synthetic" in lowered or "test fixture" in lowered


def run_temporal_isl_experiment(
    config: IslExperimentConfig,
    root: str | Path,
) -> IslExperimentResult:
    """Execute end-to-end temporal ISL experiment if and only if a valid dataset exists."""
    root_path = Path(root)
    try:
        samples = load_temporal_isl_dataset(config.dataset, root=root_path)
    except (DatasetValidationError, KeyError) as error:
        return IslExperimentResult(
            status="no_dataset",
            message=f"No dataset available or dataset is invalid: {error}",
        )

    expected_input_size = int(config.model.get("input_size", TEMPORAL_FEATURE_DIM))
    if expected_input_size != len(samples[0].features):
        return IslExperimentResult(
            status="invalid_dataset",
            message=(
                f"Dataset feature dimension {len(samples[0].features)} does not match "
                f"model.input_size {expected_input_size}."
            ),
        )

    labels = sorted({sample.label for sample in samples})
    if len(labels) < 2:
        return IslExperimentResult(
            status="invalid_dataset",
            message="A classification dataset needs at least two distinct labels.",
        )

    split = split_temporal_samples(
        samples,
        float(config.split["train"]),
        float(config.split["val"]),
        float(config.split["test"]),
        int(config.split.get("seed", 42)),
    )
    if not split.train or not split.val or not split.test:
        return IslExperimentResult(
            status="invalid_dataset",
            message="Train, val, and test splits must all be non-empty.",
        )

    x_train_raw = np.asarray([s.features for s in split.train], dtype=np.float64)
    normalization = _fit_normalization_numpy(x_train_raw)
    model, history = _train_temporal_mlp_numpy(config, split.train, split.val, labels, normalization)

    mean, std, weights, biases, hidden_activation = _model_numpy_params(model)
    lookup = {label: index for index, label in enumerate(labels)}
    confidence_threshold = float(config.evaluation.get("confidence_threshold", 0.0))
    negative_labels = tuple(config.evaluation.get("negative_labels", DEFAULT_NEGATIVE_LABELS))

    val_probs = _predict_temporal_mlp_numpy(
        np.asarray([s.features for s in split.val], dtype=np.float64),
        mean,
        std,
        weights,
        biases,
        hidden_activation,
    )
    val_eval = evaluate_isl_predictions(
        [lookup[s.label] for s in split.val],
        val_probs.tolist(),
        labels,
        confidence_threshold=confidence_threshold,
        negative_labels=negative_labels,
    )

    test_probs = _predict_temporal_mlp_numpy(
        np.asarray([s.features for s in split.test], dtype=np.float64),
        mean,
        std,
        weights,
        biases,
        hidden_activation,
    )
    test_eval = evaluate_isl_predictions(
        [lookup[s.label] for s in split.test],
        test_probs.tolist(),
        labels,
        confidence_threshold=confidence_threshold,
        negative_labels=negative_labels,
    )

    data_is_synthetic = _is_synthetic(str(config.dataset.get("source", "")))
    metrics_source = (
        "held-out official test split"
        if split.split_strategy == "official_split"
        else "held-out, signer-and-video-independent test split"
    )
    metadata: dict[str, Any] = {
        "experiment_id": config.experiment_id,
        "model_version": config.model.get("model_version", "isl-temporal-seq-v1"),
        "feature_schema": config.dataset.get("schema", TEMPORAL_SCHEMA),
        "temporal_frames": TEMPORAL_FRAMES,
        "frame_feature_dim": FEATURE_DIM,
        "dataset_source": config.dataset["source"],
        "dataset_format": config.dataset.get("format", "jsonl"),
        "data_is_synthetic": data_is_synthetic,
        "split_strategy": split.split_strategy,
        "seed": int(config.training.get("seed", 42)),
        "split": dict(config.split),
        "configuration": config.to_dict(),
        "trained_at": datetime.now(timezone.utc).isoformat(),
        "metrics_source": metrics_source,
        "metrics": {
            "accuracy": test_eval.accuracy,
            "balanced_accuracy": test_eval.balanced_accuracy,
            "macro_precision": test_eval.macro_precision,
            "macro_recall": test_eval.macro_recall,
            "macro_f1": test_eval.macro_f1,
            "unknown_rejection_rate": test_eval.unknown_rejection_rate,
        },
    }
    model.metrics = {
        "accuracy": test_eval.accuracy,
        "balanced_accuracy": test_eval.balanced_accuracy,
        "macro_f1": test_eval.macro_f1,
        "unknown_rejection_rate": test_eval.unknown_rejection_rate,
        "source": metrics_source,
        "data_is_synthetic": data_is_synthetic,
    }

    manifest = model.to_dict()
    manifest["metadata"] = metadata
    manifest_bytes = (json.dumps(manifest, indent=2) + "\n").encode("utf-8")
    model_bytes = len(manifest_bytes)

    model_path = _resolve(root_path, config.output["model_path"])
    report_path = _resolve(root_path, config.output["report_path"])
    model_path.parent.mkdir(parents=True, exist_ok=True)
    model_path.write_bytes(manifest_bytes)

    report: dict[str, Any] = {
        "experiment_id": config.experiment_id,
        "feature_schema": config.dataset.get("schema", TEMPORAL_SCHEMA),
        "temporal_frames": TEMPORAL_FRAMES,
        "frame_feature_dim": FEATURE_DIM,
        "data_is_synthetic": data_is_synthetic,
        "dataset_source": config.dataset["source"],
        "configuration": config.to_dict(),
        "normalization": normalization,
        "model_bytes": model_bytes,
        "split": {
            "strategy": split.split_strategy,
            "train_samples": len(split.train),
            "val_samples": len(split.val),
            "test_samples": len(split.test),
            "train_signers": sorted({s.signer_id for s in split.train}),
            "val_signers": sorted({s.signer_id for s in split.val}),
            "test_signers": sorted({s.signer_id for s in split.test}),
            "train_videos": sorted({s.video_id for s in split.train if s.video_id}),
            "val_videos": sorted({s.video_id for s in split.val if s.video_id}),
            "test_videos": sorted({s.video_id for s in split.test if s.video_id}),
        },
        "history": history,
        "validation": val_eval.to_dict(model_bytes=model_bytes),
        "test": test_eval.to_dict(model_bytes=model_bytes),
    }

    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    return IslExperimentResult(
        status="ok",
        message=(
            f"Trained on {len(split.train)} samples ({split.split_strategy}); "
            f"test accuracy {test_eval.accuracy:.4f}, "
            f"balanced_accuracy {test_eval.balanced_accuracy:.4f}, "
            f"macro-F1 {test_eval.macro_f1:.4f}, "
            f"model_bytes {model_bytes}."
        ),
        model=model,
        report=report,
        model_path=model_path,
        report_path=report_path,
    )


def main(argv: list[str] | None = None) -> int:
    """CLI entrypoint: ``python3 -m neurosense_isl.temporal_pipeline validate|run``."""
    parser = argparse.ArgumentParser(
        description="NeuroSense X temporal ISL (30x93) training & evaluation pipeline"
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    run_parser = subparsers.add_parser("run", help="run a reproducible temporal ISL experiment")
    run_parser.add_argument("--config", required=True, type=Path)
    run_parser.add_argument("--root", default=".", type=Path)

    validate_parser = subparsers.add_parser(
        "validate", help="validate a temporal ISL JSONL dataset only"
    )
    validate_parser.add_argument("--config", required=True, type=Path)
    validate_parser.add_argument("--root", default=".", type=Path)

    args = parser.parse_args(argv)
    config = load_isl_config(args.config)

    if args.command == "validate":
        try:
            samples = load_temporal_isl_dataset(config.dataset, root=args.root)
        except DatasetValidationError as error:
            print(f"[no_dataset] {error}")
            return 1
        signers = len({sample.signer_id for sample in samples})
        videos = len({sample.video_id for sample in samples if sample.video_id})
        official_count = sum(1 for sample in samples if sample.official_split is not None)
        print(
            f"VALID: {len(samples)} samples, {signers} signers, "
            f"{videos} videos, official_split_rows={official_count}, "
            f"source: {config.dataset['source']}"
        )
        return 0

    result = run_temporal_isl_experiment(config, args.root)
    print(f"[{result.status}] {result.message}")
    if result.model_path:
        print(f"model:  {result.model_path}")
    if result.report_path:
        print(f"report: {result.report_path}")
    return 0 if result.status == "ok" else 1


if __name__ == "__main__":
    raise SystemExit(main())
