"""Reproducible ISL training, validation, evaluation, and export pipeline.

Honesty constraint: never fabricates model weights or accuracy numbers. If the
configured dataset file does not exist, ``validate`` and ``run`` exit cleanly
with status ``[no_dataset]`` and write zero artifacts.
"""

from __future__ import annotations

import argparse
import copy
import json
import math
import random
from collections import defaultdict
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Sequence

from neurosense_nn import Dense, Sequential
from neurosense_nn import losses as nn_losses
from neurosense_nn.metrics import confusion_matrix, precision_recall_f1
from neurosense_train.dataset import DatasetValidationError

from .landmarks import FEATURE_DIM, FEATURE_SCHEMA

DEFAULT_NEGATIVE_LABELS = ("no_sign", "unknown")


@dataclass(frozen=True)
class IslExperimentConfig:
    """Experiment configuration for ISL static bimanual classification."""

    experiment_id: str
    dataset: dict[str, Any]
    split: dict[str, Any]
    preprocessing: dict[str, Any]
    model: dict[str, Any]
    training: dict[str, Any]
    output: dict[str, Any]
    evaluation: dict[str, Any]
    source_path: str | None = None

    def to_dict(self) -> dict[str, Any]:
        data: dict[str, Any] = {
            "experiment_id": self.experiment_id,
            "dataset": self.dataset,
            "split": self.split,
            "preprocessing": self.preprocessing,
            "model": self.model,
            "training": self.training,
            "output": self.output,
            "evaluation": self.evaluation,
        }
        if self.source_path:
            data["config_source"] = self.source_path
        return data


@dataclass(frozen=True)
class IslSample:
    """Single validated ISL sample with signer and optional video provenance."""

    features: list[float]
    label: str
    signer_id: str
    video_id: str | None = None


@dataclass(frozen=True)
class IslSplitResult:
    """Signer- and video-grouped train/val/test split."""

    train: list[IslSample]
    val: list[IslSample]
    test: list[IslSample]


@dataclass(frozen=True)
class IslEvaluationReport:
    """Structured ISL evaluation report (typed mirror of exported dict)."""

    samples: int
    accuracy: float
    balanced_accuracy: float
    macro_precision: float
    macro_recall: float
    macro_f1: float
    per_class: dict[str, dict[str, Any]]
    confusion_matrix: list[list[int]]
    labels: list[str]
    unknown_rejection_rate: float
    confidence_threshold: float

    def to_dict(self, *, model_bytes: int | None = None) -> dict[str, Any]:
        payload: dict[str, Any] = {
            "samples": self.samples,
            "accuracy": self.accuracy,
            "balanced_accuracy": self.balanced_accuracy,
            "macro_precision": self.macro_precision,
            "macro_recall": self.macro_recall,
            "macro_f1": self.macro_f1,
            "per_class": self.per_class,
            "confusion_matrix": self.confusion_matrix,
            "labels": self.labels,
            "unknown_rejection_rate": self.unknown_rejection_rate,
            "confidence_threshold": self.confidence_threshold,
        }
        if model_bytes is not None:
            payload["model_bytes"] = model_bytes
        return payload


@dataclass(frozen=True)
class IslExperimentResult:
    """Result returned by ``run_isl_experiment``."""

    status: str
    message: str
    model: Sequential | None = None
    report: dict[str, Any] | None = None
    model_path: Path | None = None
    report_path: Path | None = None


def load_isl_config(path: str | Path) -> IslExperimentConfig:
    """Load and validate an ISL JSON experiment configuration."""
    source = Path(path)
    data: dict[str, Any] = json.loads(source.read_text(encoding="utf-8"))
    required = ("experiment_id", "dataset", "split", "preprocessing", "model", "training", "output")
    missing = [key for key in required if key not in data]
    if missing:
        raise ValueError(f"experiment config missing required keys: {', '.join(missing)}")

    split = data["split"]
    total = sum(float(split[key]) for key in ("train", "val", "test"))
    if abs(total - 1.0) > 1e-6:
        raise ValueError(f"split ratios must sum to 1.0, got {total}")

    if not str(data["dataset"].get("source", "")).strip():
        raise ValueError("dataset.source must document the origin and licence")

    return IslExperimentConfig(
        experiment_id=str(data["experiment_id"]),
        dataset=dict(data["dataset"]),
        split=dict(split),
        preprocessing=dict(data["preprocessing"]),
        model=dict(data["model"]),
        training=dict(data["training"]),
        output=dict(data["output"]),
        evaluation=dict(data.get("evaluation", {})),
        source_path=str(source),
    )


