"""Software-only tests; these fixtures are not ISL data or model evaluation."""
import csv
import tempfile
import unittest
from pathlib import Path

import numpy as np

from argisl.manifest import REQUIRED, validate_manifest
from argisl.temporal import normalize_body, resample_landmarks


class ManifestValidationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.rows = [
            dict(zip(REQUIRED, values)) for values in [
                ("a", "a.mp4", "HELLO", "s1", "u1", "front", "train"),
                ("b", "b.mp4", "HELLO", "s2", "u2", "front", "val"),
                ("c", "c.mp4", "HELLO", "s3", "u3", "front", "test"),
            ]
        ]
        for row in self.rows:
            (self.root / row["path"]).write_bytes(row["sample_id"].encode())

    def validate(self, **kwargs):
        path = self.root / "manifest.csv"
        with path.open("w", encoding="utf-8", newline="") as output:
            writer = csv.DictWriter(output, fieldnames=REQUIRED)
            writer.writeheader()
            writer.writerows(self.rows)
        return validate_manifest(path, self.root, **kwargs)

    def test_valid_independent_splits(self):
        report = self.validate(hash_files=True)
        self.assertEqual(report["errors"], [])
        self.assertEqual(report["samples"], 3)
        self.assertEqual(report["signers"], 3)

    def test_rejects_signer_view_and_content_leaks(self):
        self.rows[1]["signer_id"] = "s1"
        self.rows[2]["utterance_id"] = "u1"
        (self.root / "c.mp4").write_bytes(b"a")
        errors = self.validate(hash_files=True)["errors"]
        self.assertTrue(any("signer s1 appears" in item for item in errors))
        self.assertTrue(any("utterance u1 has inconsistent split" in item for item in errors))
        self.assertTrue(any("identical file content" in item for item in errors))

    def test_rejects_traversal_and_unseen_test_label(self):
        self.rows[2]["path"] = "../outside.mp4"
        self.rows[2]["label"] = "UNSEEN"
        errors = self.validate()["errors"]
        self.assertTrue(any("escapes dataset root" in item for item in errors))
        self.assertTrue(any("absent from training" in item for item in errors))

    def test_rejects_inconsistent_multiview_label(self):
        self.rows.append({**self.rows[0], "sample_id": "d", "path": "d.mp4", "label": "OTHER", "view": "left"})
        (self.root / "d.mp4").write_bytes(b"d")
        errors = self.validate()["errors"]
        self.assertTrue(any("inconsistent label" in item for item in errors))


class TemporalPreprocessingTests(unittest.TestCase):
    def test_motion_interpolates_only_when_both_endpoints_are_observed(self):
        points = np.array([[[0, 0], [3, 3]], [[10, 0], [7, 7]]], dtype=float)
        present = np.array([[True, True], [True, False]])
        out, mask, times = resample_landmarks(points, present, [0, 100], 3, max_gap_ms=150)
        np.testing.assert_allclose(times, [0, 50, 100])
        np.testing.assert_allclose(out[1, 0], [5, 0])
        self.assertFalse(mask[1, 1])
        self.assertFalse(mask[2, 1])
        np.testing.assert_array_equal(out[1, 1], [0, 0])

    def test_long_gaps_remain_missing_and_bad_timestamps_fail(self):
        points = np.zeros((2, 1, 2))
        mask = np.ones((2, 1), dtype=bool)
        _, out_mask, _ = resample_landmarks(points, mask, [0, 100], 3, max_gap_ms=50)
        self.assertFalse(out_mask[1, 0])
        with self.assertRaises(ValueError):
            resample_landmarks(points, mask, [100, 0], 3, max_gap_ms=50)

    def test_body_reference_normalization_masks_missing_reference(self):
        points = np.array([[[5, 5], [3, 5], [7, 5], [9, 5]],
                           [[5, 5], [3, 5], [7, 5], [9, 5]]], dtype=float)
        mask = np.array([[True, True, True, True], [True, True, False, True]])
        out, normalized_mask = normalize_body(points, mask, origin=0, left_shoulder=1, right_shoulder=2)
        np.testing.assert_allclose(out[0, 3], [1, 0])
        self.assertFalse(normalized_mask[1].any())
        np.testing.assert_array_equal(out[1], np.zeros((4, 2)))


if __name__ == "__main__":
    unittest.main()
