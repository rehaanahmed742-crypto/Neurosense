"""Cosine-normalized metric-learning temporal ISL encoder and float16 prototype index.

Implements a ``2790 -> 256 (ReLU) -> 64 (Linear + L2-normalize)`` metric-learning
encoder trained with cosine-classifier cross-entropy using vectorized NumPy
mini-batch Adam, and exports a compact ``isl-proto-10k-v1`` float16 prototype
index capable of storing 10,000+ ISL signs in ~1.3 MB of prototype weights.

Honesty constraint: never fabricates model weights or accuracy numbers. If the
configured dataset file does not exist, ``train`` exits cleanly with status
``[no_dataset]`` and writes zero artifacts.
"""

from __future__ import annotations

import argparse
import base64
import json
import math
from collections import defaultdict
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Sequence

import numpy as np

from neurosense_train.dataset import DatasetValidationError

from .pipeline import IslExperimentConfig, load_isl_config
from .temporal_pipeline import (
    TEMPORAL_FEATURE_DIM,
    TEMPORAL_FRAMES,
    TEMPORAL_SCHEMA,
    TemporalIslSample,
    _activation_derivative_numpy,
    _apply_activation_numpy,
    _cross_entropy_numpy,
    _fit_normalization_numpy,
    _is_synthetic,
    _softmax_numpy,
    load_temporal_isl_dataset,
    split_temporal_samples,
)

PROTOTYPE_INDEX_FORMAT = "isl-proto-10k-v1"
PROTOTYPE_DTYPE = "float16_le_b64"
DEFAULT_HIDDEN_UNITS = (256,)
DEFAULT_EMBEDDING_DIM = 64
DEFAULT_COSINE_SCALE = 16.0
DEFAULT_ONE_SHOT_WARNING = (
    "Prototypes indexed from single-clip or few-clip dictionary videos are one-shot/few-shot "
    "templates without independent multi-signer held-out validation."
)


@dataclass(frozen=True)
class PrototypeExperimentResult:
    """Result returned by ``run_prototype_encoder_experiment``."""

    status: str
    message: str
    manifest: dict[str, Any] | None = None
    report: dict[str, Any] | None = None
    model_path: Path | None = None
    report_path: Path | None = None


def _resolve(root: Path, value: str | Path) -> Path:
    path = Path(value)
    return path if path.is_absolute() else root / path


def l2_normalize_rows(array: np.ndarray, eps: float = 1e-12) -> np.ndarray:
    """L2-normalize a 1D vector or the last axis of a 2D matrix."""
    arr = np.asarray(array, dtype=np.float64)
    norms = np.linalg.norm(arr, axis=-1, keepdims=True)
    safe_norms = np.maximum(norms, eps)
    return arr / safe_norms


def encode_float16_prototypes(prototypes: np.ndarray) -> str:
    """Encode a ``(N, D)`` prototype matrix as little-endian IEEE-754 float16 base64."""
    arr = np.asarray(prototypes, dtype="<f2")
    if arr.ndim != 2:
        raise ValueError(f"prototypes must be 2D, got shape {arr.shape}")
    if arr.size == 0:
        return ""
    return base64.b64encode(arr.tobytes()).decode("ascii")


def decode_float16_prototypes(b64_str: str, count: int, dim: int) -> np.ndarray:
    """Decode little-endian IEEE-754 float16 base64 prototypes into float32 ``(count, dim)``."""
    if count < 0 or dim < 1:
        raise ValueError(f"invalid prototype shape ({count}, {dim})")
    if count == 0:
        if b64_str:
            raw = base64.b64decode(b64_str)
            if raw:
                raise ValueError("non-empty prototypes_b64 for prototype_count == 0")
        return np.zeros((0, dim), dtype=np.float32)

    raw = base64.b64decode(b64_str)
    expected_bytes = count * dim * 2
    if len(raw) != expected_bytes:
        raise ValueError(
            f"prototype byte length mismatch: expected {expected_bytes} bytes "
            f"({count}x{dim} float16), got {len(raw)}"
        )
    arr = np.frombuffer(raw, dtype="<f2").reshape((count, dim))
    return arr.astype(np.float32)