def _resolve(root: Path, value: str | Path) -> Path:
    path = Path(value)
    return path if path.is_absolute() else root / path


def load_isl_dataset(
    dataset_config: dict[str, Any],
    root: str | Path | None = None,
) -> list[IslSample]:
    """Load and validate an ISL JSONL dataset without downloading anything."""
    raw_path = Path(dataset_config["path"])
    path = raw_path if (raw_path.is_absolute() or root is None) else Path(root) / raw_path
    if not path.is_file():
        raise DatasetValidationError(f"dataset file not found: {path}")

    file_format = str(dataset_config.get("format", "jsonl")).strip().lower()
    if file_format != "jsonl":
        raise DatasetValidationError(f"ISL pipeline requires jsonl format, got {file_format!r}")

    signer_key = str(dataset_config.get("signer_column", "signer_id"))
    video_key = str(dataset_config.get("video_column", "video_id"))
    label_key = str(dataset_config.get("label_column", "label"))
    features_key = str(dataset_config.get("features_key", "landmarks"))
    expected_dim = int(dataset_config.get("feature_dim", FEATURE_DIM))
    expected_schema = dataset_config.get("schema", FEATURE_SCHEMA)

    samples: list[IslSample] = []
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
                IslSample(
                    features=features,
                    label=label,
                    signer_id=signer_id,
                    video_id=video_id,
                )
            )

    if not samples:
        raise DatasetValidationError("dataset is empty")
    return samples


def signer_video_split(
    samples: Sequence[IslSample],
    train_fraction: float,
    val_fraction: float,
    test_fraction: float,
    seed: int,
) -> IslSplitResult:
    """Split samples into disjoint train/val/test sets grouped by signer and video.

    Connected-component grouping over ``(signer_id, video_id)`` guarantees zero
    signer leakage and zero video leakage across splits.
    """
    if not samples:
        raise ValueError("cannot split an empty dataset")
    if abs((train_fraction + val_fraction + test_fraction) - 1.0) > 1e-6:
        raise ValueError("split fractions must sum to 1.0")

    parent = list(range(len(samples)))

    def find(node: int) -> int:
        while parent[node] != node:
            parent[node] = parent[parent[node]]
            node = parent[node]
        return node

    def union(a: int, b: int) -> None:
        ra, rb = find(a), find(b)
        if ra != rb:
            if ra < rb:
                parent[rb] = ra
            else:
                parent[ra] = rb

    signer_owner: dict[str, int] = {}
    video_owner: dict[str, int] = {}
    for idx, sample in enumerate(samples):
        if sample.signer_id in signer_owner:
            union(idx, signer_owner[sample.signer_id])
        else:
            signer_owner[sample.signer_id] = idx
        if sample.video_id:
            if sample.video_id in video_owner:
                union(idx, video_owner[sample.video_id])
            else:
                video_owner[sample.video_id] = idx

    components: dict[int, list[IslSample]] = defaultdict(list)
    for idx, sample in enumerate(samples):
        components[find(idx)].append(sample)

    group_keys = sorted(
        components.keys(),
        key=lambda root_idx: (
            components[root_idx][0].signer_id,
            components[root_idx][0].video_id or "",
            root_idx,
        ),
    )
    if len(group_keys) < 3:
        raise ValueError(
            f"need at least 3 independent signer/video groups for split, got {len(group_keys)}"
        )

    n = len(group_keys)
    n_train = min(n - 2, max(1, round(n * train_fraction)))
    n_val = min(n - n_train - 1, max(1, round(n * val_fraction)))

    shuffled = list(group_keys)
    random.Random(seed).shuffle(shuffled)
    train_groups = set(shuffled[:n_train])
    val_groups = set(shuffled[n_train : n_train + n_val])
    test_groups = set(shuffled[n_train + n_val :])

    return IslSplitResult(
        train=[s for idx, s in enumerate(samples) if find(idx) in train_groups],
        val=[s for idx, s in enumerate(samples) if find(idx) in val_groups],
        test=[s for idx, s in enumerate(samples) if find(idx) in test_groups],
    )


