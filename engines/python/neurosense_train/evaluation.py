"""Evaluation against a held-out split, using only real predictions."""

from __future__ import annotations

from typing import Sequence

from neurosense_nn import Sequential

from .dataset import Sample


def evaluate_model(
    model: Sequential, samples: Sequence[Sample], labels: Sequence[str]
) -> dict:
    index_by_label = {label: index for index, label in enumerate(labels)}
    true_indices = [index_by_label[sample.label] for sample in samples]
    return model.evaluate([list(sample.features) for sample in samples], true_indices)
