import json
import math
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_isl.continuous_pipeline import (  # noqa: E402
    ContinuousSignRecord,
    compute_bleu,
    compute_chrf,
    evaluate_boundary_detection,
    evaluate_semantic_preservation,
    load_continuous_jsonl,
    verify_signer_independent_splits,
    wer_breakdown,
)
from neurosense_isl.landmarks import HandObservation  # noqa: E402
from neurosense_isl.multimodal_features import (  # noqa: E402
    MULTIMODAL_FEATURE_DIM,
    UpperBodyPoseObservation,
    extract_multimodal_frame,
    pose_from_mediapipe_33,
)


class IslContinuousPipelineTests(unittest.TestCase):
    def test_multimodal_115_features_and_pose_normalization(self) -> None:
        left = HandObservation("Left", [(0.3, 0.6)] * 21)
        right = HandObservation("Right", [(0.7, 0.5)] * 21)
        pose = UpperBodyPoseObservation(
            points=(
                (0.5, 0.2),
                (0.4, 0.4),
                (0.6, 0.4),
                (0.3, 0.55),
                (0.7, 0.55),
                (0.3, 0.65),
                (0.7, 0.65),
                (0.42, 0.75),
                (0.58, 0.75),
            ),
            visibility=(0.95,) * 9,
        )
        res1 = extract_multimodal_frame([left, right], pose, rotation_degrees=0)
        self.assertEqual(len(res1.features), MULTIMODAL_FEATURE_DIM)
        self.assertTrue(res1.pose_valid)
        self.assertAlmostEqual(res1.features[111], 1.0)
        self.assertGreater(res1.features[112], 0.0)
        self.assertGreater(res1.features[113], 0.0)
        self.assertEqual(res1.motion_energy, 0.0)

        # Second frame with hand displacement yields positive motion energy.
        left2 = HandObservation("Left", [(0.35, 0.55)] * 21)
        res2 = extract_multimodal_frame(
            [left2, right],
            pose,
            rotation_degrees=0,
            prev_bimanual=res1.features[:93],
        )
        self.assertGreater(res2.motion_energy, 0.01)

    def test_missing_or_low_visibility_pose_zero_fills_cleanly(self) -> None:
        right = HandObservation("Right", [(0.5, 0.5)] * 21)
        low_vis_pose = pose_from_mediapipe_33(
            [(0.5, 0.5)] * 33,
            visibility=[0.05] * 33,
        )
        self.assertIsNotNone(low_vis_pose)
        res = extract_multimodal_frame([right], low_vis_pose)
        self.assertFalse(res.pose_valid)
        self.assertEqual(res.features[111], 0.0)
        self.assertTrue(all(v == 0.0 for v in res.features[93:114]))

    def test_wer_breakdown_bleu_chrf_and_boundary_metrics(self) -> None:
        wb = wer_breakdown(["I", "WATER", "WANT"], ["I", "TEA", "WANT", "NOW"])
        self.assertEqual(wb.substitutions, 1)
        self.assertEqual(wb.insertions, 1)
        self.assertEqual(wb.deletions, 0)
        self.assertAlmostEqual(wb.wer, 2.0 / 3.0, places=6)

        exact_bleu = compute_bleu(["i need some water"], ["i need some water"])
        self.assertGreater(exact_bleu, 0.99)
        exact_chrf = compute_chrf(["I need some water."], ["I need some water."])
        self.assertAlmostEqual(exact_chrf, 1.0, places=6)

        boundary = evaluate_boundary_detection([(100, 500), (800, 1200)], [(120, 480), (830, 1190)])
        self.assertAlmostEqual(boundary["f1"], 1.0, places=6)

        sem = evaluate_semantic_preservation(
            ["I do not have 2 books"],
            ["I have 3 books"],
        )
        self.assertEqual(sem["negation_preservation_rate"], 0.0)
        self.assertEqual(sem["number_preservation_rate"], 0.0)

    def test_jsonl_validation_and_signer_split_leakage_check(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "cont.jsonl"
            frame = [0.0] * MULTIMODAL_FEATURE_DIM
            rows = [
                {
                    "record_id": "r1",
                    "signer_id": "s1",
                    "split": "train",
                    "english": "Hello",
                    "glosses": ["HELLO"],
                    "frames": [frame, frame],
                    "timestamps_ms": [0, 40],
                },
                {
                    "record_id": "r2",
                    "signer_id": "s1",
                    "split": "test",
                    "english": "Thank you",
                    "glosses": ["THANK_YOU"],
                    "frames": [frame],
                    "timestamps_ms": [0],
                },
            ]
            p.write_text("\n".join(json.dumps(r) for r in rows), encoding="utf-8")
            loaded = load_continuous_jsonl(p)
            report = verify_signer_independent_splits(loaded)
            self.assertFalse(report["leak_free"])
            self.assertEqual(report["signer_overlap"]["train_test"], ["s1"])

    def test_train_cli_exits_cleanly_without_dataset(self) -> None:
        proc = subprocess.run(
            [
                sys.executable,
                str(ROOT / "scripts" / "train_isl_continuous.py"),
                "--dataset",
                "/tmp/does_not_exist_isl_cont.jsonl",
            ],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 2)
        self.assertIn("[no_dataset]", proc.stderr)


if __name__ == "__main__":
    unittest.main()
