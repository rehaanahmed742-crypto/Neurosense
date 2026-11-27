"""Hermetic unit tests for Step 7b ASL Citizen temporal pipeline & preparation helpers.

All datasets and ZIP64 archives created in this file are SYNTHETIC TEST FIXTURES.
No accuracy or metric from this file may be reported as a research result.
"""

from __future__ import annotations

import io
import json
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))
sys.path.insert(0, str(ROOT / "scripts"))

from neurosense_isl.landmarks import FEATURE_DIM, HandObservation  # noqa: E402
from neurosense_isl.pipeline import load_isl_config  # noqa: E402
from neurosense_isl.temporal_pipeline import (  # noqa: E402
    TEMPORAL_FEATURE_DIM,
    TEMPORAL_SCHEMA,
    load_temporal_isl_dataset,
    run_temporal_isl_experiment,
)
from prepare_asl_citizen import (  # noqa: E402
    ASL_CITIZEN_36_CLASSES,
    normalize_asl_citizen_gloss,
    parse_asl_citizen_splits,
    prepare_asl_citizen_dataset,
    verify_zero_participant_overlap,
)
from prepare_include50 import (  # noqa: E402
    read_remote_zip_central_directory,
    read_remote_zip_entry,
)


def _make_hand(wrist_x: float, wrist_y: float, scale: float = 1.0) -> list[tuple[float, float]]:
    return [(wrist_x + 0.01 * i * scale, wrist_y - 0.012 * i * scale) for i in range(21)]


def _build_synthetic_zip64_regions() -> tuple[int, list[tuple[int, bytes]], bytes, bytes]:
    """Build a synthetic sparse ZIP64 archive with >4 GiB 64-bit offsets and 0x0001 extra fields."""
    payload_64 = b"SYNTH_ZIP64_MP4_PAYLOAD_" * 40
    comp_64 = zlib.compressobj(level=6, wbits=-zlib.MAX_WBITS)
    deflated_64 = comp_64.compress(payload_64) + comp_64.flush()
    crc_64 = zlib.crc32(payload_64) & 0xFFFFFFFF

    payload_32 = b"SYNTH_32BIT_MP4_PAYLOAD_" * 20
    crc_32 = zlib.crc32(payload_32) & 0xFFFFFFFF

    name_64 = b"ASL_Citizen/videos/clip64.mp4"
    name_32 = b"ASL_Citizen/videos/clip32.mp4"

    # Place entry 1 at an offset well past 4 GiB to exercise 64-bit local_header_offset.
    offset_32 = 0x0000_0200
    lfh_32 = (
        struct.pack(
            "<IHHHHHIIIHH",
            0x04034B50,
            20,
            0x800,
            zipfile.ZIP_STORED,
            0,
            0,
            crc_32,
            len(payload_32),
            len(payload_32),
            len(name_32),
            0,
        )
        + name_32
        + payload_32
    )

    offset_64 = 0x1_0000_1000  # > 4 GiB
    lfh_64 = (
        struct.pack(
            "<IHHHHHIIIHH",
            0x04034B50,
            45,
            0x800,
            zipfile.ZIP_DEFLATED,
            0,
            0,
            crc_64,
            0xFFFFFFFF,
            0xFFFFFFFF,
            len(name_64),
            20,
        )
        + name_64
        + struct.pack("<HHQQ", 0x0001, 16, len(payload_64), len(deflated_64))
        + deflated_64
    )

    # Central directory placed past 4 GiB as well.
    cd_offset = 0x1_0000_8000
    cd_entry_32 = (
        struct.pack(
            "<IHHHHHHIIIHHHHHII",
            0x02014B50,
            45,
            20,
            0x800,
            zipfile.ZIP_STORED,
            0,
            0,
            crc_32,
            len(payload_32),
            len(payload_32),
            len(name_32),
            0,
            0,
            0,
            0,
            0,
            offset_32,
        )
        + name_32
    )

    extra_64 = struct.pack(
        "<HHQQQ",
        0x0001,
        24,
        len(payload_64),
        len(deflated_64),
        offset_64,
    )
    cd_entry_64 = (
        struct.pack(
            "<IHHHHHHIIIHHHHHII",
            0x02014B50,
            45,
            45,
            0x800,
            zipfile.ZIP_DEFLATED,
            0,
            0,
            crc_64,
            0xFFFFFFFF,
            0xFFFFFFFF,
            len(name_64),
            len(extra_64),
            0,
            0,
            0,
            0,
            0xFFFFFFFF,
        )
        + name_64
        + extra_64
    )
    cd_bytes = cd_entry_32 + cd_entry_64

    z64_eocd_offset = cd_offset + len(cd_bytes)
    z64_eocd = struct.pack(
        "<IQHHIIQQQQ",
        0x06064B50,
        44,
        45,
        45,
        0,
        0,
        2,
        2,
        len(cd_bytes),
        cd_offset,
    )
    z64_locator = struct.pack("<IIQI", 0x07064B50, 0, z64_eocd_offset, 1)
    eocd = struct.pack(
        "<IHHHHIIH",
        0x06054B50,
        0xFFFF,
        0xFFFF,
        0xFFFF,
        0xFFFF,
        0xFFFFFFFF,
        0xFFFFFFFF,
        0,
    )

    tail_blob = cd_bytes + z64_eocd + z64_locator + eocd
    total_size = cd_offset + len(tail_blob)
    regions = [
        (offset_32, lfh_32),
        (offset_64, lfh_64),
        (cd_offset, tail_blob),
    ]
    return total_size, regions, payload_32, payload_64