def encode_features(
    model_dict: dict[str, Any],
    x_raw: Sequence[float] | Sequence[Sequence[float]] | np.ndarray,
) -> np.ndarray:
    """Standardize raw temporal features and return L2-normalized 64-dim embeddings."""
    arr = np.asarray(x_raw, dtype=np.float64)
    is_single = arr.ndim == 1
    if is_single:
        arr = arr[np.newaxis, :]
    elif arr.ndim != 2:
        raise ValueError(f"x_raw must be 1D or 2D, got shape {arr.shape}")

    input_size = int(model_dict["input_size"])
    if arr.shape[1] != input_size:
        raise ValueError(f"expected feature width {input_size}, got {arr.shape[1]}")

    norm = model_dict["normalization"]
    mean = np.asarray(norm["mean"], dtype=np.float64)
    std = np.asarray(norm["std"], dtype=np.float64)
    std = np.where(np.abs(std) < 1e-8, 1.0, std)

    current = (arr - mean) / std
    for layer in model_dict["encoder_layers"]:
        w = np.asarray(layer["weights"], dtype=np.float64)
        b = np.asarray(layer["biases"], dtype=np.float64)
        act = str(layer.get("activation", "linear")).strip().lower()
        current = _apply_activation_numpy(act, current @ w + b)

    emb = l2_normalize_rows(current).astype(np.float32)
    return emb[0] if is_single else emb


def query_top_k(
    model_dict: dict[str, Any],
    features: Sequence[float] | np.ndarray,
    k: int = 3,
) -> list[dict[str, Any]]:
    """Query the float16 prototype index for the top-k cosine matches of one clip."""
    if k <= 0:
        return []
    count = int(model_dict.get("prototype_count", 0))
    dim = int(model_dict.get("embedding_dim", DEFAULT_EMBEDDING_DIM))
    if count == 0:
        return []

    feat_arr = np.asarray(features, dtype=np.float64)
    if feat_arr.ndim == 2 and feat_arr.shape[0] == 1:
        feat_arr = feat_arr[0]
    elif feat_arr.ndim != 1:
        raise ValueError(f"query_top_k expects a 1D feature vector, got shape {feat_arr.shape}")

    emb = encode_features(model_dict, feat_arr).astype(np.float32)
    prototypes = decode_float16_prototypes(str(model_dict["prototypes_b64"]), count, dim)
    proto_norms = np.maximum(np.linalg.norm(prototypes, axis=1), 1e-12)
    scores = (prototypes @ emb) / proto_norms

    top_k = min(int(k), count)
    top_indices = np.argsort(-scores, kind="mergesort")[:top_k]
    labels: list[str] = list(model_dict.get("labels", []))
    source_tags: list[str] = list(model_dict.get("source_tags", []))

    results: list[dict[str, Any]] = []
    for idx in top_indices:
        i = int(idx)
        results.append(
            {
                "label": labels[i] if i < len(labels) else f"class_{i}",
                "score": float(scores[i]),
                "source_tag": source_tags[i] if i < len(source_tags) else "",
                "index": i,
            }
        )
    return results


def _encoder_forward_numpy(
    x_std: np.ndarray,
    weights: Sequence[np.ndarray],
    biases: Sequence[np.ndarray],
    activations: Sequence[str],
    w_cls: np.ndarray,
    cosine_scale: float,
) -> tuple[np.ndarray, np.ndarray, np.ndarray, dict[str, Any]]:
    cache_layers: list[tuple[np.ndarray, np.ndarray, str]] = []
    current = x_std
    for w, b, act in zip(weights, biases, activations):
        z = current @ w + b
        a = _apply_activation_numpy(act, z)
        cache_layers.append((z, a, act))
        current = a

    emb_norms = np.maximum(np.linalg.norm(current, axis=1, keepdims=True), 1e-12)
    emb = current / emb_norms

    w_norms = np.maximum(np.linalg.norm(w_cls, axis=0, keepdims=True), 1e-12)
    w_hat = w_cls / w_norms
    logits = cosine_scale * (emb @ w_hat)
    probs = _softmax_numpy(logits)
    return probs, emb, w_hat, {
        "layers": cache_layers,
        "emb_norms": emb_norms,
        "w_norms": w_norms,
    }


