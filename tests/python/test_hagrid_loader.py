"""TDD: HaGRIDv2 annotation-to-JSONL converter.

The fixture below is a hand-built miniature annotation archive, not research
data. Expectations are literal values derived by hand.
"""

from __future__ import annotations

import json
import math
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_train.hagrid import prepare_hagrid_jsonl  # noqa: E402

TWO_HANDED = frozenset({"hand_heart"})


def points(base: float) -> list[list[float]]:
    return [[base + i, -base - i] for i in range(21)]


def entry(user: str, labels: list[str], landmarks: list) -> dict:
    return {
        "bboxes": [],
        "hand_landmarks": landmarks,
        "labels": labels,
        "meta": {},
        "united_bbox": None,
        "united_label": None,
        "user_id": user,
    }


def make_archive(path: Path) -> None:
    data = {
        "annotations/train/one.json": {
            "img1": entry("s1", ["one", "no_gesture"], [points(9.0), points(1.0)]),
            "img2": entry("s1", ["no_gesture", "one"], [points(1.0), points(9.0)]),
            "img3": entry("s2", ["one"], []),
            "img4": entry("s2", ["one"], [[[float("nan"), 0.0]] + points(0.0)[1:]]),
        },
        "annotations/train/fist.json": {
            "img5": entry("s3", ["fist"], [points(0.5)]),
        },
        "annotations/train/hand_heart.json": {
            "img6": entry("s4", ["hand_heart"], [points(0.25)]),
        },
        "annotations/test/one.json": {
            "img7": entry("s5", ["one"], [points(7.0)]),
        },
    }
    with zipfile.ZipFile(path, "w") as archive:
        for name, payload in data.items():
            archive.writestr(name, json.dumps(payload))


class HagridLoaderTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.zip_path = self.root / "ann.zip"
        make_archive(self.zip_path)
        self.output = self.root / "out.jsonl"

    def tearDown(self) -> None:
        self.temp.cleanup()

    def convert(self, **kwargs) -> object:
        return prepare_hagrid_jsonl(
            zip_path=self.zip_path,
            output_path=self.output,
            classes=("one", "fist"),
            two_handed_classes=TWO_HANDED,
            split="train",
            **kwargs,
        )

    def test_selects_the_hand_matching_the_gesture_label(self) -> None:
        self.convert()
        rows = [json.loads(line) for line in self.output.read_text().splitlines()]
        by_signer = {row["signer_id"]: row for row in rows}
        # img1 has 'one' first; img2 has 'one' second — both must use points(9.0).
        self.assertEqual(by_signer["s1"]["landmarks"][:2], [9.0, -9.0])
        self.assertEqual(len(by_signer["s1"]["landmarks"]), 42)

    def test_excludes_empty_and_non_finite_landmarks(self) -> None:
        stats = self.convert()
        self.assertEqual(stats.excluded.get("empty_landmarks"), 1)
        self.assertEqual(stats.excluded.get("non_finite"), 1)

    def test_skips_two_handed_classes_and_other_splits(self) -> None:
        stats = self.convert()
        signers = {json.loads(line)["signer_id"] for line in self.output.read_text().splitlines()}
        self.assertNotIn("s4", signers)  # two-handed class
        self.assertNotIn("s5", signers)  # test split
        self.assertEqual(stats.split_files_read, 2)

    def test_respects_per_class_and_per_signer_caps(self) -> None:
        stats = self.convert(max_per_class=1, max_per_signer_per_class=1)
        rows = [json.loads(line) for line in self.output.read_text().splitlines()]
        self.assertEqual(len(rows), 2)
        # fist: s3 written. one: img1 (s1) written, img2 (s1) blocked by the
        # per-signer cap before the per-class cap is considered.
        self.assertEqual(stats.excluded.get("class_cap", 0), 0)
        self.assertEqual(stats.excluded.get("signer_cap", 0), 1)

    def test_output_rows_use_the_documented_jsonl_fields(self) -> None:
        self.convert()
        for line in self.output.read_text().splitlines():
            row = json.loads(line)
            self.assertEqual(set(row), {"signer_id", "label", "landmarks"})
            self.assertTrue(math.isfinite(row["landmarks"][0]))


if __name__ == "__main__":
    unittest.main()