class Zip64RangeReaderTest(unittest.TestCase):
    def test_parses_zip64_eocd_and_0x0001_64bit_extra_fields(self) -> None:
        total_size, regions, payload_32, payload_64 = _build_synthetic_zip64_regions()

        def sparse_range_reader(start: int, end: int | None) -> tuple[bytes, int]:
            if start < 0 and end is None:
                req_start = max(0, total_size + start)
                req_end = total_size - 1
            else:
                assert end is not None and start >= 0 and end >= start
                req_start = start
                req_end = min(total_size - 1, end)

            length = req_end - req_start + 1
            out = bytearray(length)
            for reg_start, reg_bytes in regions:
                reg_end = reg_start + len(reg_bytes) - 1
                ov_start = max(req_start, reg_start)
                ov_end = min(req_end, reg_end)
                if ov_start <= ov_end:
                    out[ov_start - req_start : ov_end - req_start + 1] = reg_bytes[
                        ov_start - reg_start : ov_end - reg_start + 1
                    ]
            return bytes(out), total_size

        entries, reported_size = read_remote_zip_central_directory(sparse_range_reader)
        self.assertEqual(reported_size, total_size)
        self.assertEqual(len(entries), 2)

        e32, e64 = entries
        self.assertEqual(e32.filename, "ASL_Citizen/videos/clip32.mp4")
        self.assertEqual(e32.local_header_offset, 0x0000_0200)
        self.assertEqual(e32.file_size, len(payload_32))

        self.assertEqual(e64.filename, "ASL_Citizen/videos/clip64.mp4")
        self.assertEqual(e64.local_header_offset, 0x1_0000_1000)
        self.assertEqual(e64.file_size, len(payload_64))

        self.assertEqual(read_remote_zip_entry(sparse_range_reader, e32, total_size), payload_32)
        self.assertEqual(read_remote_zip_entry(sparse_range_reader, e64, total_size), payload_64)


