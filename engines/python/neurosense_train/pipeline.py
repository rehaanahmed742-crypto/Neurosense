"""End-to-end reproducible experiment orchestration."""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from neurosense_nn import Sequential

from .config import ExperimentConfig
from .dataset import DatasetValidationError, load_dataset
from .evaluation import evaluate_model
from .export import build_metadata, export_model
from .preprocessing import encode_labels, fit_normalization
from .splitting import signer_aware_split
from .trainer import train_model


@dataclass(frozen=True)
class ExperimentResult:
    status: str
    message: str
    model: Sequential | None = None
    report: dict[str, Any] | None = None
    model_path: Path | None = None
    report_path: Path | None = None


def _is_synthetic(source: str) -> bool:
    lowered = source.lower()
    return "synthetic" in lowered or "test fixture" in lowered


def _resolve(root: Path, value: str | Path) -> Path:
    path = Path(value)
    return path if path.is_absolute() else root / path


def run_experiment(config: ExperimentConfig, root: str | Path) -> ExperimentResult:
    root = Path(root)
    try:
        samples = load_dataset(config.dataset)
    except (DatasetValidationError, KeyError) as error:
        return ExperimentResult(
            status="no_dataset",
            message=f"No dataset available or dataset is invalid: {error}",
        )

    indices, labels = encode_labels(samples)
    if len(labels) < 2:
        return ExperimentResult(
            status="invalid_dataset",
            message="A classification dataset needs at least two distinct labels.",
        )

    split_config = config.split
    split = signer_aware_split(
        samples,
        float(split_config["train"]),
        float(split_config["val"]),
        float(split_config["test"]),
        int(split_config.get("seed", 0)),
    )
    normalization = fit_normalization(split.train)

    model, history = train_model(config, split.train, split.val, labels, normalization)
    validation_report = evaluate_model(model, split.val, labels)
    test_report = evaluate_model(model, split.test, labels)

    report: dict[str, Any] = {
        "experiment_id": config.experiment_id,
        "data_is_synthetic": _is_synthetic(str(config.dataset.get("source", ""))),
        "dataset_source": config.dataset["source"],
        "configuration": config.to_dict(),
        "normalization": normalization,
        "split": {
            "train_samples": len(split.train),
            "val_samples": len(split.val),
            "test_samples": len(split.test),
            "train_signers": sorted({sample.signer_id for sample in split.train}),
            "val_signers": sorted({sample.signer_id for sample in split.val}),
            "test_signers": sorted({sample.signer_id for sample in split.test}),
        },
        "history": history,
        "validation": validation_report,
        "test": test_report,
    }

    metadata = build_metadata(
        config, test_report, data_is_synthetic=bool(report["data_is_synthetic"])
    )
    model.metrics = {
        "accuracy": test_report["accuracy"],
        "macro_f1": test_report["macro_f1"],
        "source": metadata["metrics_source"],
        "data_is_synthetic": report["data_is_synthetic"],
    }
    model_path = _resolve(root, config.output["model_path"])
    report_path = _resolve(root, config.output["report_path"])
    export_model(model, model_path, metadata)
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    return ExperimentResult(
        status="ok",
        message=(
            f"Trained on {len(split.train)} samples from "
            f"{len(report['split']['train_signers'])} signers; "
            f"test accuracy {test_report['accuracy']:.4f}, "
            f"macro-F1 {test_report['macro_f1']:.4f}."
        ),
        model=model,
        report=report,
        model_path=model_path,
        report_path=report_path,
    )
