"""Unit tests for the ISL bimanual landmark engine, pipeline, and Step 11 helpers.

All datasets created in this file are SYNTHETIC TEST FIXTURES. No accuracy or
metric from this file may be reported as a research result.
"""

from __future__ import annotations

import json
import math
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_isl import (  # noqa: E402
    FEATURE_DIM,
    FEATURE_SCHEMA,
    HandObservation,
    IslSample,
    NonManualMarkers,
    TemporalLandmarkBuffer,
    ctc_greedy_decode,
    evaluate_isl_predictions,
    extract_bimanual_static_features,
    load_isl_config,
    rotate_normalized_point,
    run_isl_experiment,
    signer_video_split,
    validate_hand_landmarks,
    word_error_rate,
)
from neurosense_nn import from_json  # noqa: E402


def _make_hand(wrist_x: float, wrist_y: float, scale: float = 1.0) -> list[tuple[float, float]]:
    points: list[tuple[float, float]] = [(wrist_x, wrist_y)]
    for i in range(1, 21):
        points.append((wrist_x + 0.01 * i * scale, wrist_y - 0.012 * i * scale))
    return points


class LandmarkEngineTest(unittest.TestCase):
    def test_schema_constants(self) -> None:
        self.assertEqual(FEATURE_SCHEMA, "isl-bimanual-static-v1")
        self.assertEqual(FEATURE_DIM, 93)

    def test_missing_hands_returns_93_zeros(self) -> None:
        result = extract_bimanual_static_features([])
        self.assertEqual(len(result.features), 93)
        self.assertFalse(result.left_present)
        self.assertFalse(result.right_present)
        self.assertEqual(result.features, [0.0] * 93)

    def test_single_left_and_single_right_hand(self) -> None:
        left_pts = _make_hand(0.25, 0.70, scale=1.0)
        right_pts = _make_hand(0.75, 0.65, scale=1.5)

        left_only = extract_bimanual_static_features([HandObservation("left", left_pts)])
        self.assertTrue(left_only.left_present)
        self.assertFalse(left_only.right_present)
        self.assertEqual(left_only.features[84], 1.0)
        self.assertEqual(left_only.features[85], 0.0)
        self.assertEqual(left_only.features[42:84], [0.0] * 42)
        self.assertEqual(left_only.features[86:89], [0.0, 0.0, 0.0])
        self.assertGreater(left_only.features[89], 0.0)  # left_palm_span
        self.assertEqual(left_only.features[90], 0.0)    # right_palm_span
        self.assertGreater(left_only.features[91], 0.0)  # left_pinch
        self.assertEqual(left_only.features[92], 0.0)    # right_pinch

        right_only = extract_bimanual_static_features([HandObservation("right", right_pts)])
        self.assertFalse(right_only.left_present)
        self.assertTrue(right_only.right_present)
        self.assertEqual(right_only.features[0:42], [0.0] * 42)
        self.assertEqual(right_only.features[84], 0.0)
        self.assertEqual(right_only.features[85], 1.0)
        self.assertEqual(right_only.features[89], 0.0)
        self.assertGreater(right_only.features[90], 0.0)
        self.assertEqual(right_only.features[91], 0.0)
        self.assertGreater(right_only.features[92], 0.0)

    def test_two_hand_explicit_and_unknown_ordering(self) -> None:
        left_pts = _make_hand(0.20, 0.70, scale=1.0)
        right_pts = _make_hand(0.80, 0.60, scale=1.2)

        explicit = extract_bimanual_static_features(
            [HandObservation("right", right_pts), HandObservation("left", left_pts)]
        )
        self.assertTrue(explicit.left_present and explicit.right_present)
        self.assertAlmostEqual(explicit.features[86], 0.60, places=6)
        self.assertAlmostEqual(explicit.features[87], -0.10, places=6)
        self.assertAlmostEqual(explicit.features[88], math.hypot(0.60, -0.10), places=6)

        unknown_ordered = extract_bimanual_static_features(
            [HandObservation("unknown", right_pts), HandObservation("unknown", left_pts)]
        )
        self.assertEqual(unknown_ordered.features, explicit.features)

        duplicate_label = extract_bimanual_static_features(
            [HandObservation("left", right_pts), HandObservation("left", left_pts)]
        )
        self.assertEqual(duplicate_label.features, explicit.features)

        # Extra (>2) hands are capped/ignored without overwriting explicit slots.
        extra = _make_hand(0.50, 0.50, scale=0.5)
        capped = extract_bimanual_static_features(
            [
                HandObservation("unknown", extra),
                HandObservation("left", left_pts),
                HandObservation("right", right_pts),
            ]
        )
        self.assertEqual(capped.features, explicit.features)

    def test_rotation_parity_without_mirroring(self) -> None:
        self.assertEqual(rotate_normalized_point(0.2, 0.3, 0), (0.2, 0.3))
        self.assertEqual(rotate_normalized_point(0.2, 0.3, 90), (0.7, 0.2))
        self.assertEqual(rotate_normalized_point(0.2, 0.3, 180), (0.8, 0.7))
        self.assertEqual(rotate_normalized_point(0.2, 0.3, 270), (0.3, 0.8))

        left_pts = _make_hand(0.20, 0.70)
        right_pts = _make_hand(0.80, 0.60)
        for deg in (0, 90, 180, 270):
            feat = extract_bimanual_static_features(
                [HandObservation("left", left_pts), HandObservation("right", right_pts)],
                rotation_degrees=deg,
            )
            rx0, ry0 = rotate_normalized_point(0.20, 0.70, deg)
            self.assertAlmostEqual(feat.features[0], rx0, places=9)
            self.assertAlmostEqual(feat.features[1], ry0, places=9)
            self.assertEqual(len(feat.features), 93)

    def test_invalid_and_nan_landmarks(self) -> None:
        bad_count = HandObservation("left", [(0.1, 0.2)] * 20)
        with self.assertRaises(ValueError):
            validate_hand_landmarks(bad_count)

        nan_hand = HandObservation("left", [(math.nan, 0.2)] + [(0.1, 0.2)] * 20)
        with self.assertRaises(ValueError):
            validate_hand_landmarks(nan_hand)

        inf_hand = HandObservation("right", [(0.1, math.inf)] + [(0.1, 0.2)] * 20)
        with self.assertRaises(ValueError):
            validate_hand_landmarks(inf_hand)

        bad_label = HandObservation("middle", _make_hand(0.2, 0.5))
        with self.assertRaises(ValueError):
            validate_hand_landmarks(bad_label)

        good_right = HandObservation("right", _make_hand(0.7, 0.6))
        extracted = extract_bimanual_static_features([nan_hand, bad_count, good_right])
        self.assertFalse(extracted.left_present)
        self.assertTrue(extracted.right_present)

        with self.assertRaises(ValueError):
            extract_bimanual_static_features([nan_hand, good_right], strict=True)