class AslCitizenSplitsAndGlossTest(unittest.TestCase):
    def test_36_classes_and_gloss_normalization(self) -> None:
        self.assertEqual(len(ASL_CITIZEN_36_CLASSES), 36)
        self.assertEqual(len(set(ASL_CITIZEN_36_CLASSES)), 36)

        self.assertEqual(normalize_asl_citizen_gloss("DOCTOR1"), "DOCTOR")
        self.assertEqual(normalize_asl_citizen_gloss("doctor"), "DOCTOR")
        self.assertEqual(normalize_asl_citizen_gloss("EAT1"), "EAT")
        self.assertEqual(normalize_asl_citizen_gloss("DRINK1"), "DRINK")
        self.assertEqual(normalize_asl_citizen_gloss("HOSPITAL1"), "HOSPITAL")
        self.assertEqual(normalize_asl_citizen_gloss("CALL1"), "CALL")
        self.assertEqual(normalize_asl_citizen_gloss("WHAT1"), "WHAT")
        self.assertEqual(normalize_asl_citizen_gloss("WANT1"), "WANT")
        self.assertEqual(normalize_asl_citizen_gloss("thank you"), "THANKYOU")
        self.assertEqual(normalize_asl_citizen_gloss("THANK_YOU"), "THANKYOU")
        self.assertIsNone(normalize_asl_citizen_gloss("DOCTOR2"))
        self.assertIsNone(normalize_asl_citizen_gloss("UNCURATED_SIGN"))

    def test_zero_participant_overlap_verification_rejects_leakage(self) -> None:
        verify_zero_participant_overlap(
            {"train": {"P01", "P02"}, "val": {"P03"}, "test": {"P04"}}
        )
        with self.assertRaises(ValueError) as ctx:
            verify_zero_participant_overlap(
                {"train": {"P01", "P02"}, "val": {"P02", "P03"}, "test": {"P04"}}
            )
        self.assertIn("P02", str(ctx.exception))

        with tempfile.TemporaryDirectory() as tmp:
            splits_dir = Path(tmp)
            (splits_dir / "train.csv").write_text(
                "Participant ID,Video file,Gloss,ASL-LEX Code\n"
                "P01,001-DOCTOR1.mp4,DOCTOR1,A1\n",
                encoding="utf-8",
            )
            (splits_dir / "val.csv").write_text(
                "Participant ID,Video file,Gloss,ASL-LEX Code\n"
                "P01,002-HELP.mp4,HELP,A2\n",
                encoding="utf-8",
            )
            (splits_dir / "test.csv").write_text(
                "Participant ID,Video file,Gloss,ASL-LEX Code\n"
                "P03,003-WATER.mp4,WATER,A3\n",
                encoding="utf-8",
            )
            with self.assertRaises(ValueError):
                parse_asl_citizen_splits(splits_dir)


