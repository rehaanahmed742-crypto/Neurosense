"""Tests on artificial metadata; no sign data or model training is involved."""
import csv
import json
import subprocess
import sys
import tempfile
import unittest
from dataclasses import replace
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))
sys.path.insert(0, str(ROOT / "scripts"))

from neurosense_isl.continuous_pipeline import ContinuousSignRecord, verify_signer_independent_splits
from prepare_isl_csltr import load_verified_annotations


def record(record_id, signer_id, split, recording_id):
    return ContinuousSignRecord(
        record_id=record_id, signer_id=signer_id, split=split, english="Example",
        glosses=("EXAMPLE",), frames=(), timestamps_ms=(), recording_id=recording_id,
        signer_id_verified=True, signer_provenance="audited signer metadata",
        glosses_verified=True, gloss_provenance="human annotation",
    )


class AnnotationProvenanceTests(unittest.TestCase):
    def setUp(self):
        self.rows = [record("a", "s1", "train", "v1"),
                     record("b", "s2", "val", "v2"),
                     record("c", "s3", "test", "v3")]

    def test_verified_declared_splits_are_checked(self):
        report = verify_signer_independent_splits(self.rows)
        self.assertTrue(report["leak_free"])
        self.assertEqual(report["unverified_gloss_count"], 0)

    def test_take_names_without_provenance_do_not_prove_independence(self):
        old = [replace(r, signer_id="take_" + r.split, signer_id_verified=False,
                       signer_provenance="", recording_id="", glosses_verified=False)
               for r in self.rows]
        report = verify_signer_independent_splits(old)
        self.assertFalse(report["leak_free"])
        self.assertEqual(report["unverified_signer_count"], 3)
        self.assertEqual(report["unverified_gloss_count"], 3)

    def test_recording_view_leak_and_duplicate_ids_are_rejected(self):
        self.rows[2] = replace(self.rows[2], recording_id="v1", record_id="a")
        report = verify_signer_independent_splits(self.rows)
        self.assertFalse(report["leak_free"])
        self.assertEqual(report["recording_overlap"]["train_test"], ["v1"])
        self.assertEqual(report["duplicate_record_ids"], ["a"])

    def test_annotation_csv_requires_explicit_signer_and_gloss_sources(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "annotations.csv"
            row = {"filename": "clip.npy", "signer_id": "s1", "recording_id": "r1",
                   "split": "train", "glosses_json": json.dumps(["HELLO"]),
                   "signer_provenance": "source record", "gloss_provenance": "human annotator",
                   "signer_id_verified": "true", "glosses_verified": "true"}
            def write():
                with path.open("w", newline="") as fh:
                    writer = csv.DictWriter(fh, fieldnames=list(row))
                    writer.writeheader()
                    writer.writerow(row)
            write()
            self.assertEqual(load_verified_annotations(path)["clip.npy"]["glosses"], ["HELLO"])
            row["glosses_verified"] = "false"
            write()
            with self.assertRaises(ValueError):
                load_verified_annotations(path)

    def test_preparation_preserves_supplied_glosses_and_does_not_overwrite(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            names = ["one.npy", "two.npy", "three.npy"]
            with (root / "dataset_metadata.csv").open("w", newline="") as fh:
                writer = csv.DictWriter(fh, fieldnames=["filename", "sentence"])
                writer.writeheader()
                writer.writerows({"filename": name, "sentence": "SOURCE SENTENCE"} for name in names)
            rows = []
            for i, split in enumerate(("train", "val", "test")):
                points = np.zeros((8, 258), dtype=np.float32)
                points[:, 132:195] = 0.4
                np.save(root / names[i], points)
                rows.append({"filename": names[i], "signer_id": f"signer-{i}",
                             "recording_id": f"recording-{i}", "split": split,
                             "glosses_json": json.dumps(["ACTUAL", "GLOSS"]),
                             "signer_provenance": "source", "gloss_provenance": "human",
                             "signer_id_verified": "true", "glosses_verified": "true"})
            annotations = root / "annotations.csv"
            with annotations.open("w", newline="") as fh:
                writer = csv.DictWriter(fh, fieldnames=list(rows[0]))
                writer.writeheader()
                writer.writerows(rows)
            output = root / "prepared.jsonl"
            cmd = [sys.executable, str(ROOT / "scripts/prepare_isl_csltr.py"),
                   "--raw-dir", str(root), "--annotations", str(annotations), "--out", str(output)]
            result = subprocess.run(cmd, capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, 0, result.stderr)
            before = output.read_bytes()
            prepared = [json.loads(line) for line in before.splitlines()]
            self.assertEqual(len(prepared), 3)
            self.assertTrue(all(row["glosses"] == ["ACTUAL", "GLOSS"] for row in prepared))
            self.assertTrue(all(row["english"] == "SOURCE SENTENCE" for row in prepared))
            self.assertNotEqual(subprocess.run(cmd, capture_output=True, check=False).returncode, 0)
            self.assertEqual(output.read_bytes(), before)


if __name__ == "__main__":
    unittest.main()