def _fit_normalization(samples: Sequence[IslSample]) -> dict[str, list[float]]:
    if not samples:
        raise ValueError("cannot fit normalization on an empty split")
    width = len(samples[0].features)
    mean = [sum(s.features[j] for s in samples) / len(samples) for j in range(width)]
    std = [
        math.sqrt(sum((s.features[j] - mean[j]) ** 2 for s in samples) / len(samples)) or 1.0
        for j in range(width)
    ]
    return {"mean": mean, "std": std}


def _encode_labels(samples: Sequence[IslSample]) -> list[str]:
    return sorted({sample.label for sample in samples})


def _build_isl_model(
    config: IslExperimentConfig,
    input_size: int,
    labels: Sequence[str],
    normalization: dict[str, list[float]],
) -> Sequential:
    hidden_units = list(config.model.get("hidden_units", [128, 64]))
    activation = str(config.model.get("activation", "relu"))
    model = Sequential(
        name=config.experiment_id,
        input_size=input_size,
        input_name="landmarks",
        model_version=str(config.model.get("model_version", f"{config.experiment_id}-v1")),
    )
    for units in hidden_units:
        model.add(Dense(int(units), activation=activation))
    model.add(Dense(len(labels), activation="softmax"))
    model.compile(
        loss="cross_entropy",
        optimizer=str(config.training.get("optimizer", "adam")),
        learning_rate=float(config.training.get("learning_rate", 0.001)),
        output_activation="softmax",
        labels=list(labels),
        normalization=normalization,
    )
    return model


def _loss(model: Sequential, samples: Sequence[IslSample], labels: Sequence[str]) -> float:
    lookup = {label: index for index, label in enumerate(labels)}
    classes = len(labels)
    targets = [[0.0] * classes for _ in samples]
    for i, sample in enumerate(samples):
        targets[i][lookup[sample.label]] = 1.0
    return nn_losses.value(model.loss, model.predict([s.features for s in samples]), targets)


def _train_isl_model(
    config: IslExperimentConfig,
    train: Sequence[IslSample],
    val: Sequence[IslSample],
    labels: Sequence[str],
    normalization: dict[str, list[float]],
) -> tuple[Sequential, dict[str, list[float]]]:
    if not train or not val:
        raise ValueError("train and validation splits must both be non-empty")
    seed = int(config.training.get("seed", 0))
    epochs = int(config.training.get("epochs", 50))
    patience = int(config.training.get("early_stopping_patience", 5))
    batch_size = int(config.training.get("batch_size", 32))
    optimizer_name = str(config.training.get("optimizer", "adam")).strip().lower()

    if len(train) >= 200 and optimizer_name == "adam":
        try:
            from .temporal_pipeline import _train_temporal_mlp_numpy

            return _train_temporal_mlp_numpy(config, train, val, labels, normalization)  # type: ignore[arg-type]
        except ImportError:
            pass

    model = _build_isl_model(config, len(train[0].features), labels, normalization)
    lookup = {label: index for index, label in enumerate(labels)}
    train_indices = [lookup[sample.label] for sample in train]
    train_x = [sample.features for sample in train]

    history: dict[str, list[float]] = {
        "train_loss": [_loss(model, train, labels)],
        "val_loss": [_loss(model, val, labels)],
    }
    best_val = history["val_loss"][0]
    best_weights: list[list[list[float]]] = []
    best_biases: list[list[float]] = []
    stale = 0

    for epoch in range(epochs):
        model.train(
            train_x,
            train_indices,
            epochs=1,
            batch_size=batch_size,
            shuffle_seed=seed + epoch,
            verbose=False,
        )
        train_loss = _loss(model, train, labels)
        val_loss = _loss(model, val, labels)
        history["train_loss"].append(train_loss)
        history["val_loss"].append(val_loss)

        if val_loss < best_val - 1e-6:
            best_val = val_loss
            best_weights = copy.deepcopy([layer.weights for layer in model.layers])
            best_biases = copy.deepcopy([layer.biases for layer in model.layers])
            stale = 0
        else:
            stale += 1
            if patience > 0 and stale >= patience:
                break

    if best_weights:
        for layer, weights, biases in zip(model.layers, best_weights, best_biases):
            layer.weights = weights
            layer.biases = biases
    return model, history


