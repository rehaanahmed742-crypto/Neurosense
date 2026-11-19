"""TDD cycle 1: configuration, dataset validation, signer-independent splits.

Synthetic data in this file is TEST DATA ONLY. It is not a dataset and no
result produced from it may be reported as research evidence.
"""

from __future__ import annotations

import csv
import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_train.config import ExperimentConfig, load_config  # noqa: E402
from neurosense_train.dataset import DatasetValidationError, Sample, load_dataset  # noqa: E402
from neurosense_train.splitting import signer_aware_split  # noqa: E402


def config_dict(dataset_path: str) -> dict:
    return {
        "experiment_id": "synthetic-test",
        "dataset": {
            "format": "csv",
            "path": dataset_path,
            "source": "SYNTHETIC TEST FIXTURE — not research data",
            "signer_column": "signer_id",
            "label_column": "label",
            "feature_prefix": "f",
        },
        "split": {"train": 0.7, "val": 0.15, "test": 0.15, "seed": 42},
        "preprocessing": {"normalization": "standard"},
        "model": {"hidden_units": [8], "activation": "relu"},
        "training": {
            "epochs": 5,
            "batch_size": 8,
            "learning_rate": 0.01,
            "optimizer": "adam",
            "seed": 42,
            "early_stopping_patience": 2,
        },
        "output": {"model_path": "models/manifests/test.json", "report_path": "research/evaluation/test.json"},
    }


class ConfigTest(unittest.TestCase):
    def test_load_config_reads_json(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "config.json"
            path.write_text(json.dumps(config_dict("data.csv")), encoding="utf-8")
            config = load_config(path)
        self.assertIsInstance(config, ExperimentConfig)
        self.assertEqual(config.experiment_id, "synthetic-test")
        self.assertEqual(config.split["seed"], 42)

    def test_split_ratios_must_sum_to_one(self) -> None:
        data = config_dict("data.csv")
        data["split"] = {"train": 0.7, "val": 0.2, "test": 0.2, "seed": 42}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "config.json"
            path.write_text(json.dumps(data), encoding="utf-8")
            with self.assertRaises(ValueError):
                load_config(path)


class DatasetTest(unittest.TestCase):
    def _write_csv(self, directory: str, rows: list[dict]) -> Path:
        path = Path(directory) / "samples.csv"
        with path.open("w", newline="", encoding="utf-8") as stream:
            writer = csv.DictWriter(stream, fieldnames=["signer_id", "label", "f0", "f1"])
            writer.writeheader()
            writer.writerows(rows)
        return path

    def test_loads_csv_with_labels_and_signers(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = self._write_csv(
                directory,
                [
                    {"signer_id": "s1", "label": "hello", "f0": "0.1", "f1": "0.2"},
                    {"signer_id": "s2", "label": "thanks", "f0": "0.3", "f1": "0.4"},
                ],
            )
            data = config_dict(str(path))
            samples = load_dataset(data["dataset"])
        self.assertEqual(len(samples), 2)
        self.assertEqual(samples[0].label, "hello")
        self.assertEqual(samples[1].features, [0.3, 0.4])
        self.assertEqual(samples[0].signer_id, "s1")

    def test_rejects_inconsistent_feature_lengths(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "samples.csv"
            path.write_text(
                "signer_id,label,f0,f1\ns1,hello,0.1\ns2,thanks,0.3,0.4\n",
                encoding="utf-8",
            )
            with self.assertRaises(DatasetValidationError):
                load_dataset(config_dict(str(path))["dataset"])

    def test_rejects_non_finite_feature_values(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "samples.csv"
            path.write_text(
                "signer_id,label,f0,f1\ns1,hello,nan,0.2\ns2,thanks,0.3,0.4\n",
                encoding="utf-8",
            )
            with self.assertRaises(DatasetValidationError):
                load_dataset(config_dict(str(path))["dataset"])

    def test_missing_signer_id_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "samples.csv"
            path.write_text(
                "signer_id,label,f0,f1\n,hello,0.1,0.2\ns2,thanks,0.3,0.4\n",
                encoding="utf-8",
            )
            with self.assertRaises(DatasetValidationError):
                load_dataset(config_dict(str(path))["dataset"])


class SignerSplitTest(unittest.TestCase):
    @staticmethod
    def _samples() -> list[Sample]:
        # Five signers, two samples each — no signer may cross a split.
        return [
            Sample(features=[float(i), 0.0], label=f"label{i % 2}", signer_id=f"s{i // 2}")
            for i in range(10)
        ]

    def test_no_signer_appears_in_two_splits(self) -> None:
        split = signer_aware_split(self._samples(), 0.6, 0.2, 0.2, seed=7)
        train, val, test = (set(s.signer_id for s in part) for part in (split.train, split.val, split.test))
        self.assertFalse(train & val)
        self.assertFalse(train & test)
        self.assertFalse(val & test)
        self.assertEqual(train | val | test, {f"s{i}" for i in range(5)})

    def test_split_is_reproducible(self) -> None:
        first = signer_aware_split(self._samples(), 0.6, 0.2, 0.2, seed=7)
        second = signer_aware_split(self._samples(), 0.6, 0.2, 0.2, seed=7)
        key = lambda split: [s.signer_id for s in split.train + split.val + split.test]
        self.assertEqual(key(first), key(second))

    def test_too_few_signers_is_rejected(self) -> None:
        samples = [Sample([0.0], "a", "only-signer")]
        with self.assertRaises(ValueError):
            signer_aware_split(samples, 0.7, 0.15, 0.15, seed=1)


if __name__ == "__main__":
    unittest.main()
