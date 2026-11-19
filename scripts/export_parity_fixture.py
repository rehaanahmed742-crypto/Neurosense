"""Create the shared cross-language parity fixture.

The weights here are FIXED BY HAND for numerical testing. This is NOT a trained
model and must never be presented as one. Metrics are intentionally null.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_nn import Dense, Sequential, to_json  # noqa: E402

FIXTURES = ROOT / "tests" / "fixtures"

HIDDEN_W = [
    [0.15, -0.40, 0.55, -0.10],
    [-0.25, 0.70, 0.10, 0.45],
    [0.35, 0.05, -0.65, 0.20],
]
HIDDEN_B = [0.05, -0.02, 0.10, 0.00]
OUTPUT_W = [
    [0.60, -0.20],
    [-0.30, 0.45],
    [0.25, 0.35],
    [0.10, -0.55],
]
OUTPUT_B = [0.02, -0.01]
INPUTS = [
    [0.20, -0.50, 0.80],
    [-0.75, 0.10, 0.35],
    [0.90, 0.60, -0.15],
]


def build() -> Sequential:
    model = Sequential(
        name="parity-fixture",
        input_size=3,
        input_name="landmarks",
        model_version="parity-fixture-0001",
    )
    hidden = Dense(4, activation="relu")
    hidden.weights = [list(row) for row in HIDDEN_W]
    hidden.biases = list(HIDDEN_B)
    output = Dense(2, activation="softmax")
    output.weights = [list(row) for row in OUTPUT_W]
    output.biases = list(OUTPUT_B)
    model.add(hidden).add(output)
    model.compile(
        loss="cross_entropy",
        optimizer="sgd",
        learning_rate=0.01,
        output_activation="softmax",
        labels=["class_a", "class_b"],
        normalization={"mean": [0.0, 0.0, 0.0], "std": [1.0, 1.0, 1.0]},
    )
    model.metrics = {
        "note": "Fixed-weight fixture for parity testing. NOT a trained model.",
        "accuracy": None,
    }
    return model


def main() -> None:
    FIXTURES.mkdir(parents=True, exist_ok=True)
    model = build()
    to_json(model, FIXTURES / "model_parity.json")
    (FIXTURES / "inputs_parity.json").write_text(
        json.dumps({"inputs": INPUTS}, indent=2) + "\n", encoding="utf-8"
    )
    predictions = model.predict(INPUTS)
    (FIXTURES / "expected_parity.json").write_text(
        json.dumps({"predictions": predictions}, indent=2) + "\n", encoding="utf-8"
    )
    print(f"Wrote parity fixture to {FIXTURES}")
    for row in predictions:
        print("  " + "  ".join(f"{value:.8f}" for value in row))


if __name__ == "__main__":
    main()
