"""Export a trained model to the shared versioned JSON format.

Unknown top-level keys are ignored by the C++ and JS loaders, so metadata can
travel with the model without breaking cross-language compatibility.
"""

from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from neurosense_nn import Sequential

from .config import ExperimentConfig


def build_metadata(
    config: ExperimentConfig,
    test_metrics: dict[str, Any],
    *,
    data_is_synthetic: bool,
) -> dict[str, Any]:
    return {
        "experiment_id": config.experiment_id,
        "model_version": config.model.get("model_version", f"{config.experiment_id}-v1"),
        "dataset_source": config.dataset["source"],
        "dataset_format": config.dataset.get("format", "csv"),
        "data_is_synthetic": data_is_synthetic,
        "seed": int(config.training.get("seed", 0)),
        "split": dict(config.split),
        "configuration": config.to_dict(),
        "trained_at": datetime.now(timezone.utc).isoformat(),
        "metrics_source": "held-out, signer-independent test split",
        "metrics": {
            "accuracy": test_metrics["accuracy"],
            "macro_f1": test_metrics["macro_f1"],
        },
    }


def export_model(
    model: Sequential, path: str | Path, metadata: dict[str, Any]
) -> dict[str, Any]:
    manifest = model.to_dict()
    manifest["metadata"] = metadata
    destination = Path(path)
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    return manifest
