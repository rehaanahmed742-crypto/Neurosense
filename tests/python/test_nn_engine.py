"""Unit tests for the Python reference neural-network engine."""

from __future__ import annotations

import json
import math
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_nn import (  # noqa: E402
    Dense,
    Sequential,
    classification_report,
    from_json,
    to_json,
)


def build_classifier() -> Sequential:
    model = Sequential("xor-test", input_size=2, model_version="test-0001")
    model.add(Dense(4, activation="relu"))
    model.add(Dense(2, activation="softmax"))
    model.compile(
        loss="cross_entropy",
        optimizer="adam",
        learning_rate=0.05,
        output_activation="softmax",
        labels=["zero", "one"],
    )
    return model


class ForwardPassTest(unittest.TestCase):
    def test_manual_single_neuron(self) -> None:
        model = Sequential("manual", input_size=2)
        hidden = Dense(2, activation="relu")
        hidden.weights = [[0.5, -0.5], [-0.3, 0.8]]
        hidden.biases = [0.1, -0.2]
        output = Dense(1, activation="sigmoid")
        output.weights = [[0.7], [-0.2]]
        output.biases = [0.05]
        model.add(hidden).add(output)
        model.compile(output_activation="sigmoid")
        result = model.predict([[1.0, 0.0]])[0][0]
        # z = 0.6*0.7 + 0.0*-0.2 + 0.05 = 0.47
        expected = 1.0 / (1.0 + math.exp(-0.47))
        self.assertAlmostEqual(result, expected, places=10)

    def test_softmax_outputs_sum_to_one(self) -> None:
        model = build_classifier()
        for row in model.predict([[0.1, 0.9]]):
            self.assertAlmostEqual(sum(row), 1.0, places=10)

    def test_shape_validation(self) -> None:
        model = build_classifier()
        with self.assertRaises(ValueError):
            model.predict([[1.0, 2.0, 3.0]])


class TrainingTest(unittest.TestCase):
    def test_backpropagation_reduces_loss(self) -> None:
        model = build_classifier()
        x = [[0.0, 0.0], [0.0, 1.0], [1.0, 0.0], [1.0, 1.0]]
        y = [0, 1, 1, 0]
        before = model.evaluate(x, y)["accuracy"]
        history = model.train(x, y, epochs=300, learning_rate=0.05, verbose=False)
        after = model.evaluate(x, y)["accuracy"]
        self.assertLess(history[-1], history[0], "loss did not decrease")
        self.assertGreaterEqual(after, before)
        self.assertGreater(after, 0.75, "model failed to learn the XOR pattern")

    def test_optimizer_registry(self) -> None:
        for optimizer in ("sgd", "momentum", "adam"):
            model = Sequential("opt", input_size=2)
            model.add(Dense(3, activation="relu"))
            model.add(Dense(2, activation="softmax"))
            model.compile(
                loss="cross_entropy",
                optimizer=optimizer,
                output_activation="softmax",
            )
            model.train([[0.0, 1.0]], [1], epochs=2)
            self.assertTrue(all(math.isfinite(v) for row in model.predict([[0.0, 1.0]]) for v in row))


class SerializationTest(unittest.TestCase):
    def test_save_load_roundtrip(self) -> None:
        model = build_classifier()
        expected = model.predict([[0.3, 0.7], [0.9, 0.2]])
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "model.json"
            to_json(model, path)
            loaded = from_json(path)
        actual = loaded.predict([[0.3, 0.7], [0.9, 0.2]])
        for expected_row, actual_row in zip(expected, actual):
            for a, b in zip(expected_row, actual_row):
                self.assertAlmostEqual(a, b, places=12)
        self.assertEqual(loaded.to_dict()["format_version"], 1)

    def test_rejects_wrong_format_version(self) -> None:
        data = build_classifier().to_dict()
        data["format_version"] = 99
        with self.assertRaises(ValueError):
            from_json_dict(data)


def from_json_dict(data: dict) -> Sequential:
    from neurosense_nn.model import Sequential as S

    return S.from_dict(data)


class MetricsTest(unittest.TestCase):
    def test_classification_report(self) -> None:
        report = classification_report([0, 1, 1, 0], [0, 1, 0, 0], ["a", "b"])
        self.assertAlmostEqual(report["accuracy"], 0.75)
        self.assertEqual(report["confusion_matrix"], [[2, 0], [1, 1]])
        # class 0: F1=0.8, class 1: F1=0.6667 -> macro 0.7333
        self.assertAlmostEqual(report["macro_f1"], 0.7333333333333334, places=8)


class ParityFixtureTest(unittest.TestCase):
    def test_fixture_predictions_match(self) -> None:
        fixtures = ROOT / "tests" / "fixtures"
        expected_path = fixtures / "expected_parity.json"
        if not expected_path.exists():
            self.skipTest("parity fixture not generated yet")
        model = from_json(fixtures / "model_parity.json")
        inputs = json.loads((fixtures / "inputs_parity.json").read_text())["inputs"]
        expected = json.loads(expected_path.read_text())["predictions"]
        actual = model.predict(inputs)
        for expected_row, actual_row in zip(expected, actual):
            for a, b in zip(expected_row, actual_row):
                self.assertAlmostEqual(a, b, places=10)


if __name__ == "__main__":
    unittest.main()
