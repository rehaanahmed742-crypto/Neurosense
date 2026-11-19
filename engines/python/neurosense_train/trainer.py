"""Training loop with loss tracking, early stopping and reproducible seeds."""

from __future__ import annotations

import copy
from typing import Any, Sequence

from neurosense_nn import Dense, Sequential
from neurosense_nn import losses as nn_losses

from .config import ExperimentConfig
from .dataset import Sample


def _features(samples: Sequence[Sample]) -> list[list[float]]:
    return [list(sample.features) for sample in samples]


def _targets(samples: Sequence[Sample], labels: Sequence[str], classes: int) -> list[list[float]]:
    lookup = {label: index for index, label in enumerate(labels)}
    one_hot = [[0.0] * classes for _ in samples]
    for index, sample in enumerate(samples):
        one_hot[index][lookup[sample.label]] = 1.0
    return one_hot


def _loss(model: Sequential, samples: Sequence[Sample], labels: Sequence[str]) -> float:
    targets = _targets(samples, labels, len(labels))
    return nn_losses.value(model.loss, model.predict(_features(samples)), targets)


def build_model(config: ExperimentConfig, input_size: int, labels: Sequence[str],
                normalization: dict[str, list[float]]) -> Sequential:
    model_config: dict[str, Any] = config.model
    hidden_units = list(model_config.get("hidden_units", [16]))
    activation = str(model_config.get("activation", "relu"))
    model = Sequential(
        name=config.experiment_id,
        input_size=input_size,
        input_name="landmarks",
        model_version=model_config.get("model_version", f"{config.experiment_id}-v1"),
    )
    for units in hidden_units:
        model.add(Dense(int(units), activation=activation))
    model.add(Dense(len(labels), activation="softmax"))
    training = config.training
    model.compile(
        loss="cross_entropy",
        optimizer=str(training.get("optimizer", "adam")),
        learning_rate=float(training.get("learning_rate", 0.001)),
        output_activation="softmax",
        labels=list(labels),
        normalization=normalization,
    )
    return model


def train_model(
    config: ExperimentConfig,
    train: Sequence[Sample],
    val: Sequence[Sample],
    labels: Sequence[str],
    normalization: dict[str, list[float]],
) -> tuple[Sequential, dict[str, list[float]]]:
    """Train on train split only; val split is used for early stopping."""
    if not train or not val:
        raise ValueError("train and validation splits must both be non-empty")
    seed = int(config.training.get("seed", 0))
    epochs = int(config.training.get("epochs", 50))
    patience = int(config.training.get("early_stopping_patience", 5))
    batch_size = int(config.training.get("batch_size", 16))

    model = build_model(config, len(train[0].features), labels, normalization)
    index_by_label = {label: index for index, label in enumerate(labels)}
    train_indices = [index_by_label[sample.label] for sample in train]
    history: dict[str, list[float]] = {"train_loss": [], "val_loss": []}
    history["train_loss"].append(_loss(model, train, labels))
    history["val_loss"].append(_loss(model, val, labels))

    best_val = history["val_loss"][0]
    best_weights: list[list[list[float]]] = []
    best_biases: list[list[float]] = []
    stale = 0

    for epoch in range(epochs):
        model.train(
            _features(train),
            train_indices,
            epochs=1,
            batch_size=batch_size,
            shuffle_seed=seed + epoch,
            verbose=False,
        )
        train_loss = _loss(model, train, labels)
        val_loss = _loss(model, val, labels)
        history["train_loss"].append(train_loss)
        history["val_loss"].append(val_loss)

        if val_loss < best_val - 1e-6:
            best_val = val_loss
            best_weights = copy.deepcopy([layer.weights for layer in model.layers])
            best_biases = copy.deepcopy([layer.biases for layer in model.layers])
            stale = 0
        else:
            stale += 1
            if patience > 0 and stale >= patience:
                break

    if best_weights:
        for layer, weights, biases in zip(model.layers, best_weights, best_biases):
            layer.weights = weights
            layer.biases = biases
    return model, history