def _train_cosine_encoder_numpy(
    config: IslExperimentConfig,
    train: Sequence[TemporalIslSample],
    val: Sequence[TemporalIslSample],
    labels: Sequence[str],
    normalization: dict[str, list[float]],
) -> dict[str, Any]:
    """Train a 2790->256->64 cosine-normalized encoder using vectorized mini-batch Adam."""
    if not train or not val:
        raise ValueError("train and validation splits must both be non-empty")

    seed = int(config.training.get("seed", 42))
    epochs = int(config.training.get("epochs", 80))
    patience = int(config.training.get("early_stopping_patience", 10))
    batch_size = max(1, int(config.training.get("batch_size", 32)))
    learning_rate = float(config.training.get("learning_rate", 0.001))
    weight_decay = float(config.training.get("weight_decay", 1e-4))
    beta1 = float(config.training.get("beta1", 0.9))
    beta2 = float(config.training.get("beta2", 0.999))
    epsilon = float(config.training.get("epsilon", 1e-8))
    cosine_scale = float(
        config.training.get(
            "cosine_scale",
            config.model.get("cosine_scale", DEFAULT_COSINE_SCALE),
        )
    )

    hidden_units = [int(u) for u in config.model.get("hidden_units", list(DEFAULT_HIDDEN_UNITS))]
    if not hidden_units:
        raise ValueError("model.hidden_units must contain at least one hidden layer")
    embedding_dim = int(config.model.get("embedding_dim", DEFAULT_EMBEDDING_DIM))
    hidden_activation = str(config.model.get("activation", "relu")).strip().lower()

    input_size = len(train[0].features)
    num_classes = len(labels)
    lookup = {label: index for index, label in enumerate(labels)}

    mean = np.asarray(normalization["mean"], dtype=np.float64)
    std = np.asarray(normalization["std"], dtype=np.float64)

    x_train = (np.asarray([s.features for s in train], dtype=np.float64) - mean) / std
    x_val = (np.asarray([s.features for s in val], dtype=np.float64) - mean) / std

    y_train = np.zeros((len(train), num_classes), dtype=np.float64)
    for idx, sample in enumerate(train):
        y_train[idx, lookup[sample.label]] = 1.0

    y_val = np.zeros((len(val), num_classes), dtype=np.float64)
    for idx, sample in enumerate(val):
        y_val[idx, lookup[sample.label]] = 1.0

    layer_dims = [input_size, *hidden_units, embedding_dim]
    activations = [*([hidden_activation] * len(hidden_units)), "linear"]

    rng = np.random.default_rng(seed)
    weights: list[np.ndarray] = []
    biases: list[np.ndarray] = []
    for fan_in, fan_out in zip(layer_dims[:-1], layer_dims[1:]):
        limit = math.sqrt(6.0 / (fan_in + fan_out))
        weights.append(rng.uniform(-limit, limit, size=(fan_in, fan_out)).astype(np.float64))
        biases.append(np.zeros(fan_out, dtype=np.float64))

    w_cls = rng.normal(0.0, 1.0, size=(embedding_dim, num_classes)).astype(np.float64)
    w_cls /= np.maximum(np.linalg.norm(w_cls, axis=0, keepdims=True), 1e-12)

    m_w = [np.zeros_like(w) for w in weights]
    v_w = [np.zeros_like(w) for w in weights]
    m_b = [np.zeros_like(b) for b in biases]
    v_b = [np.zeros_like(b) for b in biases]
    m_cls = np.zeros_like(w_cls)
    v_cls = np.zeros_like(w_cls)
    adam_t = 0

    train_probs, _, _, _ = _encoder_forward_numpy(
        x_train, weights, biases, activations, w_cls, cosine_scale
    )
    val_probs, _, _, _ = _encoder_forward_numpy(
        x_val, weights, biases, activations, w_cls, cosine_scale
    )
    history: dict[str, list[float]] = {
        "train_loss": [_cross_entropy_numpy(train_probs, y_train)],
        "val_loss": [_cross_entropy_numpy(val_probs, y_val)],
    }

    best_val = history["val_loss"][0]
    best_weights = [w.copy() for w in weights]
    best_biases = [b.copy() for b in biases]
    best_w_cls = w_cls.copy()
    stale = 0
    n_train = len(train)

    for _epoch in range(epochs):
        perm = rng.permutation(n_train)
        for start in range(0, n_train, batch_size):
            batch_idx = perm[start : start + batch_size]
            bx = x_train[batch_idx]
            by = y_train[batch_idx]
            probs, emb, w_hat, cache = _encoder_forward_numpy(
                bx, weights, biases, activations, w_cls, cosine_scale
            )

            d_logits = (probs - by) / len(batch_idx)
            d_w_hat = cosine_scale * (emb.T @ d_logits)
            w_norms = cache["w_norms"]
            d_w_cls = (
                d_w_hat - w_hat * np.sum(d_w_hat * w_hat, axis=0, keepdims=True)
            ) / w_norms

            d_emb = cosine_scale * (d_logits @ w_hat.T)
            emb_norms = cache["emb_norms"]
            d_z = (d_emb - emb * np.sum(d_emb * emb, axis=1, keepdims=True)) / emb_norms

            adam_t += 1
            bc1 = 1.0 - (beta1 ** adam_t)
            bc2 = 1.0 - (beta2 ** adam_t)

            layer_cache = cache["layers"]
            for layer_idx in reversed(range(len(weights))):
                a_prev = bx if layer_idx == 0 else layer_cache[layer_idx - 1][1]
                d_w = a_prev.T @ d_z
                if weight_decay > 0.0:
                    d_w = d_w + weight_decay * weights[layer_idx]
                d_b = np.sum(d_z, axis=0)

                if layer_idx > 0:
                    d_a_prev = d_z @ weights[layer_idx].T
                    z_prev, a_prev_act, act_prev = layer_cache[layer_idx - 1]
                    d_z = d_a_prev * _activation_derivative_numpy(act_prev, z_prev, a_prev_act)

                m_w[layer_idx] = beta1 * m_w[layer_idx] + (1.0 - beta1) * d_w
                v_w[layer_idx] = beta2 * v_w[layer_idx] + (1.0 - beta2) * (d_w * d_w)
                weights[layer_idx] -= (
                    learning_rate * (m_w[layer_idx] / bc1) / (np.sqrt(v_w[layer_idx] / bc2) + epsilon)
                )

                m_b[layer_idx] = beta1 * m_b[layer_idx] + (1.0 - beta1) * d_b
                v_b[layer_idx] = beta2 * v_b[layer_idx] + (1.0 - beta2) * (d_b * d_b)
                biases[layer_idx] -= (
                    learning_rate * (m_b[layer_idx] / bc1) / (np.sqrt(v_b[layer_idx] / bc2) + epsilon)
                )

            m_cls = beta1 * m_cls + (1.0 - beta1) * d_w_cls
            v_cls = beta2 * v_cls + (1.0 - beta2) * (d_w_cls * d_w_cls)
            w_cls -= learning_rate * (m_cls / bc1) / (np.sqrt(v_cls / bc2) + epsilon)
            w_cls /= np.maximum(np.linalg.norm(w_cls, axis=0, keepdims=True), 1e-12)

        train_probs, _, _, _ = _encoder_forward_numpy(
            x_train, weights, biases, activations, w_cls, cosine_scale
        )
        val_probs, _, _, _ = _encoder_forward_numpy(
            x_val, weights, biases, activations, w_cls, cosine_scale
        )
        train_loss = _cross_entropy_numpy(train_probs, y_train)
        val_loss = _cross_entropy_numpy(val_probs, y_val)
        history["train_loss"].append(train_loss)
        history["val_loss"].append(val_loss)

        if val_loss < best_val - 1e-6:
            best_val = val_loss
            best_weights = [w.copy() for w in weights]
            best_biases = [b.copy() for b in biases]
            best_w_cls = w_cls.copy()
            stale = 0
        else:
            stale += 1
            if patience > 0 and stale >= patience:
                break

    encoder_layers: list[dict[str, Any]] = []
    for w, b, act in zip(best_weights, best_biases, activations):
        encoder_layers.append(
            {
                "type": "dense",
                "input_dim": int(w.shape[0]),
                "units": int(w.shape[1]),
                "activation": act,
                "weights": [[float(val) for val in row] for row in w],
                "biases": [float(val) for val in b],
            }
        )

    return {
        "encoder_layers": encoder_layers,
        "best_weights": best_weights,
        "best_biases": best_biases,
        "activations": activations,
        "w_cls": best_w_cls,
        "cosine_scale": cosine_scale,
        "embedding_dim": embedding_dim,
        "input_size": input_size,
        "history": history,
    }


