"""Unit tests for BioSense 2.0 evaluation & reproducible benchmark script."""

from __future__ import annotations

import json
from pathlib import Path
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import evaluate_biosense_v2 as eval_v2  # noqa: E402


class BioSenseV2EvalTest(unittest.TestCase):
    def test_esc50_report_loaded_without_fabrication(self) -> None:
        esc50_path = ROOT / "research" / "evaluation" / "biosense-esc50-mlp-v1.json"
        raw = json.loads(esc50_path.read_text(encoding="utf-8"))
        summary = eval_v2.load_esc50_summary(esc50_path)

        self.assertFalse(summary["data_is_synthetic"])
        self.assertEqual(summary["test_samples"], raw["test"]["samples"])
        self.assertEqual(summary["test_samples"], 83)
        self.assertAlmostEqual(summary["accuracy"], raw["test"]["accuracy"], places=12)
        self.assertAlmostEqual(summary["macro_f1"], raw["test"]["macro_f1"], places=12)
        self.assertEqual(len(summary["per_class"]), 10)
        self.assertIn("CC BY-NC 3.0", summary["license"])

    def test_synthetic_tracking_and_counting_metrics(self) -> None:
        results = eval_v2.evaluate_tracking_sequences()

        self.assertTrue(results["data_is_synthetic"])
        self.assertEqual(results["sequence_count"], 8)
        self.assertGreater(results["total_frames"], 50)

        counting = results["counting"]
        self.assertGreaterEqual(counting["mean_absolute_count_error"], 0.0)
        self.assertLess(counting["mean_absolute_count_error"], 0.35)
        self.assertGreater(counting["count_accuracy"], 0.75)
        self.assertEqual(counting["overcount_rate"], 0.0)

        tracking = results["tracking"]
        self.assertEqual(tracking["id_switches"], 0)
        self.assertEqual(tracking["track_fragmentation"], 0)
        self.assertEqual(tracking["association_precision"], 1.0)
        self.assertGreater(tracking["association_f1"], 0.85)

        guards = results["guards"]
        # 6 frames * 2 screen-contained entities (person + dog) = 12
        self.assertEqual(guards["suppressed_screen_detections"], 12)
        # 8 frames * 2 overlapping NMS duplicates (IoU >= 0.45) = 16
        self.assertEqual(guards["suppressed_nms_detections"], 16)

    def test_screen_suppression_and_occlusion_sequences(self) -> None:
        results = eval_v2.evaluate_tracking_sequences()
        by_id = {seq["id"]: seq for seq in results["sequences"]}

        empty = by_id["empty_scene"]
        self.assertEqual(empty["mean_absolute_count_error"], 0.0)
        self.assertEqual(empty["count_accuracy"], 1.0)

        crossing = by_id["crossing_tracks"]
        self.assertEqual(crossing["id_switches"], 0)

        occlusion = by_id["temporary_2_frame_occlusion"]
        self.assertEqual(occlusion["id_switches"], 0)
        self.assertEqual(occlusion["track_fragmentation"], 0)

        screen = by_id["screen_contained_photo_suppression"]
        self.assertEqual(screen["suppressed_screen_detections"], 12)

    def test_synthetic_vad_dsp_cases_pass(self) -> None:
        vad = eval_v2.evaluate_synthetic_vad_dsp()
        self.assertTrue(vad["data_is_synthetic"])
        self.assertEqual(vad["cases_evaluated"], 4)
        self.assertEqual(vad["cases_passed"], 4)

    def test_honesty_metadata_fields_and_cli_execution(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            out_path = tmp_dir / "biosense_v2_benchmark.json"
            flutter_path = tmp_dir / "flutter_asset.json"

            rc = eval_v2.main(
                [
                    "--output",
                    str(out_path),
                    "--flutter-asset",
                    str(flutter_path),
                ]
            )
            self.assertEqual(rc, 0)
            self.assertTrue(out_path.exists())
            self.assertTrue(flutter_path.exists())
            self.assertEqual(out_path.read_text(), flutter_path.read_text())

            payload = json.loads(out_path.read_text(encoding="utf-8"))
            self.assertEqual(payload["schema"], "biosense_v2_benchmark_v1")
            self.assertTrue(payload["data_is_synthetic_for_tracking"])
            self.assertFalse(payload["audio_esc50_is_synthetic"])

            status = payload["subsystem_status"]
            self.assertEqual(
                status["visual_detection_on_device"],
                "not_measured_device_and_annotated_mobile_set_pending",
            )
            self.assertEqual(
                status["pose_estimation"],
                "pose_landmarker_lite_bundled_mobile_eval_pending",
            )
            self.assertEqual(
                status["audio_yamnet_classification"],
                "yamnet_521_bundled_mobile_eval_pending",
            )
            self.assertEqual(
                status["audio_vad"],
                "synthetic_dsp_verified_real_mobile_pending",
            )


if __name__ == "__main__":
    unittest.main()
