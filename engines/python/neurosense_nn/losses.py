"""Loss functions and the gradient of the loss with respect to outputs."""

from __future__ import annotations

import math
from typing import Sequence

from .linalg import Matrix, shape

SUPPORTED = ("mse", "cross_entropy", "binary_cross_entropy")


def mse(y_pred: Sequence[Sequence[float]], y_true: Sequence[Sequence[float]]) -> float:
    rows, cols = shape(y_pred)
    if shape(y_true) != (rows, cols):
        raise ValueError("mse shape mismatch")
    total = sum((y_pred[i][j] - y_true[i][j]) ** 2 for i in range(rows) for j in range(cols))
    return total / (rows * cols)


def mse_backward(
    y_pred: Sequence[Sequence[float]], y_true: Sequence[Sequence[float]]
) -> Matrix:
    rows, cols = shape(y_pred)
    return [
        [2.0 * (y_pred[i][j] - y_true[i][j]) / (rows * cols) for j in range(cols)]
        for i in range(rows)
    ]


def cross_entropy(
    y_pred: Sequence[Sequence[float]], y_true: Sequence[Sequence[float]]
) -> float:
    rows, cols = shape(y_pred)
    if shape(y_true) != (rows, cols):
        raise ValueError("cross_entropy shape mismatch")
    total = 0.0
    for i in range(rows):
        for j in range(cols):
            p = min(max(y_pred[i][j], 1e-12), 1.0 - 1e-12)
            total -= y_true[i][j] * math.log(p)
    return total / rows


def binary_cross_entropy(
    y_pred: Sequence[Sequence[float]], y_true: Sequence[Sequence[float]]
) -> float:
    rows, cols = shape(y_pred)
    total = 0.0
    for i in range(rows):
        for j in range(cols):
            p = min(max(y_pred[i][j], 1e-12), 1.0 - 1e-12)
            total -= y_true[i][j] * math.log(p) + (1.0 - y_true[i][j]) * math.log(1.0 - p)
    return total / rows


def softmax_cross_entropy_backward(
    probabilities: Sequence[Sequence[float]], y_true: Sequence[Sequence[float]]
) -> Matrix:
    """Combined softmax + cross-entropy derivative w.r.t. pre-activation z."""
    rows, cols = shape(probabilities)
    if shape(y_true) != (rows, cols):
        raise ValueError("softmax_cross_entropy_backward shape mismatch")
    return [
        [(probabilities[i][j] - y_true[i][j]) / rows for j in range(cols)]
        for i in range(rows)
    ]


def backward(name: str, y_pred: Sequence[Sequence[float]], y_true: Sequence[Sequence[float]]) -> Matrix:
    if name == "mse":
        return mse_backward(y_pred, y_true)
    if name in ("cross_entropy", "binary_cross_entropy"):
        # For softmax output the combined backward is used by the model.
        return softmax_cross_entropy_backward(y_pred, y_true)
    raise ValueError(f"unsupported loss: {name}")


def value(name: str, y_pred: Sequence[Sequence[float]], y_true: Sequence[Sequence[float]]) -> float:
    if name == "mse":
        return mse(y_pred, y_true)
    if name == "cross_entropy":
        return cross_entropy(y_pred, y_true)
    if name == "binary_cross_entropy":
        return binary_cross_entropy(y_pred, y_true)
    raise ValueError(f"unsupported loss: {name}")