def compute_centroids_from_embeddings(
    embeddings: np.ndarray,
    sample_labels: Sequence[str],
    source_tag: str = "train_centroid",
) -> tuple[list[str], list[str], np.ndarray]:
    """Average and L2-normalize embeddings per label (sorted deterministically)."""
    grouped: dict[str, list[np.ndarray]] = defaultdict(list)
    for emb, label in zip(embeddings, sample_labels):
        grouped[label].append(np.asarray(emb, dtype=np.float64))

    ordered_labels = sorted(grouped.keys())
    if not ordered_labels:
        return [], [], np.zeros((0, embeddings.shape[1] if embeddings.ndim == 2 else 0), dtype=np.float32)

    centroids = np.vstack([np.mean(grouped[lbl], axis=0) for lbl in ordered_labels])
    centroids = l2_normalize_rows(centroids).astype(np.float32)
    source_tags = [source_tag] * len(ordered_labels)
    return ordered_labels, source_tags, centroids


def evaluate_prototype_retrieval(
    model_dict: dict[str, Any],
    samples: Sequence[TemporalIslSample],
) -> dict[str, Any]:
    """Evaluate float16 prototype Recall@1 and Recall@5 on a labeled sample split."""
    if not samples:
        return {
            "samples": 0,
            "recall_at_1": 0.0,
            "recall_at_5": 0.0,
            "covered_samples": 0,
        }

    count = int(model_dict.get("prototype_count", 0))
    dim = int(model_dict.get("embedding_dim", DEFAULT_EMBEDDING_DIM))
    proto_labels: list[str] = list(model_dict.get("labels", []))
    if count == 0 or not proto_labels:
        return {
            "samples": len(samples),
            "recall_at_1": 0.0,
            "recall_at_5": 0.0,
            "covered_samples": 0,
        }

    x_raw = np.asarray([s.features for s in samples], dtype=np.float64)
    query_embs = encode_features(model_dict, x_raw).astype(np.float32)
    prototypes = decode_float16_prototypes(str(model_dict["prototypes_b64"]), count, dim)
    proto_norms = np.maximum(np.linalg.norm(prototypes, axis=1, keepdims=True), 1e-12)
    prototypes_norm = prototypes / proto_norms

    scores = query_embs @ prototypes_norm.T  # (N, count)
    top_k = min(5, count)
    ranked = np.argsort(-scores, axis=1, kind="mergesort")[:, :top_k]

    label_set = set(proto_labels)
    hits_1 = 0
    hits_5 = 0
    covered = 0
    for row_idx, sample in enumerate(samples):
        if sample.label in label_set:
            covered += 1
        top_labels = [proto_labels[int(j)] for j in ranked[row_idx]]
        if top_labels and top_labels[0] == sample.label:
            hits_1 += 1
        if sample.label in top_labels:
            hits_5 += 1

    total = len(samples)
    return {
        "samples": total,
        "covered_samples": covered,
        "prototype_count": count,
        "recall_at_1": hits_1 / total,
        "recall_at_5": hits_5 / total,
    }