class TemporalBufferTest(unittest.TestCase):
    def test_padding_truncation_staleness_and_reset(self) -> None:
        buf = TemporalLandmarkBuffer(max_frames=4, feature_dim=93, max_stale_ms=500)
        f1 = [1.0] * 93
        f2 = [2.0] * 93

        self.assertTrue(buf.push(f1, timestamp_ms=1000, has_hands=True, now_ms=1100))
        self.assertFalse(buf.push(f2, timestamp_ms=1000, has_hands=True, now_ms=1100))  # non-monotonic
        self.assertFalse(buf.push(f2, timestamp_ms=900, has_hands=True, now_ms=1100))   # out-of-order
        self.assertFalse(buf.push(f2, timestamp_ms=1050, has_hands=True, now_ms=1600))  # stale (>500ms)
        self.assertFalse(buf.push([1.0] * 42, timestamp_ms=1050, has_hands=True))       # wrong dim
        self.assertFalse(buf.push([math.nan] + [0.0] * 92, timestamp_ms=1050, has_hands=True))

        self.assertTrue(buf.push([0.0] * 93, timestamp_ms=1100, has_hands=False, now_ms=1200))
        seq, mask = buf.sequence()
        self.assertEqual(len(seq), 4)
        self.assertEqual(len(mask), 4)
        # Left-padded: indices 0, 1 are pad; 2 is f1 (mask 1.0); 3 is no-hand frame (mask 0.0)
        self.assertEqual(mask, [0.0, 0.0, 1.0, 0.0])
        self.assertEqual(seq[0], [0.0] * 93)
        self.assertEqual(seq[2], f1)

        # Truncation keeps latest max_frames
        for idx, val in enumerate([3.0, 4.0, 5.0], start=1):
            self.assertTrue(buf.push([val] * 93, timestamp_ms=1100 + idx * 50, has_hands=True))
        seq2, mask2 = buf.sequence()
        self.assertEqual(len(seq2), 4)
        self.assertEqual(mask2, [0.0, 1.0, 1.0, 1.0])
        self.assertEqual(seq2[1][0], 3.0)
        self.assertEqual(seq2[3][0], 5.0)

        buf.reset()
        self.assertIsNone(buf.last_timestamp_ms)
        seq_empty, mask_empty = buf.sequence()
        self.assertEqual(mask_empty, [0.0, 0.0, 0.0, 0.0])
        self.assertEqual(seq_empty, [[0.0] * 93 for _ in range(4)])

    def test_parity_fixture_matches_engine(self) -> None:
        fixture_path = ROOT / "tests" / "fixtures" / "isl_landmark_parity.json"
        if not fixture_path.is_file():
            self.skipTest("parity fixture not generated yet")
        fixture = json.loads(fixture_path.read_text(encoding="utf-8"))
        self.assertEqual(fixture["feature_dim"], 93)
        for case in fixture["frame_cases"]:
            obs = [
                HandObservation(h["handedness"], [tuple(p) for p in h["landmarks"]])
                for h in case["hands"]
            ]
            out = extract_bimanual_static_features(obs, rotation_degrees=case["rotation_degrees"])
            self.assertEqual(out.left_present, case["expected_left_present"], case["name"])
            self.assertEqual(out.right_present, case["expected_right_present"], case["name"])
            self.assertEqual(out.features, case["expected_features"], case["name"])


