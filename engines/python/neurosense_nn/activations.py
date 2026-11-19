"""Activation functions and their derivatives."""

from __future__ import annotations

import math
from typing import Sequence

from .linalg import Matrix, map_matrix

SUPPORTED = ("relu", "sigmoid", "tanh", "linear", "softmax")


def relu(z: float) -> float:
    return z if z > 0.0 else 0.0


def relu_derivative(z: float) -> float:
    return 1.0 if z > 0.0 else 0.0


def sigmoid(z: float) -> float:
    if z >= 0.0:
        return 1.0 / (1.0 + math.exp(-z))
    exp_z = math.exp(z)
    return exp_z / (1.0 + exp_z)


def sigmoid_derivative_from_output(a: float) -> float:
    return a * (1.0 - a)


def tanh_derivative_from_output(a: float) -> float:
    return 1.0 - a * a


def linear(z: float) -> float:
    return z


def linear_derivative(_z: float) -> float:
    return 1.0


def softmax(z: Sequence[Sequence[float]]) -> Matrix:
    """Row-wise, numerically stable softmax."""
    result: Matrix = []
    for row in z:
        max_value = max(row)
        exps = [math.exp(value - max_value) for value in row]
        total = sum(exps)
        result.append([value / total for value in exps])
    return result


def apply(name: str, z: Sequence[Sequence[float]]) -> Matrix:
    if name == "softmax":
        return softmax(z)
    if name not in SUPPORTED:
        raise ValueError(f"unsupported activation: {name}")
    functions = {
        "relu": relu,
        "sigmoid": sigmoid,
        "tanh": math.tanh,
        "linear": linear,
    }
    return map_matrix(functions[name], z)


def derivative(name: str, z: Sequence[Sequence[float]], a: Sequence[Sequence[float]]) -> Matrix:
    """Derivative of the activation evaluated at z (using output a where handy)."""
    if name == "softmax":
        # Handled together with cross-entropy in the loss/backward pass.
        raise ValueError("softmax derivative requires the combined loss backward")
    if name not in SUPPORTED:
        raise ValueError(f"unsupported activation: {name}")
    if name == "relu":
        return map_matrix(relu_derivative, z)
    if name == "sigmoid":
        return map_matrix(sigmoid_derivative_from_output, a)
    if name == "tanh":
        return map_matrix(tanh_derivative_from_output, a)
    return map_matrix(linear_derivative, z)
