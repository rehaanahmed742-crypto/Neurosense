"""NeuroSense X reference neural-network engine (pure Python, no required deps)."""

from .activations import SUPPORTED as ACTIVATIONS
from .layers import Dense
from .losses import SUPPORTED as LOSSES
from .metrics import classification_report, confusion_matrix, precision_recall_f1
from .model import FORMAT_VERSION, Sequential
from .optimizers import Adam, Momentum, SGD
from .serialization import from_dict, from_json, to_dict, to_json

__version__ = "0.1.0"

__all__ = [
    "ACTIVATIONS",
    "LOSSES",
    "FORMAT_VERSION",
    "Dense",
    "Sequential",
    "SGD",
    "Momentum",
    "Adam",
    "classification_report",
    "confusion_matrix",
    "precision_recall_f1",
    "to_dict",
    "from_dict",
    "to_json",
    "from_json",
]
