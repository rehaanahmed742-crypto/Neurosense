"""Dataset loading and validation for documented, locally supplied datasets.

Supported formats (see datasets/documentation/DATASET_FORMAT.md):
  csv   — columns: signer_id, label, f0..fN
  jsonl — one object per line: {signer_id, label, landmarks: [...]}

Nothing is downloaded. The documented source and licence live in the config.
"""

from __future__ import annotations

import csv
import json
import math
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any


class DatasetValidationError(ValueError):
    """Raised when a supplied dataset is missing, malformed or inconsistent."""


@dataclass(frozen=True)
class Sample:
    features: list[float]
    label: str
    signer_id: str


def _validate_samples(samples: list[Sample]) -> list[Sample]:
    if not samples:
        raise DatasetValidationError("dataset is empty")
    expected = len(samples[0].features)
    if expected == 0:
        raise DatasetValidationError("samples have no features")
    for index, sample in enumerate(samples):
        where = f"row {index}"
        if not sample.signer_id.strip():
            raise DatasetValidationError(f"{where}: missing signer_id")
        if not sample.label.strip():
            raise DatasetValidationError(f"{where}: missing label")
        if len(sample.features) != expected:
            raise DatasetValidationError(
                f"{where}: expected {expected} features, got {len(sample.features)}"
            )
        for value in sample.features:
            if not math.isfinite(value):
                raise DatasetValidationError(f"{where}: non-finite feature value")
    return samples


def _load_csv(path: Path, config: dict[str, Any]) -> list[Sample]:
    signer_key = config.get("signer_column", "signer_id")
    label_key = config.get("label_column", "label")
    prefix = config.get("feature_prefix", "f")
    pattern = re.compile(rf"^{re.escape(prefix)}\d+$")

    with path.open(newline="", encoding="utf-8") as stream:
        reader = csv.DictReader(stream)
        if not reader.fieldnames:
            raise DatasetValidationError("csv has no header row")
        feature_keys = sorted(
            (key for key in reader.fieldnames if pattern.match(key)),
            key=lambda key: int(key[len(prefix) :]),
        )
        if not feature_keys:
            raise DatasetValidationError(f"no columns match feature prefix '{prefix}'")
        for key in (signer_key, label_key):
            if key not in reader.fieldnames:
                raise DatasetValidationError(f"missing required column '{key}'")

        samples: list[Sample] = []
        for row in reader:
            try:
                features = [float(row[key]) for key in feature_keys]
            except (TypeError, ValueError) as error:
                raise DatasetValidationError(f"invalid numeric value: {error}") from error
            samples.append(
                Sample(
                    features=features,
                    label=(row.get(label_key) or "").strip(),
                    signer_id=(row.get(signer_key) or "").strip(),
                )
            )
    return _validate_samples(samples)


def _load_jsonl(path: Path, config: dict[str, Any]) -> list[Sample]:
    samples: list[Sample] = []
    with path.open(encoding="utf-8") as stream:
        for line_number, line in enumerate(stream, start=1):
            if not line.strip():
                continue
            try:
                item: dict[str, Any] = json.loads(line)
            except json.JSONDecodeError as error:
                raise DatasetValidationError(f"line {line_number}: invalid JSON: {error}") from error
            raw_features = item.get(config.get("features_key", "landmarks"))
            if not isinstance(raw_features, list):
                raise DatasetValidationError(f"line {line_number}: landmarks must be a list")
            try:
                features = [float(value) for value in raw_features]
            except (TypeError, ValueError) as error:
                raise DatasetValidationError(f"line {line_number}: invalid feature: {error}") from error
            samples.append(
                Sample(
                    features=features,
                    label=str(item.get(config.get("label_column", "label"), "")).strip(),
                    signer_id=str(item.get(config.get("signer_column", "signer_id"), "")).strip(),
                )
            )
    return _validate_samples(samples)


def load_dataset(config: dict[str, Any]) -> list[Sample]:
    path = Path(config["path"])
    if not path.is_file():
        raise DatasetValidationError(f"dataset file not found: {path}")
    file_format = config.get("format", "csv").lower()
    if file_format == "csv":
        return _load_csv(path, config)
    if file_format == "jsonl":
        return _load_jsonl(path, config)
    raise DatasetValidationError(f"unsupported dataset format: {file_format}")