def _evaluate_cosine_classifier(
    model_dict: dict[str, Any],
    w_cls: np.ndarray,
    classifier_labels: Sequence[str],
    samples: Sequence[TemporalIslSample],
) -> float:
    if not samples:
        return 0.0
    x_raw = np.asarray([s.features for s in samples], dtype=np.float64)
    emb = encode_features(model_dict, x_raw).astype(np.float64)
    w_hat = w_cls / np.maximum(np.linalg.norm(w_cls, axis=0, keepdims=True), 1e-12)
    logits = emb @ w_hat
    pred_idx = np.argmax(logits, axis=1)
    correct = sum(
        1 for idx, sample in zip(pred_idx, samples) if classifier_labels[int(idx)] == sample.label
    )
    return correct / len(samples)


def build_prototype_manifest(
    *,
    format_version: str,
    model_version: str,
    input_size: int,
    embedding_dim: int,
    normalization: dict[str, list[float]],
    encoder_layers: list[dict[str, Any]],
    labels: list[str],
    source_tags: list[str],
    prototypes: np.ndarray,
    metadata: dict[str, Any],
) -> dict[str, Any]:
    """Construct an ``isl-proto-10k-v1`` JSON-serializable prototype index dict."""
    if len(labels) != len(source_tags):
        raise ValueError("labels and source_tags must have identical length")
    if prototypes.shape != (len(labels), embedding_dim):
        raise ValueError(
            f"prototypes shape {prototypes.shape} != ({len(labels)}, {embedding_dim})"
        )
    return {
        "format_version": format_version,
        "model_version": model_version,
        "input_size": int(input_size),
        "embedding_dim": int(embedding_dim),
        "normalization": normalization,
        "encoder_layers": encoder_layers,
        "labels": labels,
        "source_tags": source_tags,
        "prototype_count": len(labels),
        "prototype_dtype": PROTOTYPE_DTYPE,
        "prototypes_b64": encode_float16_prototypes(prototypes),
        "metadata": metadata,
    }