class IslPipelineTest(unittest.TestCase):
    def test_missing_dataset_returns_no_dataset_and_writes_zero_artifacts(self) -> None:
        config_path = ROOT / "research" / "experiments" / "isl_alphabet_baseline.json"
        config = load_isl_config(config_path)
        with tempfile.TemporaryDirectory() as tmp:
            tmp_root = Path(tmp)
            result = run_isl_experiment(config, tmp_root)
            self.assertEqual(result.status, "no_dataset")
            self.assertIsNone(result.model)
            self.assertFalse((tmp_root / config.output["model_path"]).exists())
            self.assertFalse((tmp_root / config.output["report_path"]).exists())

            for cmd in ("validate", "run"):
                proc = subprocess.run(
                    [
                        sys.executable,
                        "-m",
                        "neurosense_isl.pipeline",
                        cmd,
                        "--config",
                        str(config_path),
                        "--root",
                        str(tmp_root),
                    ],
                    cwd=str(ROOT),
                    env={"PYTHONPATH": str(ROOT / "engines" / "python")},
                    capture_output=True,
                    text=True,
                    check=False,
                )
                self.assertEqual(proc.returncode, 1, proc.stdout + proc.stderr)
                self.assertIn("[no_dataset]", proc.stdout)

    def test_signer_and_video_grouped_split_prevents_leakage(self) -> None:
        samples = [
            IslSample([0.0] * 93, "A", "s1", "v1"),
            IslSample([0.1] * 93, "B", "s1", "v2"),
            IslSample([0.2] * 93, "A", "s2", "v3"),
            IslSample([0.3] * 93, "B", "s3", "v4"),
            IslSample([0.4] * 93, "A", "s4", "v4"),  # shares v4 with s3 -> must stay together
            IslSample([0.5] * 93, "B", "s5", "v5"),
        ]
        split = signer_video_split(samples, 0.5, 0.25, 0.25, seed=7)
        train_signers = {s.signer_id for s in split.train}
        val_signers = {s.signer_id for s in split.val}
        test_signers = {s.signer_id for s in split.test}
        self.assertFalse(train_signers & val_signers)
        self.assertFalse(train_signers & test_signers)
        self.assertFalse(val_signers & test_signers)

        train_videos = {s.video_id for s in split.train if s.video_id}
        val_videos = {s.video_id for s in split.val if s.video_id}
        test_videos = {s.video_id for s in split.test if s.video_id}
        self.assertFalse(train_videos & val_videos)
        self.assertFalse(train_videos & test_videos)
        self.assertFalse(val_videos & test_videos)

    def test_unknown_rejection_metrics_computation(self) -> None:
        labels = ["A", "B", "no_sign"]
        y_true = [0, 1, 2, 2]
        probs = [
            [0.90, 0.05, 0.05],  # A, high conf
            [0.40, 0.45, 0.15],  # B, below 0.6 threshold -> rejected to no_sign
            [0.10, 0.10, 0.80],  # no_sign, predicted no_sign
            [0.35, 0.35, 0.30],  # no_sign, below 0.6 threshold -> rejected to no_sign
        ]
        report = evaluate_isl_predictions(
            y_true,
            probs,
            labels,
            confidence_threshold=0.6,
            negative_labels=("no_sign",),
        )
        self.assertAlmostEqual(report.accuracy, 0.75)
        self.assertAlmostEqual(report.unknown_rejection_rate, 1.0)
        self.assertIn("A", report.per_class)
        self.assertEqual(len(report.confusion_matrix), 3)
        self.assertGreaterEqual(report.balanced_accuracy, 0.0)
        self.assertGreaterEqual(report.macro_precision, 0.0)
        self.assertGreaterEqual(report.macro_recall, 0.0)
        self.assertGreaterEqual(report.macro_f1, 0.0)

    def test_end_to_end_synthetic_isl_training_and_export(self) -> None:
        """Uses SYNTHETIC TEST FIXTURE data only to verify training mechanics."""
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            dataset_path = root / "isl_synth.jsonl"
            rows = []
            classes = ["A", "B", "no_sign"]
            for signer_idx in range(6):
                for cls_idx, label in enumerate(classes):
                    for rep in range(2):
                        vec = [0.05 * cls_idx + 0.002 * signer_idx + 0.001 * rep] * 93
                        rows.append(
                            json.dumps(
                                {
                                    "signer_id": f"signer_{signer_idx}",
                                    "video_id": f"vid_{signer_idx}_{cls_idx}",
                                    "label": label,
                                    "schema": FEATURE_SCHEMA,
                                    "landmarks": vec,
                                }
                            )
                        )
            dataset_path.write_text("\n".join(rows) + "\n", encoding="utf-8")

            config_path = root / "config.json"
            config_data = {
                "experiment_id": "synthetic-isl-test",
                "dataset": {
                    "format": "jsonl",
                    "path": str(dataset_path),
                    "source": "SYNTHETIC TEST FIXTURE — not research data",
                    "schema": FEATURE_SCHEMA,
                    "feature_dim": 93,
                },
                "split": {"train": 0.6, "val": 0.2, "test": 0.2, "seed": 5},
                "preprocessing": {"normalization": "standard"},
                "model": {"input_size": 93, "hidden_units": [16], "activation": "relu"},
                "evaluation": {"confidence_threshold": 0.5, "negative_labels": ["no_sign"]},
                "training": {
                    "epochs": 15,
                    "batch_size": 6,
                    "learning_rate": 0.02,
                    "optimizer": "adam",
                    "seed": 5,
                    "early_stopping_patience": 5,
                },
                "output": {
                    "model_path": "models/isl_test.json",
                    "report_path": "reports/isl_test.json",
                },
            }
            config_path.write_text(json.dumps(config_data), encoding="utf-8")

            result = run_isl_experiment(load_isl_config(config_path), root)
            self.assertEqual(result.status, "ok", result.message)
            self.assertIsNotNone(result.model_path)
            self.assertIsNotNone(result.report_path)

            manifest = json.loads(result.model_path.read_text(encoding="utf-8"))
            self.assertEqual(manifest["input"]["size"], 93)
            self.assertEqual(manifest["output"]["labels"], ["A", "B", "no_sign"])
            loaded = from_json(result.model_path)
            self.assertEqual(loaded.input_size, 93)

            report = json.loads(result.report_path.read_text(encoding="utf-8"))
            self.assertGreater(report["model_bytes"], 0)
            for key in (
                "accuracy",
                "balanced_accuracy",
                "macro_precision",
                "macro_recall",
                "macro_f1",
                "per_class",
                "confusion_matrix",
                "unknown_rejection_rate",
            ):
                self.assertIn(key, report["test"])