def evaluate_isl_predictions(
    y_true: Sequence[int],
    probabilities: Sequence[Sequence[float]],
    labels: Sequence[str],
    *,
    confidence_threshold: float = 0.0,
    negative_labels: Sequence[str] = DEFAULT_NEGATIVE_LABELS,
) -> IslEvaluationReport:
    """Compute complete ISL classification & unknown-rejection metrics."""
    if len(y_true) != len(probabilities):
        raise ValueError("y_true and probabilities must have the same length")
    if not labels:
        raise ValueError("labels must be non-empty")

    classes = len(labels)
    neg_set = {name.strip().lower() for name in negative_labels}
    neg_indices = [idx for idx, label in enumerate(labels) if label.strip().lower() in neg_set]
    fallback_neg_idx = neg_indices[0] if neg_indices else None

    y_pred: list[int] = []
    rejected_flags: list[bool] = []
    for probs in probabilities:
        if len(probs) != classes:
            raise ValueError(f"probability vector length {len(probs)} != {classes}")
        pred_idx = max(range(classes), key=probs.__getitem__)
        max_prob = float(probs[pred_idx])
        below_thresh = confidence_threshold > 0.0 and max_prob < confidence_threshold
        is_neg_class = pred_idx in neg_indices
        is_rejected = below_thresh or is_neg_class
        rejected_flags.append(is_rejected)
        if below_thresh and fallback_neg_idx is not None:
            y_pred.append(fallback_neg_idx)
        else:
            y_pred.append(pred_idx)

    matrix = confusion_matrix(y_true, y_pred, classes)
    precision, recall, f1 = precision_recall_f1(matrix)
    supports = [sum(matrix[i]) for i in range(classes)]
    correct = sum(1 for actual, pred in zip(y_true, y_pred) if actual == pred)
    accuracy = correct / len(y_true) if y_true else 0.0

    present_recalls = [recall[i] for i in range(classes) if supports[i] > 0]
    balanced_accuracy = sum(present_recalls) / len(present_recalls) if present_recalls else 0.0
    macro_precision = sum(precision) / classes
    macro_recall = sum(recall) / classes
    macro_f1 = sum(f1) / classes

    per_class = {
        label: {
            "precision": precision[i],
            "recall": recall[i],
            "f1": f1[i],
            "support": supports[i],
        }
        for i, label in enumerate(labels)
    }

    true_neg_indices = [i for i, actual in enumerate(y_true) if actual in neg_indices]
    if true_neg_indices:
        unknown_rejection_rate = sum(
            1 for i in true_neg_indices if rejected_flags[i]
        ) / len(true_neg_indices)
    else:
        unknown_rejection_rate = (
            sum(1 for flag in rejected_flags if flag) / len(y_true) if y_true else 0.0
        )

    return IslEvaluationReport(
        samples=len(y_true),
        accuracy=accuracy,
        balanced_accuracy=balanced_accuracy,
        macro_precision=macro_precision,
        macro_recall=macro_recall,
        macro_f1=macro_f1,
        per_class=per_class,
        confusion_matrix=matrix,
        labels=list(labels),
        unknown_rejection_rate=unknown_rejection_rate,
        confidence_threshold=float(confidence_threshold),
    )


def evaluate_isl_model(
    model: Sequential,
    samples: Sequence[IslSample],
    labels: Sequence[str],
    *,
    confidence_threshold: float = 0.0,
    negative_labels: Sequence[str] = DEFAULT_NEGATIVE_LABELS,
) -> IslEvaluationReport:
    """Run real inference on ``samples`` and compute all ISL metrics."""
    lookup = {label: index for index, label in enumerate(labels)}
    y_true = [lookup[sample.label] for sample in samples]
    probabilities = model.predict([sample.features for sample in samples])
    return evaluate_isl_predictions(
        y_true,
        probabilities,
        labels,
        confidence_threshold=confidence_threshold,
        negative_labels=negative_labels,
    )


def _is_synthetic(source: str) -> bool:
    lowered = source.lower()
    return "synthetic" in lowered or "test fixture" in lowered