def run_prototype_encoder_experiment(
    config: IslExperimentConfig,
    root: str | Path,
) -> PrototypeExperimentResult:
    """Train the cosine metric-learning encoder and export float16 prototype index."""
    root_path = Path(root)
    try:
        samples = load_temporal_isl_dataset(config.dataset, root=root_path)
    except (DatasetValidationError, KeyError) as error:
        return PrototypeExperimentResult(
            status="no_dataset",
            message=f"No dataset available or dataset is invalid: {error}",
        )

    expected_input_size = int(config.model.get("input_size", TEMPORAL_FEATURE_DIM))
    if expected_input_size != len(samples[0].features):
        return PrototypeExperimentResult(
            status="invalid_dataset",
            message=(
                f"Dataset feature dimension {len(samples[0].features)} does not match "
                f"model.input_size {expected_input_size}."
            ),
        )

    labels = sorted({sample.label for sample in samples})
    if len(labels) < 2:
        return PrototypeExperimentResult(
            status="invalid_dataset",
            message="A metric-learning classification dataset needs at least two distinct labels.",
        )

    split = split_temporal_samples(
        samples,
        float(config.split["train"]),
        float(config.split["val"]),
        float(config.split["test"]),
        int(config.split.get("seed", 42)),
    )
    if not split.train or not split.val or not split.test:
        return PrototypeExperimentResult(
            status="invalid_dataset",
            message="Train, val, and test splits must all be non-empty.",
        )

    x_train_raw = np.asarray([s.features for s in split.train], dtype=np.float64)
    normalization = _fit_normalization_numpy(x_train_raw)
    trained = _train_cosine_encoder_numpy(config, split.train, split.val, labels, normalization)

    # Build temporary encoder dict to compute train-split class centroids.
    model_version = str(config.model.get("model_version", "isl-proto-encoder-v1"))
    format_version = str(config.model.get("format_version", PROTOTYPE_INDEX_FORMAT))
    source_tag = str(config.model.get("source_tag", "include50-train-centroid"))

    encoder_stub: dict[str, Any] = {
        "input_size": trained["input_size"],
        "embedding_dim": trained["embedding_dim"],
        "normalization": normalization,
        "encoder_layers": trained["encoder_layers"],
    }
    train_embs = encode_features(encoder_stub, x_train_raw)
    proto_labels, proto_tags, centroids = compute_centroids_from_embeddings(
        train_embs,
        [s.label for s in split.train],
        source_tag=source_tag,
    )

    data_is_synthetic = _is_synthetic(str(config.dataset.get("source", "")))
    trained_at = datetime.now(timezone.utc).isoformat()

    manifest = build_prototype_manifest(
        format_version=format_version,
        model_version=model_version,
        input_size=trained["input_size"],
        embedding_dim=trained["embedding_dim"],
        normalization=normalization,
        encoder_layers=trained["encoder_layers"],
        labels=proto_labels,
        source_tags=proto_tags,
        prototypes=centroids,
        metadata={
            "experiment_id": config.experiment_id,
            "feature_schema": config.dataset.get("schema", TEMPORAL_SCHEMA),
            "temporal_frames": TEMPORAL_FRAMES,
            "frame_feature_dim": len(samples[0].features) // TEMPORAL_FRAMES,
            "encoder_dataset": config.dataset["source"],
            "data_is_synthetic": data_is_synthetic,
            "split_strategy": split.split_strategy,
            "cosine_scale": trained["cosine_scale"],
            "encoder_val_accuracy": 0.0,
            "encoder_test_accuracy": 0.0,
            "encoder_val_recall_at_1": 0.0,
            "encoder_val_recall_at_5": 0.0,
            "encoder_test_recall_at_1": 0.0,
            "encoder_test_recall_at_5": 0.0,
            "index_one_shot_warning": (
                "Encoder prototypes are train-split class centroids; any external dictionary "
                "signs later indexed from single or few videos are one-shot/few-shot prototypes "
                "without independent multi-signer validation."
            ),
            "trained_at": trained_at,
        },
    )

    val_retrieval = evaluate_prototype_retrieval(manifest, split.val)
    test_retrieval = evaluate_prototype_retrieval(manifest, split.test)
    val_cls_acc = _evaluate_cosine_classifier(manifest, trained["w_cls"], labels, split.val)
    test_cls_acc = _evaluate_cosine_classifier(manifest, trained["w_cls"], labels, split.test)

    manifest["metadata"]["encoder_val_accuracy"] = val_cls_acc
    manifest["metadata"]["encoder_test_accuracy"] = test_cls_acc
    manifest["metadata"]["encoder_val_recall_at_1"] = val_retrieval["recall_at_1"]
    manifest["metadata"]["encoder_val_recall_at_5"] = val_retrieval["recall_at_5"]
    manifest["metadata"]["encoder_test_recall_at_1"] = test_retrieval["recall_at_1"]
    manifest["metadata"]["encoder_test_recall_at_5"] = test_retrieval["recall_at_5"]

    manifest_bytes = (json.dumps(manifest, indent=2) + "\n").encode("utf-8")
    model_bytes = len(manifest_bytes)
    proto_raw_bytes = len(proto_labels) * trained["embedding_dim"] * 2

    model_path = _resolve(root_path, config.output["model_path"])
    report_path = _resolve(root_path, config.output["report_path"])
    model_path.parent.mkdir(parents=True, exist_ok=True)
    model_path.write_bytes(manifest_bytes)

    report: dict[str, Any] = {
        "experiment_id": config.experiment_id,
        "format_version": format_version,
        "model_version": model_version,
        "feature_schema": config.dataset.get("schema", TEMPORAL_SCHEMA),
        "data_is_synthetic": data_is_synthetic,
        "encoder_dataset": config.dataset["source"],
        "trained_at": trained_at,
        "model_bytes": model_bytes,
        "prototype_count": len(proto_labels),
        "prototype_raw_bytes": proto_raw_bytes,
        "split": {
            "strategy": split.split_strategy,
            "train_samples": len(split.train),
            "val_samples": len(split.val),
            "test_samples": len(split.test),
            "train_classes": len(proto_labels),
            "total_classes": len(labels),
        },
        "history": trained["history"],
        "validation": {
            "classification_accuracy": val_cls_acc,
            **val_retrieval,
        },
        "test": {
            "classification_accuracy": test_cls_acc,
            **test_retrieval,
        },
    }
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    return PrototypeExperimentResult(
        status="ok",
        message=(
            f"Trained prototype encoder on {len(split.train)} samples ({split.split_strategy}); "
            f"test cls_acc={test_cls_acc:.4f}, "
            f"Recall@1={test_retrieval['recall_at_1']:.4f}, "
            f"Recall@5={test_retrieval['recall_at_5']:.4f}, "
            f"prototypes={len(proto_labels)}, model_bytes={model_bytes}."
        ),
        manifest=manifest,
        report=report,
        model_path=model_path,
        report_path=report_path,
    )