class SequenceResearchTest(unittest.TestCase):
    def test_ctc_greedy_decode(self) -> None:
        labels = ["<blank>", "HELLO", "INDIA", "SIGN"]
        probs = [
            [0.8, 0.1, 0.05, 0.05],  # <blank>
            [0.1, 0.8, 0.05, 0.05],  # HELLO
            [0.1, 0.7, 0.10, 0.10],  # HELLO (collapsed)
            [0.9, 0.05, 0.03, 0.02], # <blank>
            [0.1, 0.75, 0.1, 0.05],  # HELLO (kept after blank)
            [0.05, 0.05, 0.85, 0.05],# INDIA
        ]
        self.assertEqual(ctc_greedy_decode(probs, labels, blank_index=0), ["HELLO", "HELLO", "INDIA"])
        self.assertEqual(ctc_greedy_decode([], labels), [])

    def test_word_error_rate(self) -> None:
        self.assertEqual(word_error_rate(["HELLO", "WORLD"], ["HELLO", "WORLD"]), 0.0)
        self.assertEqual(word_error_rate("HELLO WORLD", "HELLO INDIA"), 0.5)
        self.assertEqual(word_error_rate(["A", "B", "C", "D"], ["A", "X", "C"]), 0.5)
        self.assertEqual(word_error_rate([], []), 0.0)
        self.assertEqual(word_error_rate([], ["A"]), 1.0)

    def test_non_manual_markers_schema(self) -> None:
        markers = NonManualMarkers(timestamp_ms=120, eyebrow_raise=0.75, valid=True)
        as_dict = markers.to_dict()
        self.assertTrue(as_dict["experimental"])
        self.assertTrue(as_dict["valid"])
        self.assertEqual(as_dict["eyebrow_raise"], 0.75)


if __name__ == "__main__":
    unittest.main()
