"""Gradient-descent optimizers.

Each optimizer updates a Dense layer's weights and biases in place.
"""

from __future__ import annotations

import math
from typing import Any

from .linalg import Matrix


class Optimizer:
    name = "sgd"

    def __init__(self, learning_rate: float = 0.01) -> None:
        self.learning_rate = learning_rate

    def apply(self, layer: Any, d_w: Matrix, d_b: list[float]) -> None:
        raise NotImplementedError

    def state_for(self, layer: Any) -> dict[str, Any]:
        """Return a fresh mutable state object for a layer."""
        return {}


class SGD(Optimizer):
    name = "sgd"

    def apply(self, layer: Any, d_w: Matrix, d_b: list[float]) -> None:
        lr = self.learning_rate
        layer.weights = [
            [layer.weights[i][j] - lr * d_w[i][j] for j in range(len(layer.weights[i]))]
            for i in range(len(layer.weights))
        ]
        layer.biases = [layer.biases[j] - lr * d_b[j] for j in range(len(layer.biases))]


class Momentum(Optimizer):
    name = "momentum"

    def __init__(self, learning_rate: float = 0.01, momentum: float = 0.9) -> None:
        super().__init__(learning_rate)
        self.momentum = momentum

    def state_for(self, layer: Any) -> dict[str, Any]:
        return {
            "velocity_w": [[0.0 for _ in row] for row in layer.weights],
            "velocity_b": [0.0 for _ in layer.biases],
        }

    def apply(self, layer: Any, d_w: Matrix, d_b: list[float]) -> None:
        state = layer.optimizer_state
        beta = self.momentum
        lr = self.learning_rate
        for i in range(len(layer.weights)):
            for j in range(len(layer.weights[i])):
                state["velocity_w"][i][j] = beta * state["velocity_w"][i][j] + d_w[i][j]
                layer.weights[i][j] -= lr * state["velocity_w"][i][j]
        for j in range(len(layer.biases)):
            state["velocity_b"][j] = beta * state["velocity_b"][j] + d_b[j]
            layer.biases[j] -= lr * state["velocity_b"][j]


class Adam(Optimizer):
    name = "adam"

    def __init__(
        self, learning_rate: float = 0.001, beta1: float = 0.9, beta2: float = 0.999, epsilon: float = 1e-8
    ) -> None:
        super().__init__(learning_rate)
        self.beta1 = beta1
        self.beta2 = beta2
        self.epsilon = epsilon
        self.t = 0

    def state_for(self, layer: Any) -> dict[str, Any]:
        return {
            "m_w": [[0.0 for _ in row] for row in layer.weights],
            "v_w": [[0.0 for _ in row] for row in layer.weights],
            "m_b": [0.0 for _ in layer.biases],
            "v_b": [0.0 for _ in layer.biases],
        }

    def apply(self, layer: Any, d_w: Matrix, d_b: list[float]) -> None:
        self.t += 1
        state = layer.optimizer_state
        b1, b2, eps = self.beta1, self.beta2, self.epsilon
        bc1 = 1.0 - b1 ** self.t
        bc2 = 1.0 - b2 ** self.t
        lr = self.learning_rate
        for i in range(len(layer.weights)):
            for j in range(len(layer.weights[i])):
                g = d_w[i][j]
                state["m_w"][i][j] = b1 * state["m_w"][i][j] + (1 - b1) * g
                state["v_w"][i][j] = b2 * state["v_w"][i][j] + (1 - b2) * g * g
                m_hat = state["m_w"][i][j] / bc1
                v_hat = state["v_w"][i][j] / bc2
                layer.weights[i][j] -= lr * m_hat / (math.sqrt(v_hat) + eps)
        for j in range(len(layer.biases)):
            g = d_b[j]
            state["m_b"][j] = b1 * state["m_b"][j] + (1 - b1) * g
            state["v_b"][j] = b2 * state["v_b"][j] + (1 - b2) * g * g
            m_hat = state["m_b"][j] / bc1
            v_hat = state["v_b"][j] / bc2
            layer.biases[j] -= lr * m_hat / (math.sqrt(v_hat) + eps)


REGISTRY = {"sgd": SGD, "momentum": Momentum, "adam": Adam}


def build(name: str, learning_rate: float, **kwargs: float) -> Optimizer:
    if name not in REGISTRY:
        raise ValueError(f"unsupported optimizer: {name}")
    return REGISTRY[name](learning_rate=learning_rate, **kwargs)