def index_jsonl_prototypes(
    *,
    encoder_path: str | Path,
    jsonl_path: str | Path,
    output_path: str | Path,
    source_tag: str = "isl_10k_dict",
    batch_size: int = 256,
    merge_existing: bool = False,
) -> dict[str, Any]:
    """Encode all temporal clips in ``jsonl_path`` into float16 prototypes."""
    enc_path = Path(encoder_path)
    src_path = Path(jsonl_path)
    out_path = Path(output_path)

    if not enc_path.is_file():
        raise FileNotFoundError(f"encoder manifest not found: {enc_path}")
    if not src_path.is_file():
        raise DatasetValidationError(f"dataset JSONL not found: {src_path}")

    encoder = json.loads(enc_path.read_text(encoding="utf-8"))
    input_size = int(encoder["input_size"])
    embedding_dim = int(encoder["embedding_dim"])

    sum_by_label: dict[str, np.ndarray] = {}
    count_by_label: dict[str, int] = defaultdict(int)
    tag_by_label: dict[str, str] = {}

    if merge_existing and int(encoder.get("prototype_count", 0)) > 0:
        existing_protos = decode_float16_prototypes(
            str(encoder["prototypes_b64"]),
            int(encoder["prototype_count"]),
            embedding_dim,
        )
        existing_labels: list[str] = list(encoder.get("labels", []))
        existing_tags: list[str] = list(encoder.get("source_tags", []))
        for idx, lbl in enumerate(existing_labels):
            sum_by_label[lbl] = existing_protos[idx].astype(np.float64)
            count_by_label[lbl] = 1
            tag_by_label[lbl] = existing_tags[idx] if idx < len(existing_tags) else "encoder"

    pending_features: list[list[float]] = []
    pending_labels: list[str] = []
    pending_tags: list[str] = []
    total_rows = 0

    def _flush_batch() -> None:
        if not pending_features:
            return
        embs = encode_features(encoder, np.asarray(pending_features, dtype=np.float64))
        for emb_row, lbl, tag in zip(embs, pending_labels, pending_tags):
            vec = np.asarray(emb_row, dtype=np.float64)
            if lbl in sum_by_label:
                sum_by_label[lbl] = sum_by_label[lbl] + vec
            else:
                sum_by_label[lbl] = vec
                tag_by_label[lbl] = tag
            count_by_label[lbl] += 1
        pending_features.clear()
        pending_labels.clear()
        pending_tags.clear()

    with src_path.open("r", encoding="utf-8") as stream:
        for line_no, raw_line in enumerate(stream, start=1):
            stripped = raw_line.strip()
            if not stripped:
                continue
            try:
                row = json.loads(stripped)
            except json.JSONDecodeError as exc:
                raise DatasetValidationError(f"line {line_no}: invalid JSON: {exc}") from exc
            if not isinstance(row, dict):
                raise DatasetValidationError(f"line {line_no}: expected JSON object")

            label = str(row.get("label") or "").strip()
            if not label:
                raise DatasetValidationError(f"line {line_no}: missing label")
            feats = row.get("landmarks")
            if not isinstance(feats, list) or len(feats) != input_size:
                raise DatasetValidationError(
                    f"line {line_no}: expected {input_size} landmarks, "
                    f"got {len(feats) if isinstance(feats, list) else type(feats).__name__}"
                )
            row_tag = str(row.get("source_tag") or source_tag).strip() or source_tag

            pending_features.append([float(v) for v in feats])
            pending_labels.append(label)
            pending_tags.append(row_tag)
            total_rows += 1
            if len(pending_features) >= batch_size:
                _flush_batch()

    _flush_batch()
    if not sum_by_label:
        raise DatasetValidationError(f"no valid samples found in {src_path}")

    ordered_labels = sorted(sum_by_label.keys())
    ordered_tags = [tag_by_label[lbl] for lbl in ordered_labels]
    averaged = np.vstack(
        [sum_by_label[lbl] / max(1, count_by_label[lbl]) for lbl in ordered_labels]
    )
    prototypes = l2_normalize_rows(averaged).astype(np.float32)

    base_meta = dict(encoder.get("metadata", {}))
    base_meta.update(
        {
            "indexed_jsonl": str(src_path),
            "indexed_samples": total_rows,
            "indexed_unique_labels": len(ordered_labels),
            "multi_video_averaged_labels": sum(1 for c in count_by_label.values() if c > 1),
            "index_one_shot_warning": DEFAULT_ONE_SHOT_WARNING,
            "indexed_at": datetime.now(timezone.utc).isoformat(),
        }
    )

    indexed_manifest = build_prototype_manifest(
        format_version=str(encoder.get("format_version", PROTOTYPE_INDEX_FORMAT)),
        model_version=str(encoder.get("model_version", "isl-proto-encoder-v1")),
        input_size=input_size,
        embedding_dim=embedding_dim,
        normalization=encoder["normalization"],
        encoder_layers=encoder["encoder_layers"],
        labels=ordered_labels,
        source_tags=ordered_tags,
        prototypes=prototypes,
        metadata=base_meta,
    )

    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(indexed_manifest, indent=2) + "\n", encoding="utf-8")
    return indexed_manifest


