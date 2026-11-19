"""Preprocessing fitted on training data only, to prevent leakage."""

from __future__ import annotations

import math
from typing import Sequence

from .dataset import Sample


def fit_normalization(samples: Sequence[Sample]) -> dict[str, list[float]]:
    """Population mean and standard deviation computed from training samples."""
    if not samples:
        raise ValueError("cannot fit normalization on an empty dataset")
    width = len(samples[0].features)
    mean = [
        sum(sample.features[j] for sample in samples) / len(samples) for j in range(width)
    ]
    std = [
        math.sqrt(
            sum((sample.features[j] - mean[j]) ** 2 for sample in samples) / len(samples)
        )
        or 1.0
        for j in range(width)
    ]
    return {"mean": mean, "std": std}


def apply_normalization(
    samples: Sequence[Sample], stats: dict[str, list[float]]
) -> list[Sample]:
    mean, std = stats["mean"], stats["std"]
    return [
        Sample(
            features=[(value - mean[j]) / std[j] for j, value in enumerate(sample.features)],
            label=sample.label,
            signer_id=sample.signer_id,
        )
        for sample in samples
    ]


def encode_labels(samples: Sequence[Sample]) -> tuple[list[int], list[str]]:
    labels = sorted({sample.label for sample in samples})
    lookup = {label: index for index, label in enumerate(labels)}
    return [lookup[sample.label] for sample in samples], labels
