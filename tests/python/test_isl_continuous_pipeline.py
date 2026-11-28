import json
import math
import subprocess
import numpy as np  # noqa: E402
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_isl.continuous_model import (  # noqa: E402
    BOS_TOKEN,
    CANONICAL_FEATURE_DIM,
    CTC_BLANK,
    EOS_TOKEN,
    FEATURE_TRANSFORM_V2,
    PAD_TOKEN,
    UNK_TOKEN,
    extract_canonical_features_v2,
    forward_manifest,
    no_sign_detected,
    resample_sequence,
    tokenize_english_sentence,
)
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

    def test_canonical_features_v2_and_exact_resample(self) -> None:
        import numpy as np

        seq = np.zeros((10, MULTIMODAL_FEATURE_DIM), dtype=np.float32)
        for t in range(10):
            # Left hand scaled/shifted vs Right hand, testing zoom+shift invariance
            seq[t, 0:42:2] = 0.25 + 0.01 * t + 0.002 * np.arange(21)
            seq[t, 1:42:2] = 0.45 + 0.005 * t + 0.002 * np.arange(21)
            seq[t, 84] = 1.0
            seq[t, 89] = 0.06
            seq[t, 91] = 0.03
        canon = extract_canonical_features_v2(seq)
        self.assertEqual(canon.shape, (10, CANONICAL_FEATURE_DIM))
        self.assertTrue(np.all(np.isfinite(canon)))
        self.assertEqual(canon[0, 118], 1.0)
        self.assertEqual(canon[0, 119], 0.0)
        self.assertEqual(FEATURE_TRANSFORM_V2, "isl-canonical-v2")

        # Scaling and shifting the entire camera frame leaves local hand shapes invariant
        scaled = seq.copy()
        scaled[:, 0:42:2] = (seq[:, 0:42:2] - 0.5) * 0.7 + 0.55
        scaled[:, 1:42:2] = (seq[:, 1:42:2] - 0.5) * 0.7 + 0.42
        scaled[:, 89] *= 0.7
        scaled[:, 91] *= 0.7
        canon_scaled = extract_canonical_features_v2(scaled)
        self.assertLess(np.max(np.abs(canon[:, :80] - canon_scaled[:, :80])), 1e-4)

        # Deterministic exact integer resampling matches floor((i * (n - 1)) // (M - 1))
        arr = np.arange(78 * 4, dtype=np.float32).reshape(78, 4)
        res = resample_sequence(arr, max_frames=64)
        self.assertEqual(res.shape, (64, 4))
        expected_idx = [(i * 77) // 63 for i in range(64)]
        np.testing.assert_array_equal(res, arr[expected_idx])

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


class TestP0TranslationSafety(unittest.TestCase):
    """Deterministic regression checks for the P0 closed-set hallucination defect."""

    MANIFEST = ROOT / "models" / "manifests" / "isl-continuous-translator-v1.json"
    DATASET = ROOT / "datasets" / "processed" / "isl_continuous_sentences.jsonl"

    def _manifest(self) -> dict:
        return json.loads(self.MANIFEST.read_text())

    def test_label_and_tokenizer_mapping_is_complete(self) -> None:
        m = self._manifest()
        ctc, en = m["ctc_vocab"], m["en_vocab"]
        self.assertEqual(len(ctc), 229)
        self.assertEqual(len(en), 208)
        self.assertEqual(ctc[0], CTC_BLANK)
        self.assertEqual([en[i] for i in range(4)], [PAD_TOKEN, BOS_TOKEN, EOS_TOKEN, UNK_TOKEN])
        self.assertEqual(len(set(ctc)), len(ctc))
        self.assertEqual(len(set(en)), len(en))

        app_copy = ROOT / "apps" / "flutter_app" / "assets" / "models" / "isl-continuous-translator-v1.json"
        self.assertEqual(
            app_copy.read_bytes(),
            self.MANIFEST.read_bytes(),
            "Python and Flutter manifest copies must be byte-identical",
        )
        self.assertNotIn("medical", m["supported_domains"])

        rows = [json.loads(line) for line in self.DATASET.read_text().splitlines() if line.strip()]
        for row in rows:
            for token in tokenize_english_sentence(row["english"]):
                self.assertIn(token, en, f"English token {token!r} absent from en_vocab")
            for gloss in row["glosses"]:
                self.assertIn(gloss, ctc, f"Gloss {gloss!r} absent from ctc_vocab")

    def test_no_sign_input_is_rejected_and_baseline_hallucination_is_reproduced(self) -> None:
        m = self._manifest()
        zeros = np.zeros((64, 115), dtype=np.float32)
        self.assertTrue(no_sign_detected(zeros))
        rng = np.random.default_rng(42)
        self.assertTrue(no_sign_detected(rng.uniform(-0.2, 0.2, size=(64, 115))))
        self.assertTrue(no_sign_detected(rng.uniform(-0.2, 0.2, size=(8, 115))))

        rows = [json.loads(line) for line in self.DATASET.read_text().splitlines() if line.strip()]
        self.assertFalse(no_sign_detected(np.asarray(rows[0]["frames"], dtype=np.float32)))
        for row in rows:
            if row["split"] == "test":
                self.assertFalse(no_sign_detected(np.asarray(row["frames"], dtype=np.float32)))

        # Baseline defect, reproduced exactly: unsupported input still decodes to
        # a canned training sentence with zero CTC evidence. The Dart service now
        # rejects this at the boundary via no_sign_detected.
        out = forward_manifest(m, zeros)
        self.assertEqual(out["english"], "Congratulations.")
        self.assertEqual(out["ctc_tokens"], [])
        self.assertEqual(out["ctc_confidence"], 0.0)


if __name__ == "__main__":
    unittest.main()
