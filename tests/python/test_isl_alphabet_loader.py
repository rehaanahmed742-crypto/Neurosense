"""Unit tests for the Singh et al. 2022 ISL Alphabet & Digits ZIP loader.

Uses miniature in-memory/tempdir ZIP fixtures and mocked landmark extractors
(no dataset download or MediaPipe runtime required).
"""

from __future__ import annotations

import json
import math
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_isl.landmarks import FEATURE_DIM, FEATURE_SCHEMA, HandObservation  # noqa: E402
from neurosense_isl.pipeline import load_isl_config, load_isl_dataset, signer_video_split  # noqa: E402
from neurosense_isl.singh_loader import (  # noqa: E402
    classify_singh_member_path,
    normalize_singh_label,
    parse_singh_member_path,
    prepare_singh_isl_jsonl,
)


def _hand_points(offset_x: float, offset_y: float) -> list[tuple[float, float]]:
    return [(offset_x + 0.01 * i, offset_y + 0.005 * i) for i in range(21)]


class SinghPathAndLabelParsingTest(unittest.TestCase):
    def test_e1_e2_and_9a_9b_mapping_and_english_digits(self) -> None:
        self.assertEqual(normalize_singh_label("E1"), "E")
        self.assertEqual(normalize_singh_label("e2"), "E")
        self.assertEqual(normalize_singh_label("E"), "E")
        self.assertEqual(normalize_singh_label("9a"), "9")
        self.assertEqual(normalize_singh_label("9B"), "9")
        self.assertEqual(normalize_singh_label("9"), "9")
        self.assertEqual(normalize_singh_label("a"), "A")
        self.assertEqual(normalize_singh_label("0"), "0")

    def test_hindi_filtering_default_and_opt_in(self) -> None:
        self.assertIsNone(normalize_singh_label("ka"))
        self.assertIsNone(normalize_singh_label("kha"))
        self.assertEqual(normalize_singh_label("ka", include_hindi=True), "ka")

        hindi_path = "ISL_Dataset/Adults/Full Sleeves/ka/ka (1).jpg"
        info_default, reason_default = classify_singh_member_path(hindi_path, include_hindi=False)
        self.assertIsNone(info_default)
        self.assertEqual(reason_default, "hindi_or_unsupported_label")

        info_hindi = parse_singh_member_path(hindi_path, include_hindi=True)
        self.assertIsNotNone(info_hindi)
        assert info_hindi is not None
        self.assertEqual(info_hindi.label, "ka")
        self.assertEqual(info_hindi.cohort, "Adults_Full_Sleeves")
        self.assertEqual(info_hindi.signer_id, "Adults_Full_Sleeves")

    def test_parses_singh_member_paths_and_skips_metadata(self) -> None:
        info = parse_singh_member_path("Singh2022/Adults/Full Sleeves/E1/E1 (12).jpg")
        self.assertIsNotNone(info)
        assert info is not None
        self.assertEqual(info.age_group, "Adults")
        self.assertEqual(info.sleeve_type, "Full_Sleeves")
        self.assertEqual(info.cohort, "Adults_Full_Sleeves")
        self.assertEqual(info.signer_id, "Adults_Full_Sleeves")
        self.assertEqual(info.raw_label, "E1")
        self.assertEqual(info.label, "E")
        self.assertEqual(info.filename, "E1 (12).jpg")

        self.assertIsNone(parse_singh_member_path("__MACOSX/Adults/Full Sleeves/A/._A (1).jpg"))
        self.assertIsNone(parse_singh_member_path("Adults/Full Sleeves/A/"))
        self.assertIsNone(parse_singh_member_path("Adults/Full Sleeves/A/readme.txt"))
        self.assertIsNone(parse_singh_member_path("A/A (1).jpg"))

        real_alpha = parse_singh_member_path(
            "Static gestures of Indian Sign Language (ISL) for English Alphabet, Hindi Vowels and Numerals/"
            "ISL Images/1. Kids ISL images/Kids ISL images in Full Sleeves/English Alphabet/E1/E1 (12).jpg"
        )
        self.assertIsNotNone(real_alpha)
        assert real_alpha is not None
        self.assertEqual(real_alpha.age_group, "1_Kids_ISL_images")
        self.assertEqual(real_alpha.sleeve_type, "Kids_ISL_images_in_Full_Sleeves")
        self.assertEqual(real_alpha.label, "E")

        real_num = parse_singh_member_path(
            "Static gestures of Indian Sign Language (ISL) for English Alphabet, Hindi Vowels and Numerals/"
            "ISL Images/2. Teenagers ISL Images/Teenagers ISL images in Half Sleeves/Numerals/9a/9a (5).jpg"
        )
        self.assertIsNotNone(real_num)
        assert real_num is not None
        self.assertEqual(real_num.cohort, "2_Teenagers_ISL_Images_Teenagers_ISL_images_in_Half_Sleeves")
        self.assertEqual(real_num.label, "9")


class SinghPreparationTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.zip_path = self.root / "singh_fixture.zip"
        self.output_path = self.root / "out.jsonl"

    def tearDown(self) -> None:
        self.temp.cleanup()

    def _build_fixture_zip(self, entries: dict[str, bytes]) -> None:
        with zipfile.ZipFile(self.zip_path, "w") as archive:
            for member_path, payload in entries.items():
                archive.writestr(member_path, payload)

    def test_zero_hand_and_decode_failures_filtered_and_jsonl_loads_in_pipeline(self) -> None:
        cohorts = [
            ("Adults", "Full Sleeves"),
            ("Adults", "Half Sleeves"),
            ("Children", "Full Sleeves"),
            ("Children", "Half Sleeves"),
        ]
        entries: dict[str, bytes] = {
            "__MACOSX/Adults/Full Sleeves/A/._A (1).jpg": b"junk",
            "Adults/Full Sleeves/ka/ka (1).jpg": b"hindi",
            "Adults/Full Sleeves/A/A (zero).jpg": b"ZERO",
            "Adults/Full Sleeves/A/A (bad).jpg": b"BAD",
        }
        for age, sleeve in cohorts:
            entries[f"ISL/{age}/{sleeve}/E1/E1 (1).jpg"] = b"TWO_HANDS"
            entries[f"ISL/{age}/{sleeve}/9a/9a (1).jpg"] = b"ONE_HAND"
            entries[f"ISL/{age}/{sleeve}/A/A (1).jpg"] = b"TWO_HANDS"
        self._build_fixture_zip(entries)

        def fake_extractor(image_bytes: bytes, _member: str) -> list[HandObservation] | None:
            if image_bytes == b"BAD":
                return None
            if image_bytes == b"ZERO":
                return []
            if image_bytes == b"ONE_HAND":
                return [HandObservation("right", _hand_points(0.6, 0.4))]
            return [
                HandObservation("left", _hand_points(0.2, 0.5)),
                HandObservation("right", _hand_points(0.7, 0.5)),
            ]

        stats = prepare_singh_isl_jsonl(
            self.zip_path,
            self.output_path,
            max_per_class=10,
            include_hindi=False,
            extractor=fake_extractor,
        )

        self.assertEqual(stats.written, 12)
        self.assertEqual(stats.excluded.get("macos_metadata"), 1)
        self.assertEqual(stats.excluded.get("hindi_or_unsupported_label"), 1)
        self.assertEqual(stats.excluded.get("no_hands_detected"), 1)
        self.assertEqual(stats.excluded.get("image_decode_failed"), 1)
        self.assertEqual(stats.per_class_counts, {"9": 4, "A": 4, "E": 4})
        self.assertEqual(stats.raw_labels_mapped, {"9a": "9", "E1": "E"})

        rows = [json.loads(line) for line in self.output_path.read_text(encoding="utf-8").splitlines()]
        self.assertEqual(len(rows), 12)
        for row in rows:
            self.assertEqual(
                set(row.keys()),
                {"landmarks", "label", "signer_id", "video_id", "schema", "source_path"},
            )
            self.assertEqual(row["schema"], FEATURE_SCHEMA)
            self.assertEqual(len(row["landmarks"]), FEATURE_DIM)
            self.assertTrue(all(math.isfinite(v) for v in row["landmarks"]))

        # Verify pipeline's dataset loader and signer/video split accept the output directly.
        config = load_isl_config(ROOT / "research" / "experiments" / "isl_alphabet_baseline.json")
        dataset_cfg = dict(config.dataset)
        dataset_cfg["path"] = str(self.output_path)
        samples = load_isl_dataset(dataset_cfg)
        self.assertEqual(len(samples), 12)
        split = signer_video_split(samples, 0.5, 0.25, 0.25, seed=42)
        self.assertEqual(
            len(split.train) + len(split.val) + len(split.test),
            12,
        )
        train_signers = {s.signer_id for s in split.train}
        val_signers = {s.signer_id for s in split.val}
        test_signers = {s.signer_id for s in split.test}
        self.assertTrue(train_signers.isdisjoint(val_signers))
        self.assertTrue(train_signers.isdisjoint(test_signers))
        self.assertTrue(val_signers.isdisjoint(test_signers))

    def test_balanced_cohort_sampling_and_caps(self) -> None:
        cohorts = [
            ("Adults", "Full Sleeves"),
            ("Adults", "Half Sleeves"),
            ("Children", "Full Sleeves"),
            ("Children", "Half Sleeves"),
        ]
        entries: dict[str, bytes] = {}
        for age, sleeve in cohorts:
            for idx in range(5):
                entries[f"{age}/{sleeve}/E1/E1 ({idx}).jpg"] = b"OK"
                entries[f"{age}/{sleeve}/E2/E2 ({idx}).jpg"] = b"OK"
        self._build_fixture_zip(entries)

        def fake_extractor(_image_bytes: bytes, _member: str) -> list[HandObservation]:
            return [HandObservation("left", _hand_points(0.25, 0.5))]

        # Round-robin across 4 cohorts with max_per_class=8 must yield 2 per cohort.
        stats = prepare_singh_isl_jsonl(
            self.zip_path,
            self.output_path,
            max_per_class=8,
            extractor=fake_extractor,
        )
        self.assertEqual(stats.written, 8)
        self.assertEqual(stats.excluded.get("class_cap"), 32)
        self.assertEqual(
            stats.per_cohort_counts,
            {
                "Adults_Full_Sleeves": 2,
                "Adults_Half_Sleeves": 2,
                "Children_Full_Sleeves": 2,
                "Children_Half_Sleeves": 2,
            },
        )

        # Explicit max_per_cohort_per_class=1 caps each cohort at 1 (4 total).
        capped_out = self.root / "capped.jsonl"
        capped_stats = prepare_singh_isl_jsonl(
            self.zip_path,
            capped_out,
            max_per_class=8,
            max_per_cohort_per_class=1,
            extractor=fake_extractor,
        )
        self.assertEqual(capped_stats.written, 4)
        self.assertEqual(capped_stats.excluded.get("cohort_cap"), 36)

    def test_include_hindi_flag_and_experiment_config_alignment(self) -> None:
        entries = {
            "Adults/Full Sleeves/ka/ka (1).jpg": b"OK",
            "Adults/Full Sleeves/A/A (1).jpg": b"OK",
        }
        self._build_fixture_zip(entries)

        def fake_extractor(_image_bytes: bytes, _member: str) -> list[HandObservation]:
            return [HandObservation("right", _hand_points(0.7, 0.5))]

        stats = prepare_singh_isl_jsonl(
            self.zip_path,
            self.output_path,
            include_hindi=True,
            extractor=fake_extractor,
        )
        self.assertEqual(stats.per_class_counts, {"A": 1, "ka": 1})

        config = load_isl_config(ROOT / "research" / "experiments" / "isl_alphabet_baseline.json")
        self.assertEqual(config.model["model_version"], "isl-bimanual-mlp-v1")
        self.assertEqual(config.output["model_path"], "models/manifests/isl-bimanual-mlp-v1.json")
        self.assertEqual(config.output["report_path"], "research/evaluation/isl-bimanual-mlp-v1.json")

    def test_cli_exits_cleanly_when_archive_missing(self) -> None:
        proc = subprocess.run(
            [
                sys.executable,
                str(ROOT / "scripts" / "prepare_isl_alphabet.py"),
                "--archive",
                str(self.root / "missing.zip"),
                "--output",
                str(self.output_path),
            ],
            cwd=str(ROOT),
            env={"PYTHONPATH": str(ROOT / "engines" / "python")},
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 1)
        self.assertIn("[no_archive]", proc.stderr)
        self.assertFalse(self.output_path.exists())


if __name__ == "__main__":
    unittest.main()
