"""Sequential MLP model: forward pass, backpropagation, training and evaluation."""

from __future__ import annotations

import random
from typing import Any, Sequence

from . import activations, losses
from .linalg import Matrix, column_sum, elementwise_mul, matmul, shape, transpose
from .layers import Dense
from .optimizers import Optimizer, build as build_optimizer

FORMAT_VERSION = 1


def _one_hot(indices: Sequence[int], classes: int) -> Matrix:
    result = [[0.0] * classes for _ in indices]
    for row, index in enumerate(indices):
        result[row][index] = 1.0
    return result


class Sequential:
    def __init__(
        self,
        name: str,
        input_size: int,
        input_name: str = "input",
        model_version: str = "mlp-0001",
    ) -> None:
        self.name = name
        self.input_size = input_size
        self.input_name = input_name
        self.model_version = model_version
        self.layers: list[Dense] = []
        self.output_activation = "linear"
        self.loss = "mse"
        self.optimizer_name = "sgd"
        self.learning_rate = 0.01
        self.optimizer_kwargs: dict[str, float] = {}
        self.labels: list[str] = []
        self.normalization: dict[str, list[float]] | None = None
        self.metrics: dict[str, Any] = {}
        self._optimizer: Optimizer | None = None

    def add(self, layer: Dense) -> "Sequential":
        expected = self.layers[-1].units if self.layers else self.input_size
        if not layer.weights:
            layer.initialize(expected, seed=len(self.layers) + 1)
        elif layer.input_size != expected:
            raise ValueError(f"layer expects {layer.input_size}, previous has {expected}")
        self.layers.append(layer)
        return self

    def compile(
        self,
        loss: str = "mse",
        optimizer: str = "sgd",
        learning_rate: float = 0.01,
        output_activation: str | None = None,
        labels: Sequence[str] | None = None,
        normalization: dict[str, list[float]] | None = None,
        **optimizer_kwargs: float,
    ) -> "Sequential":
        if not self.layers:
            raise RuntimeError("add at least one layer before compile")
        if loss not in losses.SUPPORTED:
            raise ValueError(f"unsupported loss: {loss}")
        if optimizer not in ("sgd", "momentum", "adam"):
            raise ValueError(f"unsupported optimizer: {optimizer}")
        self.loss = loss
        self.optimizer_name = optimizer
        self.learning_rate = learning_rate
        self.optimizer_kwargs = optimizer_kwargs
        self.output_activation = output_activation or self.layers[-1].activation
        self.labels = list(labels) if labels else []
        self.normalization = normalization
        self._optimizer = None
        return self

    def _get_optimizer(self) -> Optimizer:
        if self._optimizer is None:
            self._optimizer = build_optimizer(
                self.optimizer_name, self.learning_rate, **self.optimizer_kwargs
            )
            for layer in self.layers:
                layer.optimizer_state = self._optimizer.state_for(layer)
        return self._optimizer

    def _prepare(self, x: Sequence[Sequence[float]]) -> Matrix:
        rows, cols = shape(x)
        if cols != self.input_size:
            raise ValueError(f"expected {self.input_size} features, got {cols}")
        if self.normalization:
            mean = self.normalization["mean"]
            std = self.normalization["std"]
            return [
                [(x[i][j] - mean[j]) / std[j] for j in range(cols)] for i in range(rows)
            ]
        return [list(row) for row in x]

    def forward(
        self, x: Sequence[Sequence[float]]
    ) -> tuple[Matrix, list[tuple[Matrix, Matrix]]]:
        activations_in = self._prepare(x)
        cache: list[tuple[Matrix, Matrix]] = []
        current = activations_in
        for layer in self.layers:
            z, a = layer.forward(current)
            cache.append((z, a))
            current = a
        return current, cache

    def predict(self, x: Sequence[Sequence[float]]) -> Matrix:
        output, _ = self.forward(x)
        return output

    def predict_labels(self, x: Sequence[Sequence[float]]) -> list[str]:
        output = self.predict(x)
        indices = [max(range(len(row)), key=row.__getitem__) for row in output]
        if not self.labels:
            return [str(index) for index in indices]
        return [self.labels[index] for index in indices]

    def backward(
        self,
        x: Sequence[Sequence[float]],
        y: Sequence[Sequence[float]],
        cache: list[tuple[Matrix, Matrix]],
        output: Matrix | None = None,
    ) -> None:
        optimizer = self._get_optimizer()
        if output is None:
            output, _ = self.forward(x)

        # Softmax + cross-entropy has a single combined derivative with respect
        # to the pre-activation values, so the loop must not apply it again.
        combined = self.output_activation == "softmax" and self.loss == "cross_entropy"
        if combined:
            d_a = losses.softmax_cross_entropy_backward(output, y)
        else:
            d_a = losses.backward(self.loss, output, y)

        prepared_input = self._prepare(x)
        for index in reversed(range(len(self.layers))):
            layer = self.layers[index]
            z, a = cache[index]
            if combined and index == len(self.layers) - 1:
                d_z = d_a
            else:
                d_z = elementwise_mul(
                    d_a, activations.derivative(layer.activation, z, a)
                )
            a_prev = prepared_input if index == 0 else cache[index - 1][1]
            old_weights = [list(row) for row in layer.weights]
            d_w = matmul(transpose(a_prev), d_z)
            d_b = column_sum(d_z)
            optimizer.apply(layer, d_w, d_b)
            # Use the weights from before the update for the upstream gradient.
            d_a = matmul(d_z, transpose(old_weights))

    def train(
        self,
        x: Sequence[Sequence[float]],
        y: Sequence[Sequence[float]] | Sequence[int],
        epochs: int = 100,
        batch_size: int | None = None,
        learning_rate: float | None = None,
        shuffle_seed: int = 0,
        verbose: bool = False,
    ) -> list[float]:
        if learning_rate is not None:
            self.learning_rate = learning_rate
            self._optimizer = None
        rows = shape(x)[0]
        targets = y if y and isinstance(y[0], (list, tuple)) else _one_hot(list(y), self.layers[-1].units)
        history: list[float] = []
        rng = random.Random(shuffle_seed)
        indices = list(range(rows))
        batch = batch_size or rows
        initial_output, _ = self.forward(x)
        history.append(losses.value(self.loss, initial_output, targets))
        for epoch in range(epochs):
            rng.shuffle(indices)
            for start in range(0, rows, batch):
                batch_indices = indices[start : start + batch]
                bx = [x[i] for i in batch_indices]
                by = [targets[i] for i in batch_indices]
                output, cache = self.forward(bx)
                self.backward(bx, by, cache, output=output)
            if verbose:
                output, _ = self.forward(x)
                loss_value = losses.value(self.loss, output, targets)
                history.append(loss_value)
                if epoch % max(1, epochs // 10) == 0:
                    print(f"epoch {epoch:4d}  loss={loss_value:.6f}")
        output, _ = self.forward(x)
        history.append(losses.value(self.loss, output, targets))
        return history

    def evaluate(
        self, x: Sequence[Sequence[float]], y: Sequence[int] | Sequence[Sequence[float]]
    ) -> dict[str, Any]:
        from .metrics import classification_report

        output = self.predict(x)
        predictions = [max(range(len(row)), key=row.__getitem__) for row in output]
        if y and isinstance(y[0], (list, tuple)):
            true_indices = [max(range(len(row)), key=row.__getitem__) for row in y]
        else:
            true_indices = [int(value) for value in y]
        return classification_report(true_indices, predictions, self.labels)

    def to_dict(self) -> dict[str, Any]:
        return {
            "format_version": FORMAT_VERSION,
            "model_version": self.model_version,
            "name": self.name,
            "architecture": "MLP",
            "input": {
                "name": self.input_name,
                "size": self.input_size,
                "normalization": self.normalization,
            },
            "layers": [layer.to_dict() for layer in self.layers],
            "output": {"activation": self.output_activation, "labels": self.labels},
            "training": {
                "loss": self.loss,
                "optimizer": self.optimizer_name,
                "learning_rate": self.learning_rate,
            },
            "metrics": self.metrics,
        }

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> "Sequential":
        if data.get("format_version") != FORMAT_VERSION:
            raise ValueError(f"unsupported format_version: {data.get('format_version')}")
        model = cls(
            name=data["name"],
            input_size=int(data["input"]["size"]),
            input_name=data["input"].get("name", "input"),
            model_version=data["model_version"],
        )
        for layer_data in data["layers"]:
            if layer_data.get("type") != "dense":
                raise ValueError(f"unsupported layer type: {layer_data.get('type')}")
            model.layers.append(Dense.from_dict(layer_data))
        output = data.get("output", {})
        model.output_activation = output.get("activation", model.layers[-1].activation)
        model.labels = list(output.get("labels", []))
        model.normalization = data["input"].get("normalization")
        training = data.get("training", {})
        model.loss = training.get("loss", "mse")
        model.optimizer_name = training.get("optimizer", "sgd")
        model.learning_rate = float(training.get("learning_rate", 0.01))
        model.metrics = dict(data.get("metrics", {}))
        return model
