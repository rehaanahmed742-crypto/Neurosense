"""Versioned, reproducible experiment configuration (JSON, no extra deps)."""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any


@dataclass(frozen=True)
class ExperimentConfig:
    experiment_id: str
    dataset: dict[str, Any]
    split: dict[str, Any]
    preprocessing: dict[str, Any]
    model: dict[str, Any]
    training: dict[str, Any]
    output: dict[str, Any]
    source_path: str | None = None

    def to_dict(self) -> dict[str, Any]:
        data = {
            "experiment_id": self.experiment_id,
            "dataset": self.dataset,
            "split": self.split,
            "preprocessing": self.preprocessing,
            "model": self.model,
            "training": self.training,
            "output": self.output,
        }
        if self.source_path:
            data["config_source"] = self.source_path
        return data


def _require_sections(data: dict[str, Any]) -> None:
    required = ("experiment_id", "dataset", "split", "preprocessing", "model", "training", "output")
    missing = [key for key in required if key not in data]
    if missing:
        raise ValueError(f"experiment config missing required keys: {', '.join(missing)}")


def load_config(path: str | Path) -> ExperimentConfig:
    source = Path(path)
    data: dict[str, Any] = json.loads(source.read_text(encoding="utf-8"))
    _require_sections(data)

    split = data["split"]
    total = sum(float(split[key]) for key in ("train", "val", "test"))
    if abs(total - 1.0) > 1e-6:
        raise ValueError(f"split ratios must sum to 1.0, got {total}")

    if not str(data["dataset"].get("source", "")).strip():
        raise ValueError("dataset.source must document the origin and licence")

    return ExperimentConfig(
        experiment_id=str(data["experiment_id"]),
        dataset=dict(data["dataset"]),
        split=dict(split),
        preprocessing=dict(data["preprocessing"]),
        model=dict(data["model"]),
        training=dict(data["training"]),
        output=dict(data["output"]),
        source_path=str(source),
    )
