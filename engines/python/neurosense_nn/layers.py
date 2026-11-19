"""Dense (fully connected) layer."""

from __future__ import annotations

import math
import random
from typing import Any, Sequence

from . import activations
from .linalg import Matrix, add, matmul, shape


class Dense:
    """A single fully connected layer with a deterministic Xavier init."""

    def __init__(
        self,
        units: int,
        activation: str = "relu",
        input_size: int | None = None,
        seed: int = 0,
    ) -> None:
        if units <= 0:
            raise ValueError("units must be positive")
        if activation not in activations.SUPPORTED:
            raise ValueError(f"unsupported activation: {activation}")
        self.units = units
        self.activation = activation
        self.weights: Matrix = []
        self.biases: list[float] = [0.0] * units
        self.optimizer_state: dict[str, Any] = {}
        if input_size is not None:
            self.initialize(input_size, seed)

    def initialize(self, input_size: int, seed: int = 0) -> None:
        """Glorot uniform initialization. Deterministic given the seed."""
        rng = random.Random(seed)
        limit = math.sqrt(6.0 / (input_size + self.units))
        self.weights = [
            [rng.uniform(-limit, limit) for _ in range(self.units)]
            for _ in range(input_size)
        ]
        self.biases = [0.0] * self.units

    @property
    def input_size(self) -> int:
        return len(self.weights)

    def forward(self, x: Sequence[Sequence[float]]) -> tuple[Matrix, Matrix]:
        if not self.weights:
            raise RuntimeError("layer is not initialized")
        if shape(x)[1] != self.input_size:
            raise ValueError(f"expected {self.input_size} inputs, got {shape(x)[1]}")
        rows = shape(x)[0]
        z = matmul(x, self.weights)
        z = add(z, [list(self.biases) for _ in range(rows)])
        a = activations.apply(self.activation, z)
        return z, a

    def to_dict(self) -> dict[str, Any]:
        return {
            "type": "dense",
            "units": self.units,
            "activation": self.activation,
            "weights": [list(row) for row in self.weights],
            "biases": list(self.biases),
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> "Dense":
        layer = cls(
            units=int(data["units"]),
            activation=data["activation"],
            input_size=len(data["weights"]),
        )
        layer.weights = [list(map(float, row)) for row in data["weights"]]
        layer.biases = [float(value) for value in data["biases"]]
        return layer
