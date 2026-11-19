"""Reproducible gesture-model training pipeline for NeuroSense X.

No dataset is bundled. Experiments report clearly when data is unavailable,
and synthetic data used in tests is never treated as research evidence.
"""

from .config import ExperimentConfig, load_config
from .hagrid import PreparationStats, prepare_hagrid_jsonl
from .dataset import DatasetValidationError, Sample, load_dataset
from .splitting import SplitResult, signer_aware_split

__all__ = [
    "ExperimentConfig",
    "load_config",
    "Sample",
    "DatasetValidationError",
    "load_dataset",
    "SplitResult",
    "signer_aware_split",
    "PreparationStats",
    "prepare_hagrid_jsonl",
]