class AslCitizenPreparationPipelineTest(unittest.TestCase):
    def _build_synthetic_asl_citizen_zip(self) -> tuple[bytes, dict[str, bytes]]:
        train_csv = (
            "Participant ID,Video file,Gloss,ASL-LEX Code\n"
            "P_TRAIN_1,vid_doc.mp4,DOCTOR1,L_DOC\n"
            "P_TRAIN_2,vid_ignore.mp4,PINEAPPLE,L_PINE\n"
            "P_TRAIN_1,vid_eat.mp4,EAT1,L_EAT\n"
        )
        val_csv = (
            "Participant ID,Video file,Gloss,ASL-LEX Code\n"
            "P_VAL_1,vid_help.mp4,HELP,L_HELP\n"
        )
        test_csv = (
            "Participant ID,Video file,Gloss,ASL-LEX Code\n"
            "P_TEST_1,vid_water.mp4,WATER,L_WATER\n"
        )
        clips = {
            "vid_doc.mp4": b"FAKE_MP4_DOCTOR1_" * 30,
            "vid_eat.mp4": b"FAKE_MP4_EAT1_" * 30,
            "vid_help.mp4": b"FAKE_MP4_HELP_" * 30,
            "vid_water.mp4": b"FAKE_MP4_WATER_" * 30,
            "vid_ignore.mp4": b"FAKE_MP4_UNCURATED_" * 30,
        }

        buf = io.BytesIO()
        with zipfile.ZipFile(buf, "w") as zf:
            zf.writestr("ASL_Citizen/use.txt", "Microsoft Research License Terms")
            zf.writestr("ASL_Citizen/splits/train.csv", train_csv)
            zf.writestr("ASL_Citizen/splits/val.csv", val_csv)
            zf.writestr("ASL_Citizen/splits/test.csv", test_csv)
            for fname, payload in clips.items():
                zf.writestr(f"ASL_Citizen/videos/{fname}", payload, compress_type=zipfile.ZIP_DEFLATED)
        return buf.getvalue(), clips

    def test_plan_only_stream_resume_temp_cleanup_and_dataset_validation(self) -> None:
        zip_bytes, clips = self._build_synthetic_asl_citizen_zip()
        range_calls: list[tuple[int, int | None]] = []

        def range_reader_factory(_url: str):
            def _reader(start: int, end: int | None) -> tuple[bytes, int]:
                range_calls.append((start, end))
                total = len(zip_bytes)
                if start < 0 and end is None:
                    return zip_bytes[max(0, total + start) :], total
                assert end is not None and start >= 0 and end >= start
                return zip_bytes[start : end + 1], total

            return _reader

        observed_temp_paths: list[Path] = []
        observed_payloads: list[bytes] = []

        def fake_extractor(video_path: Path) -> list[list[HandObservation]]:
            self.assertTrue(video_path.is_file())
            self.assertEqual(video_path.suffix, ".mp4")
            observed_temp_paths.append(video_path)
            observed_payloads.append(video_path.read_bytes())
            return [[HandObservation("right", _make_hand(0.3, 0.6))]] * 4

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            raw_dir = root / "raw"
            output_path = root / "processed" / "asl_citizen_temporal.jsonl"
            stats_path = root / "docs" / "asl_citizen_preparation_stats.json"

            # 1. --plan-only with streaming mock fetches CD + 3 split CSVs only
            plan = prepare_asl_citizen_dataset(
                raw_dir=raw_dir,
                output_path=output_path,
                stats_path=stats_path,
                landmarker_model=root / "unused.task",
                stream_zip=True,
                plan_only=True,
                range_reader_factory=range_reader_factory,
            )
            self.assertEqual(plan["status"], "plan_only")
            self.assertEqual(plan["num_classes"], 36)
            self.assertEqual(plan["expected_entries"], 4)
            self.assertEqual(plan["matched_archive_videos"], 4)
            self.assertTrue(plan["participants"]["zero_signer_overlap_verified"])
            self.assertFalse(output_path.exists())
            self.assertEqual(observed_temp_paths, [])

            # 2. Stream first 2 videos with --max-videos 2
            range_calls.clear()
            summary1 = prepare_asl_citizen_dataset(
                raw_dir=raw_dir,
                output_path=output_path,
                stats_path=stats_path,
                landmarker_model=root / "unused.task",
                stream_zip=True,
                resume=False,
                max_videos=2,
                download_workers=6,
                frame_extractor=fake_extractor,
                range_reader_factory=range_reader_factory,
            )
            self.assertEqual(summary1["written"], 2)
            self.assertEqual(summary1["resumed_existing"], 0)
            self.assertEqual(summary1["raw_videos_retained"], 0)
            self.assertEqual(observed_payloads, [clips["vid_doc.mp4"], clips["vid_eat.mp4"]])
            # Every temporary clip must be unlinked immediately
            self.assertTrue(all(not p.exists() for p in observed_temp_paths))

            # 3. --resume appends the remaining 2 clips (val + test) without duplicating first 2
            observed_payloads.clear()
            observed_temp_paths.clear()
            range_calls.clear()
            summary2 = prepare_asl_citizen_dataset(
                raw_dir=raw_dir,
                output_path=output_path,
                stats_path=stats_path,
                landmarker_model=root / "unused.task",
                stream_zip=True,
                resume=True,
                download_workers=6,
                frame_extractor=fake_extractor,
                range_reader_factory=range_reader_factory,
            )
            self.assertEqual(summary2["resumed_existing"], 2)
            self.assertEqual(summary2["written"], 2)
            self.assertEqual(summary2["total_written"], 4)
            self.assertEqual(observed_payloads, [clips["vid_help.mp4"], clips["vid_water.mp4"]])
            self.assertTrue(all(not p.exists() for p in observed_temp_paths))

            # 4. Third run with --resume makes zero HTTP Range requests
            range_calls.clear()
            observed_payloads.clear()
            summary3 = prepare_asl_citizen_dataset(
                raw_dir=raw_dir,
                output_path=output_path,
                stats_path=stats_path,
                landmarker_model=root / "unused.task",
                stream_zip=True,
                resume=True,
                download_workers=6,
                frame_extractor=fake_extractor,
                range_reader_factory=range_reader_factory,
            )
            self.assertEqual(summary3["resumed_existing"], 4)
            self.assertEqual(summary3["written"], 0)
            self.assertEqual(summary3["total_written"], 4)
            self.assertEqual(range_calls, [])

            # Validate written JSONL rows against temporal_pipeline loader & stats JSON
            rows = [
                json.loads(line)
                for line in output_path.read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]
            self.assertEqual(len(rows), 4)
            self.assertEqual(
                [r["label"] for r in rows],
                ["DOCTOR", "EAT", "HELP", "WATER"],
            )
            self.assertEqual(
                [r["signer_id"] for r in rows],
                ["P_TRAIN_1", "P_TRAIN_1", "P_VAL_1", "P_TEST_1"],
            )
            self.assertEqual(
                [r["official_split"] for r in rows],
                ["train", "train", "val", "test"],
            )
            for row in rows:
                self.assertEqual(row["schema"], TEMPORAL_SCHEMA)
                self.assertEqual(row["feature_schema"], TEMPORAL_SCHEMA)
                self.assertEqual(len(row["landmarks"]), TEMPORAL_FEATURE_DIM)
                self.assertEqual(
                    row["landmarks"][: 26 * FEATURE_DIM],
                    [0.0] * (26 * FEATURE_DIM),
                )
                self.assertEqual(row["landmarks"][26 * FEATURE_DIM + 85], 1.0)

            cfg = load_isl_config(ROOT / "research/experiments/asl_citizen_temporal.json")
            ds_cfg = dict(cfg.dataset)
            ds_cfg["path"] = str(output_path)
            loaded = load_temporal_isl_dataset(ds_cfg, root=root)
            self.assertEqual(len(loaded), 4)

            written_stats = json.loads(stats_path.read_text(encoding="utf-8"))
            self.assertTrue(written_stats["participants"]["zero_signer_overlap_verified"])
            self.assertEqual(written_stats["total_written"], 4)

    def test_local_zip_mode_extracts_and_deletes_temp_clips(self) -> None:
        zip_bytes, _ = self._build_synthetic_asl_citizen_zip()
        observed_paths: list[Path] = []

        def fake_extractor(video_path: Path) -> list[list[HandObservation]]:
            observed_paths.append(video_path)
            return [[HandObservation("left", _make_hand(0.2, 0.7))]] * 2

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            local_zip = root / "ASL_Citizen.zip"
            local_zip.write_bytes(zip_bytes)
            output_path = root / "out.jsonl"
            stats_path = root / "stats.json"

            summary = prepare_asl_citizen_dataset(
                raw_dir=root / "raw",
                output_path=output_path,
                stats_path=stats_path,
                landmarker_model=root / "unused.task",
                local_zip=local_zip,
                frame_extractor=fake_extractor,
            )
            self.assertEqual(summary["mode"], "local_zip")
            self.assertEqual(summary["written"], 4)
            self.assertTrue(all(not p.exists() for p in observed_paths))
            self.assertEqual(list(root.glob("*.mp4")), [])


