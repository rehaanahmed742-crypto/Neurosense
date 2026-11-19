"""TDD cycle 2: preprocessing, training, evaluation, export, pipeline.

All datasets created here are SYNTHETIC TEST FIXTURES. No accuracy from this
file may be reported as a research result.
"""

from __future__ import annotations

import csv
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_nn import from_json  # noqa: E402
from neurosense_train.config import load_config  # noqa: E402
from neurosense_train.dataset import Sample  # noqa: E402
from neurosense_train.pipeline import ExperimentResult, run_experiment  # noqa: E402
from neurosense_train.preprocessing import (  # noqa: E402
    apply_normalization,
    encode_labels,
    fit_normalization,
)


def write_synthetic_csv(path: Path) -> None:
    """Five signers, two classes, cleanly separable features — test data only."""
    with path.open("w", newline="", encoding="utf-8") as stream:
        writer = csv.writer(stream)
        writer.writerow(["signer_id", "label", "f0", "f1", "f2", "f3"])
        for signer in range(5):
            for label_index in range(2):
                for repeat in range(2):
                    base = 0.05 * label_index + 0.01 * signer + 0.001 * repeat
                    writer.writerow([f"s{signer}", f"class_{label_index}"] + [base] * 4)


def make_config(dataset_path: Path, model_path: Path, report_path: Path) -> dict:
    return {
        "experiment_id": "synthetic-pipeline-test",
        "dataset": {
            "format": "csv",
            "path": str(dataset_path),
            "source": "SYNTHETIC TEST FIXTURE — not research data",
            "signer_column": "signer_id",
            "label_column": "label",
            "feature_prefix": "f",
        },
        "split": {"train": 0.6, "val": 0.2, "test": 0.2, "seed": 11},
        "preprocessing": {"normalization": "standard"},
        "model": {"hidden_units": [8], "activation": "relu"},
        "training": {
            "epochs": 25,
            "batch_size": 4,
            "learning_rate": 0.05,
            "optimizer": "adam",
            "seed": 11,
            "early_stopping_patience": 5,
        },
        "output": {"model_path": str(model_path), "report_path": str(report_path)},
    }


class PreprocessingTest(unittest.TestCase):
    def test_normalization_is_fit_on_train_only(self) -> None:
        train = [Sample([0.0, 0.0], "a", "s1"), Sample([2.0, 4.0], "b", "s2")]
        stats = fit_normalization(train)
        self.assertEqual(stats["mean"], [1.0, 2.0])
        self.assertEqual(stats["std"], [1.0, 2.0])
        applied = apply_normalization([Sample([1.0, 2.0], "a", "s9")], stats)
        self.assertEqual(applied[0].features, [0.0, 0.0])

    def test_zero_variance_feature_does_not_divide_by_zero(self) -> None:
        stats = fit_normalization([Sample([3.0], "a", "s1"), Sample([3.0], "a", "s2")])
        self.assertEqual(stats["std"], [1.0])

    def test_labels_are_encoded_deterministically(self) -> None:
        samples = [Sample([0.0], "z", "s1"), Sample([0.0], "a", "s2")]
        indices, labels = encode_labels(samples)
        self.assertEqual(labels, ["a", "z"])
        self.assertEqual(indices, [1, 0])


class PipelineTest(unittest.TestCase):
    def test_missing_dataset_reports_clearly_without_a_model(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            config_path = root / "config.json"
            config_data = make_config(
                root / "does-not-exist.csv", root / "model.json", root / "report.json"
            )
            config_path.write_text(json.dumps(config_data), encoding="utf-8")
            result = run_experiment(load_config(config_path), root)
        self.assertIsInstance(result, ExperimentResult)
        self.assertEqual(result.status, "no_dataset")
        self.assertIn("No dataset available", result.message)
        self.assertIsNone(result.model)
        self.assertFalse((root / "model.json").exists())

    def test_end_to_end_export_has_metadata_and_is_loadable(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            dataset = root / "samples.csv"
            write_synthetic_csv(dataset)
            model_path = root / "manifests" / "gesture.json"
            report_path = root / "reports" / "gesture.json"
            config_path = root / "config.json"
            config_data = make_config(dataset, model_path, report_path)
            config_path.write_text(json.dumps(config_data), encoding="utf-8")

            result = run_experiment(load_config(config_path), root)

            self.assertEqual(result.status, "ok", result.message)
            manifest = json.loads(model_path.read_text(encoding="utf-8"))
            self.assertEqual(manifest["format_version"], 1)
            self.assertEqual(manifest["input"]["size"], 4)
            self.assertEqual(manifest["output"]["labels"], ["class_0", "class_1"])
            metadata = manifest["metadata"]
            self.assertIn("SYNTHETIC TEST FIXTURE", metadata["dataset_source"])
            self.assertEqual(metadata["seed"], 11)
            self.assertEqual(metadata["experiment_id"], "synthetic-pipeline-test")
            self.assertTrue(metadata["trained_at"])
            self.assertNotEqual(metadata["metrics"]["accuracy"], "fabricated")

            loaded = from_json(model_path)
            self.assertEqual(len(loaded.layers), 2)

            report = json.loads(report_path.read_text(encoding="utf-8"))
            self.assertIn("accuracy", report["test"])
            self.assertIn("macro_f1", report["test"])
            self.assertEqual(len(report["test"]["confusion_matrix"]), 2)
            self.assertEqual(len(report["history"]["train_loss"]), len(report["history"]["val_loss"]))
            self.assertLess(report["history"]["train_loss"][-1], report["history"]["train_loss"][0])
            self.assertTrue(report["data_is_synthetic"])

    def test_cross_language_verification_uses_the_exported_model(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            dataset = root / "samples.csv"
            write_synthetic_csv(dataset)
            model_path = root / "model.json"
            report_path = root / "report.json"
            config_path = root / "config.json"
            config_path.write_text(
                json.dumps(make_config(dataset, model_path, report_path)), encoding="utf-8"
            )
            result = run_experiment(load_config(config_path), root)
            self.assertEqual(result.status, "ok", result.message)

            script = ROOT / "scripts" / "verify_exported_model.py"
            command = [sys.executable, str(script), str(model_path)]
            completed = subprocess.run(command, capture_output=True, text=True, check=False)

            # The C++ binary must be built and Node must be present for full parity.
            cpp_binary = ROOT / "engines" / "cpp" / "build" / "infer"
            if not cpp_binary.exists() or shutil.which("node") is None:
                self.assertEqual(completed.returncode, 2, completed.stderr)
                self.assertIn("not available", completed.stderr)
            else:
                self.assertEqual(completed.returncode, 0, completed.stdout + completed.stderr)
                self.assertIn("parity OK", completed.stdout)


if __name__ == "__main__":
    unittest.main()
