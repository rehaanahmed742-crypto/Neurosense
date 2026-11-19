"""Signer-independent (grouped) train/validation/test splitting.

Every sample from one signer stays in one split. This prevents the most common
form of leakage in gesture research: learning a person's hand instead of the
gesture. The test set is only used once, after model selection.
"""

from __future__ import annotations

import random
from collections import defaultdict
from dataclasses import dataclass
from typing import Sequence

from .dataset import Sample


@dataclass(frozen=True)
class SplitResult:
    train: list[Sample]
    val: list[Sample]
    test: list[Sample]


def signer_aware_split(
    samples: Sequence[Sample],
    train_fraction: float,
    val_fraction: float,
    test_fraction: float,
    seed: int,
) -> SplitResult:
    groups: dict[str, list[Sample]] = defaultdict(list)
    for sample in samples:
        groups[sample.signer_id].append(sample)

    signers = sorted(groups)
    if len(signers) < 3:
        raise ValueError(
            f"need at least 3 distinct signers for an independent split, got {len(signers)}"
        )

    n = len(signers)
    n_train = min(n - 2, max(1, round(n * train_fraction)))
    n_val = min(n - n_train - 1, max(1, round(n * val_fraction)))
    n_test = n - n_train - n_val

    random.Random(seed).shuffle(signers)
    train_signers = set(signers[:n_train])
    val_signers = set(signers[n_train : n_train + n_val])
    test_signers = set(signers[n_train + n_val :])

    return SplitResult(
        train=[sample for sample in samples if sample.signer_id in train_signers],
        val=[sample for sample in samples if sample.signer_id in val_signers],
        test=[sample for sample in samples if sample.signer_id in test_signers],
    )