class AslCitizenExperimentConfigTest(unittest.TestCase):
    def test_config_schema_and_no_dataset_cli_behavior(self) -> None:
        config_path = ROOT / "research" / "experiments" / "asl_citizen_temporal.json"
        config = load_isl_config(config_path)
        self.assertEqual(config.experiment_id, "asl-citizen-daily-temporal-v1")
        self.assertEqual(config.model["model_version"], "asl-temporal-seq-v1")
        self.assertEqual(config.model["input_size"], TEMPORAL_FEATURE_DIM)
        self.assertEqual(config.dataset["path"], "datasets/processed/asl_citizen_temporal.jsonl")
        self.assertEqual(config.dataset["schema"], TEMPORAL_SCHEMA)
        self.assertIn("MSRLA", config.dataset["source"])

        with tempfile.TemporaryDirectory() as tmp:
            tmp_root = Path(tmp)
            result = run_temporal_isl_experiment(config, tmp_root)
            self.assertEqual(result.status, "no_dataset")
            self.assertIsNone(result.model)
            self.assertFalse((tmp_root / config.output["model_path"]).exists())
            self.assertFalse((tmp_root / config.output["report_path"]).exists())

            for cmd in ("validate", "run"):
                proc = subprocess.run(
                    [
                        sys.executable,
                        "-m",
                        "neurosense_isl.temporal_pipeline",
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


if __name__ == "__main__":
    unittest.main()