def run_isl_experiment(config: IslExperimentConfig, root: str | Path) -> IslExperimentResult:
    """Execute end-to-end ISL experiment if and only if a valid dataset exists."""
    root_path = Path(root)
    try:
        samples = load_isl_dataset(config.dataset, root=root_path)
    except (DatasetValidationError, KeyError) as error:
        return IslExperimentResult(
            status="no_dataset",
            message=f"No dataset available or dataset is invalid: {error}",
        )

    expected_input_size = int(config.model.get("input_size", FEATURE_DIM))
    if expected_input_size != len(samples[0].features):
        return IslExperimentResult(
            status="invalid_dataset",
            message=(
                f"Dataset feature dimension {len(samples[0].features)} does not match "
                f"model.input_size {expected_input_size}."
            ),
        )

    labels = _encode_labels(samples)
    if len(labels) < 2:
        return IslExperimentResult(
            status="invalid_dataset",
            message="A classification dataset needs at least two distinct labels.",
        )

    split = signer_video_split(
        samples,
        float(config.split["train"]),
        float(config.split["val"]),
        float(config.split["test"]),
        int(config.split.get("seed", 0)),
    )
    normalization = _fit_normalization(split.train)
    model, history = _train_isl_model(config, split.train, split.val, labels, normalization)

    confidence_threshold = float(config.evaluation.get("confidence_threshold", 0.0))
    negative_labels = tuple(config.evaluation.get("negative_labels", DEFAULT_NEGATIVE_LABELS))
    val_eval = evaluate_isl_model(
        model,
        split.val,
        labels,
        confidence_threshold=confidence_threshold,
        negative_labels=negative_labels,
    )
    test_eval = evaluate_isl_model(
        model,
        split.test,
        labels,
        confidence_threshold=confidence_threshold,
        negative_labels=negative_labels,
    )

    data_is_synthetic = _is_synthetic(str(config.dataset.get("source", "")))
    metadata: dict[str, Any] = {
        "experiment_id": config.experiment_id,
        "model_version": config.model.get("model_version", f"{config.experiment_id}-v1"),
        "feature_schema": config.dataset.get("schema", FEATURE_SCHEMA),
        "dataset_source": config.dataset["source"],
        "dataset_format": config.dataset.get("format", "jsonl"),
        "data_is_synthetic": data_is_synthetic,
        "seed": int(config.training.get("seed", 0)),
        "split": dict(config.split),
        "configuration": config.to_dict(),
        "trained_at": datetime.now(timezone.utc).isoformat(),
        "metrics_source": "held-out, signer-and-video-independent test split",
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
        "source": metadata["metrics_source"],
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
        "feature_schema": config.dataset.get("schema", FEATURE_SCHEMA),
        "data_is_synthetic": data_is_synthetic,
        "dataset_source": config.dataset["source"],
        "configuration": config.to_dict(),
        "normalization": normalization,
        "model_bytes": model_bytes,
        "split": {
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
            f"Trained on {len(split.train)} samples from "
            f"{len(report['split']['train_signers'])} signers; "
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
    """CLI entrypoint: ``python3 -m neurosense_isl.pipeline validate|run``."""
    parser = argparse.ArgumentParser(description="NeuroSense X ISL training & evaluation pipeline")
    subparsers = parser.add_subparsers(dest="command", required=True)

    run_parser = subparsers.add_parser("run", help="run a reproducible ISL experiment")
    run_parser.add_argument("--config", required=True, type=Path)
    run_parser.add_argument("--root", default=".", type=Path)

    validate_parser = subparsers.add_parser("validate", help="validate an ISL JSONL dataset only")
    validate_parser.add_argument("--config", required=True, type=Path)
    validate_parser.add_argument("--root", default=".", type=Path)

    args = parser.parse_args(argv)
    config = load_isl_config(args.config)

    if args.command == "validate":
        try:
            samples = load_isl_dataset(config.dataset, root=args.root)
        except DatasetValidationError as error:
            print(f"[no_dataset] {error}")
            return 1
        signers = len({sample.signer_id for sample in samples})
        videos = len({sample.video_id for sample in samples if sample.video_id})
        print(
            f"VALID: {len(samples)} samples, {signers} signers, "
            f"{videos} videos, source: {config.dataset['source']}"
        )
        return 0

    result = run_isl_experiment(config, args.root)
    print(f"[{result.status}] {result.message}")
    if result.model_path:
        print(f"model:  {result.model_path}")
    if result.report_path:
        print(f"report: {result.report_path}")
    return 0 if result.status == "ok" else 1


if __name__ == "__main__":
    raise SystemExit(main())