def _load_jsonl_as_samples(jsonl_path: Path, input_size: int) -> list[TemporalIslSample]:
    return load_temporal_isl_dataset(
        {
            "path": str(jsonl_path),
            "format": "jsonl",
            "feature_dim": input_size,
            "schema": TEMPORAL_SCHEMA,
        }
    )


def main(argv: list[str] | None = None) -> int:
    """CLI entrypoint: ``python3 -m neurosense_isl.prototype_encoder train|index|eval``."""
    parser = argparse.ArgumentParser(
        description="NeuroSense X metric-learning ISL prototype encoder & 10k float16 indexer"
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    train_p = subparsers.add_parser("train", help="train 2790->256->64 cosine encoder")
    train_p.add_argument("--config", required=True, type=Path)
    train_p.add_argument("--root", default=".", type=Path)

    index_p = subparsers.add_parser("index", help="index JSONL clips into float16 prototypes")
    index_p.add_argument("--encoder", required=True, type=Path)
    index_p.add_argument("--jsonl", required=True, type=Path)
    index_p.add_argument("--output", required=True, type=Path)
    index_p.add_argument("--source-tag", default="isl_10k_dict", type=str)
    index_p.add_argument("--batch-size", default=256, type=int)
    index_p.add_argument("--merge-existing", action="store_true")

    eval_p = subparsers.add_parser("eval", help="evaluate float16 prototype index on a JSONL split")
    eval_p.add_argument("--model", required=True, type=Path)
    eval_p.add_argument("--jsonl", required=True, type=Path)
    eval_p.add_argument("--split", default=None, choices=("train", "val", "test"))
    eval_p.add_argument("--output", default=None, type=Path)

    args = parser.parse_args(argv)

    if args.command == "train":
        config = load_isl_config(args.config)
        result = run_prototype_encoder_experiment(config, args.root)
        print(f"[{result.status}] {result.message}")
        if result.model_path:
            print(f"model:  {result.model_path}")
        if result.report_path:
            print(f"report: {result.report_path}")
        return 0 if result.status == "ok" else 1

    if args.command == "index":
        try:
            manifest = index_jsonl_prototypes(
                encoder_path=args.encoder,
                jsonl_path=args.jsonl,
                output_path=args.output,
                source_tag=args.source_tag,
                batch_size=args.batch_size,
                merge_existing=args.merge_existing,
            )
        except (DatasetValidationError, FileNotFoundError) as error:
            print(f"[no_dataset] {error}")
            return 1
        proto_bytes = manifest["prototype_count"] * manifest["embedding_dim"] * 2
        print(
            f"[ok] Indexed {manifest['metadata']['indexed_samples']} clips into "
            f"{manifest['prototype_count']} float16 prototypes "
            f"({proto_bytes} raw bytes) -> {args.output}"
        )
        return 0

    if args.command == "eval":
        if not args.model.is_file():
            print(f"[no_model] model manifest not found: {args.model}")
            return 1
        model_dict = json.loads(args.model.read_text(encoding="utf-8"))
        try:
            samples = _load_jsonl_as_samples(args.jsonl, int(model_dict["input_size"]))
        except DatasetValidationError as error:
            print(f"[no_dataset] {error}")
            return 1
        if args.split is not None:
            samples = [s for s in samples if s.official_split == args.split]
        metrics = evaluate_prototype_retrieval(model_dict, samples)
        if args.output is not None:
            args.output.parent.mkdir(parents=True, exist_ok=True)
            args.output.write_text(json.dumps(metrics, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(metrics, indent=2))
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
