"""Unit tests for Step 7 temporal ISL pipeline and INCLUDE-50 preparation helpers.

All datasets created in this file are SYNTHETIC TEST FIXTURES. No accuracy or
metric from this file may be reported as a research result.
"""

from __future__ import annotations

import io
import json
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))
sys.path.insert(0, str(ROOT / "scripts"))

from neurosense_isl.landmarks import FEATURE_DIM, HandObservation  # noqa: E402
from neurosense_isl.pipeline import load_isl_config  # noqa: E402
from neurosense_isl.temporal_pipeline import (  # noqa: E402
    TEMPORAL_FEATURE_DIM,
    TEMPORAL_FRAMES,
    TEMPORAL_SCHEMA,
    TemporalIslSample,
    _model_numpy_params,
    _predict_temporal_mlp_numpy,
    load_temporal_isl_dataset,
    run_temporal_isl_experiment,
    split_temporal_samples,
    uniform_sample_indices,
)
from neurosense_nn import from_json  # noqa: E402
from prepare_include50 import (  # noqa: E402
    extract_video_temporal_features,
    normalize_include50_label,
    parse_include50_splits,
    prepare_include50_dataset,
    read_remote_zip_central_directory,
    read_remote_zip_entry,
    required_zenodo_zips,
)


def _make_hand(wrist_x: float, wrist_y: float, scale: float = 1.0) -> list[tuple[float, float]]:
    return [(wrist_x + 0.01 * i * scale, wrist_y - 0.012 * i * scale) for i in range(21)]


class UniformSampleIndicesTest(unittest.TestCase):
    def test_empty_shorter_exact_and_longer(self) -> None:
        self.assertEqual(uniform_sample_indices(0, 30), [])
        self.assertEqual(uniform_sample_indices(1, 30), [0])
        self.assertEqual(uniform_sample_indices(10, 30), list(range(10)))
        self.assertEqual(uniform_sample_indices(29, 30), list(range(29)))
        self.assertEqual(uniform_sample_indices(30, 30), list(range(30)))

        longer = uniform_sample_indices(60, 30)
        self.assertEqual(len(longer), 30)
        self.assertEqual(longer[0], 0)
        self.assertEqual(longer[-1], 59)
        self.assertTrue(all(a < b for a, b in zip(longer, longer[1:])))
        self.assertEqual(longer, uniform_sample_indices(60, 30))

        just_over = uniform_sample_indices(31, 30)
        self.assertEqual(len(just_over), 30)
        self.assertEqual(just_over[0], 0)
        self.assertEqual(just_over[-1], 30)
        self.assertTrue(all(a < b for a, b in zip(just_over, just_over[1:])))

    def test_invalid_arguments_raise(self) -> None:
        with self.assertRaises(ValueError):
            uniform_sample_indices(-1, 30)
        with self.assertRaises(ValueError):
            uniform_sample_indices(10, 0)
        with self.assertRaises(ValueError):
            uniform_sample_indices(True, 30)  # type: ignore[arg-type]


class PrepareInclude50HelpersTest(unittest.TestCase):
    def test_extract_video_temporal_features_sampling_and_padding(self) -> None:
        def _frame(val: float) -> list[HandObservation]:
            return [HandObservation("left", _make_hand(0.2 + 0.001 * val, 0.7))]

        # 0 frames -> 2790 zeros
        zero_vec = extract_video_temporal_features("fake.mov", lambda _p: [], target_frames=30)
        self.assertEqual(len(zero_vec), TEMPORAL_FEATURE_DIM)
        self.assertEqual(zero_vec, [0.0] * TEMPORAL_FEATURE_DIM)

        # Shorter than 30 (5 frames) -> left-padded with 25 zero frames
        short_vec = extract_video_temporal_features(
            "fake_short.mov",
            lambda _p: [_frame(i) for i in range(5)],
            target_frames=30,
        )
        self.assertEqual(len(short_vec), TEMPORAL_FEATURE_DIM)
        self.assertEqual(short_vec[: 25 * FEATURE_DIM], [0.0] * (25 * FEATURE_DIM))
        self.assertEqual(short_vec[25 * FEATURE_DIM + 84], 1.0)  # left_present in frame 25

        # Exact 30 frames -> no padding
        exact_vec = extract_video_temporal_features(
            "fake_exact.mov",
            lambda _p: [_frame(i) for i in range(30)],
            target_frames=30,
        )
        self.assertEqual(len(exact_vec), TEMPORAL_FEATURE_DIM)
        self.assertEqual(exact_vec[84], 1.0)
        self.assertAlmostEqual(exact_vec[29 * FEATURE_DIM], 0.2 + 0.001 * 29, places=6)

        # Longer than 30 (60 frames) -> uniform resampling preserves endpoints
        long_vec = extract_video_temporal_features(
            "fake_long.mov",
            lambda _p: [_frame(i) for i in range(60)],
            target_frames=30,
        )
        self.assertEqual(len(long_vec), TEMPORAL_FEATURE_DIM)
        self.assertAlmostEqual(long_vec[0], 0.2, places=6)
        self.assertAlmostEqual(long_vec[29 * FEATURE_DIM], 0.2 + 0.001 * 59, places=6)

    def test_split_parsing_and_zenodo_zip_selection(self) -> None:
        self.assertEqual(normalize_include50_label("28. Store or Shop"), "storeorshop")
        self.assertEqual(normalize_include50_label("54. Cell phone"), "cellphone")

        with tempfile.TemporaryDirectory() as tmp:
            raw_dir = Path(tmp)
            (raw_dir / "label_map_include50.json").write_text(
                json.dumps({"court": 0, "hello": 1, "bird": 2}),
                encoding="utf-8",
            )
            (raw_dir / "include50_train.txt").write_text(
                "Places/23. Court/MVI_3612.MOV\n",
                encoding="utf-8",
            )
            (raw_dir / "include50_val.txt").write_text(
                "Greetings/48. Hello/MVI_0089.MOV\n",
                encoding="utf-8",
            )
            (raw_dir / "include50_test.txt").write_text(
                "Animals/4. Bird/MVI_3040.MOV\n",
                encoding="utf-8",
            )
            entries, label_map = parse_include50_splits(raw_dir)
            self.assertEqual(len(entries), 3)
            self.assertEqual(len(label_map), 3)
            self.assertEqual([e.official_split for e in entries], ["train", "val", "test"])

            zips = required_zenodo_zips(entries)
            self.assertIn("Places_1of4.zip", zips)
            self.assertIn("Greetings_2of2.zip", zips)
            self.assertIn("Animals_1of2.zip", zips)
            self.assertEqual(len(zips), 8)  # 4 Places + 2 Greetings + 2 Animals

    def test_http_range_zip_central_directory_and_entry_extraction(self) -> None:
        buf = io.BytesIO()
        stored_payload = b"STORED_MOV_BYTES_" + (b"ABC123" * 200)
        deflated_payload = b"DEFLATED_MOV_BYTES_" + (b"XYZ789" * 500)
        unmatched_payload = b"SHOULD_NOT_BE_FETCHED_" * 300

        with zipfile.ZipFile(buf, "w") as zf:
            zf.comment = b"synthetic-zip-comment"
            zf.writestr(
                "Seasons/1. Summer/MVI_0001.MOV",
                stored_payload,
                compress_type=zipfile.ZIP_STORED,
            )
            zf.writestr(
                "Seasons/2. Winter/MVI_0002.MOV",
                deflated_payload,
                compress_type=zipfile.ZIP_DEFLATED,
            )
            zf.writestr(
                "Seasons/99. Unmatched/SKIP_ME.MOV",
                unmatched_payload,
                compress_type=zipfile.ZIP_DEFLATED,
            )

        zip_bytes = buf.getvalue()
        range_calls: list[tuple[int, int | None]] = []

        def mock_range_reader(start: int, end: int | None) -> tuple[bytes, int]:
            range_calls.append((start, end))
            total = len(zip_bytes)
            if start < 0 and end is None:
                return zip_bytes[max(0, total + start) :], total
            assert end is not None and start >= 0 and end >= start
            return zip_bytes[start : end + 1], total

        remote_entries, total_size = read_remote_zip_central_directory(mock_range_reader)
        self.assertEqual(total_size, len(zip_bytes))
        self.assertEqual(
            [e.filename for e in remote_entries],
            [
                "Seasons/1. Summer/MVI_0001.MOV",
                "Seasons/2. Winter/MVI_0002.MOV",
                "Seasons/99. Unmatched/SKIP_ME.MOV",
            ],
        )
        self.assertEqual(remote_entries[0].compress_type, zipfile.ZIP_STORED)
        self.assertEqual(remote_entries[1].compress_type, zipfile.ZIP_DEFLATED)

        extracted_stored = read_remote_zip_entry(mock_range_reader, remote_entries[0], total_size)
        extracted_deflated = read_remote_zip_entry(mock_range_reader, remote_entries[1], total_size)
        self.assertEqual(extracted_stored, stored_payload)
        self.assertEqual(extracted_deflated, deflated_payload)
        self.assertEqual(len(range_calls), 3)  # 1 tail fetch + 2 matched entry fetches

    def test_stream_zenodo_and_resume_skipping(self) -> None:
        buf = io.BytesIO()
        clip_a = b"CLIP_A_STORED_PAYLOAD_" * 40
        clip_b = b"CLIP_B_DEFLATED_PAYLOAD_" * 60
        clip_unused = b"UNUSED_CLIP_" * 50

        with zipfile.ZipFile(buf, "w") as zf:
            zf.writestr(
                "Seasons/1. Summer/MVI_0001.MOV",
                clip_a,
                compress_type=zipfile.ZIP_STORED,
            )
            zf.writestr(
                "Seasons/2. Winter/MVI_0002.MOV",
                clip_b,
                compress_type=zipfile.ZIP_DEFLATED,
            )
            zf.writestr(
                "Seasons/3. Monsoon/MVI_9999.MOV",
                clip_unused,
                compress_type=zipfile.ZIP_DEFLATED,
            )

        zip_bytes = buf.getvalue()
        requests_by_zip: dict[str, list[tuple[int, int | None]]] = {}

        def range_reader_factory(zip_name: str):
            calls = requests_by_zip.setdefault(zip_name, [])

            def _reader(start: int, end: int | None) -> tuple[bytes, int]:
                calls.append((start, end))
                total = len(zip_bytes)
                if start < 0 and end is None:
                    return zip_bytes[max(0, total + start) :], total
                assert end is not None and start >= 0 and end >= start
                return zip_bytes[start : end + 1], total

            return _reader

        seen_payloads: list[bytes] = []

        def fake_extractor(video_path: Path) -> list[list[HandObservation]]:
            seen_payloads.append(video_path.read_bytes())
            return [[HandObservation("left", _make_hand(0.25, 0.7))]] * 3

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            raw_dir = root / "raw"
            raw_dir.mkdir()
            (raw_dir / "label_map_include50.json").write_text(
                json.dumps({"summer": 0, "winter": 1}),
                encoding="utf-8",
            )
            (raw_dir / "include50_train.txt").write_text(
                "Seasons/1. Summer/MVI_0001.MOV\n",
                encoding="utf-8",
            )
            (raw_dir / "include50_val.txt").write_text(
                "Seasons/2. Winter/MVI_0002.MOV\n",
                encoding="utf-8",
            )
            (raw_dir / "include50_test.txt").write_text("", encoding="utf-8")

            output_path = root / "out" / "include50.jsonl"
            stats_path = root / "out" / "stats.json"

            # Run 1: process 1 clip via --stream-zenodo mock
            summary1 = prepare_include50_dataset(
                raw_dir=raw_dir,
                output_path=output_path,
                stats_path=stats_path,
                landmarker_model=root / "unused.task",
                stream_zenodo=True,
                resume=False,
                max_videos=1,
                frame_extractor=fake_extractor,
                range_reader_factory=range_reader_factory,
            )
            self.assertEqual(summary1["written"], 1)
            self.assertEqual(summary1["resumed_existing"], 0)
            self.assertEqual(seen_payloads, [clip_a])
            self.assertEqual(len(requests_by_zip["Seasons_1of1.zip"]), 2)  # CD + 1 clip

            # Run 2: resume should skip MVI_0001.MOV and extract only MVI_0002.MOV
            seen_payloads.clear()
            requests_by_zip.clear()
            summary2 = prepare_include50_dataset(
                raw_dir=raw_dir,
                output_path=output_path,
                stats_path=stats_path,
                landmarker_model=root / "unused.task",
                stream_zenodo=True,
                resume=True,
                frame_extractor=fake_extractor,
                range_reader_factory=range_reader_factory,
            )
            self.assertEqual(summary2["resumed_existing"], 1)
            self.assertEqual(summary2["written"], 1)
            self.assertEqual(summary2["total_written"], 2)
            self.assertEqual(seen_payloads, [clip_b])
            self.assertEqual(len(requests_by_zip["Seasons_1of1.zip"]), 2)  # CD + 1 clip

            rows = [
                json.loads(line)
                for line in output_path.read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]
            self.assertEqual(
                [row["video_id"] for row in rows],
                ["Seasons/1. Summer/MVI_0001.MOV", "Seasons/2. Winter/MVI_0002.MOV"],
            )
            self.assertTrue(all(len(row["landmarks"]) == TEMPORAL_FEATURE_DIM for row in rows))

            # Run 3: resume when all videos are already written makes zero HTTP Range requests
            seen_payloads.clear()
            requests_by_zip.clear()
            summary3 = prepare_include50_dataset(
                raw_dir=raw_dir,
                output_path=output_path,
                stats_path=stats_path,
                landmarker_model=root / "unused.task",
                stream_zenodo=True,
                resume=True,
                frame_extractor=fake_extractor,
                range_reader_factory=range_reader_factory,
            )
            self.assertEqual(summary3["resumed_existing"], 2)
            self.assertEqual(summary3["written"], 0)
            self.assertEqual(summary3["total_written"], 2)
            self.assertEqual(seen_payloads, [])
            self.assertEqual(requests_by_zip, {})


class TemporalPipelineTest(unittest.TestCase):
    def test_missing_dataset_returns_no_dataset_and_writes_zero_artifacts(self) -> None:
        config_path = ROOT / "research" / "experiments" / "isl_include50_temporal.json"
        config = load_isl_config(config_path)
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

    def test_official_split_preservation_and_signer_fallback(self) -> None:
        # Even with shared signer_id across splits, official_split must be preserved.
        official_samples = [
            TemporalIslSample([0.0] * TEMPORAL_FEATURE_DIM, "hello", "shared_signer", "v1", "train"),
            TemporalIslSample([0.1] * TEMPORAL_FEATURE_DIM, "bird", "shared_signer", "v2", "val"),
            TemporalIslSample([0.2] * TEMPORAL_FEATURE_DIM, "court", "shared_signer", "v3", "test"),
        ]
        res_official = split_temporal_samples(official_samples, 0.7, 0.15, 0.15, seed=42)
        self.assertEqual(res_official.split_strategy, "official_split")
        self.assertEqual([s.video_id for s in res_official.train], ["v1"])
        self.assertEqual([s.video_id for s in res_official.val], ["v2"])
        self.assertEqual([s.video_id for s in res_official.test], ["v3"])

        # Missing official_split falls back to signer_video_split with zero leakage.
        fallback_samples = [
            TemporalIslSample([0.0] * TEMPORAL_FEATURE_DIM, "hello", f"s{i}", f"v{i}", None)
            for i in range(6)
        ]
        res_fallback = split_temporal_samples(fallback_samples, 0.5, 0.25, 0.25, seed=7)
        self.assertEqual(res_fallback.split_strategy, "signer_video_split")
        train_signers = {s.signer_id for s in res_fallback.train}
        val_signers = {s.signer_id for s in res_fallback.val}
        test_signers = {s.signer_id for s in res_fallback.test}
        self.assertFalse(train_signers & val_signers)
        self.assertFalse(train_signers & test_signers)
        self.assertFalse(val_signers & test_signers)

    def test_end_to_end_synthetic_temporal_training_and_json_parity(self) -> None:
        """Uses SYNTHETIC TEST FIXTURE data only to verify training & export parity."""
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            dataset_path = root / "isl_temporal_synth.jsonl"
            rng = np.random.default_rng(123)
            classes = ["bird", "court", "hello"]
            split_counts = [("train", 12), ("val", 3), ("test", 3)]

            rows: list[str] = []
            test_features: list[list[float]] = []
            for split_name, per_class in split_counts:
                for cls_idx, label in enumerate(classes):
                    for rep in range(per_class):
                        vec = (rng.normal(0.0, 0.05, size=TEMPORAL_FEATURE_DIM) + 0.5 * cls_idx).tolist()
                        if split_name == "test":
                            test_features.append(vec)
                        rows.append(
                            json.dumps(
                                {
                                    "schema": TEMPORAL_SCHEMA,
                                    "signer_id": f"signer_{split_name}_{cls_idx}_{rep}",
                                    "video_id": f"vid_{split_name}_{cls_idx}_{rep}",
                                    "label": label,
                                    "official_split": split_name,
                                    "landmarks": vec,
                                }
                            )
                        )
            dataset_path.write_text("\n".join(rows) + "\n", encoding="utf-8")

            config_path = root / "temporal_config.json"
            config_data = {
                "experiment_id": "synthetic-isl-temporal-test",
                "dataset": {
                    "format": "jsonl",
                    "path": str(dataset_path),
                    "source": "SYNTHETIC TEST FIXTURE — not research data",
                    "schema": TEMPORAL_SCHEMA,
                    "feature_dim": TEMPORAL_FEATURE_DIM,
                    "split_column": "official_split",
                },
                "split": {"train": 0.7, "val": 0.15, "test": 0.15, "seed": 42},
                "preprocessing": {"normalization": "standard"},
                "model": {
                    "input_size": TEMPORAL_FEATURE_DIM,
                    "hidden_units": [128, 64],
                    "activation": "relu",
                    "model_version": "isl-temporal-seq-v1",
                },
                "evaluation": {"confidence_threshold": 0.5, "negative_labels": ["no_sign", "unknown"]},
                "training": {
                    "epochs": 25,
                    "batch_size": 12,
                    "learning_rate": 0.002,
                    "weight_decay": 0.0001,
                    "optimizer": "adam",
                    "seed": 42,
                    "early_stopping_patience": 6,
                },
                "output": {
                    "model_path": "models/manifests/isl-temporal-seq-v1.json",
                    "report_path": "research/evaluation/isl-temporal-seq-v1.json",
                },
            }
            config_path.write_text(json.dumps(config_data), encoding="utf-8")

            loaded_samples = load_temporal_isl_dataset(config_data["dataset"], root=root)
            self.assertEqual(len(loaded_samples), 54)

            config = load_isl_config(config_path)
            result = run_temporal_isl_experiment(config, root)
            self.assertEqual(result.status, "ok", result.message)
            assert result.model is not None
            assert result.model_path is not None
            assert result.report_path is not None

            manifest = json.loads(result.model_path.read_text(encoding="utf-8"))
            self.assertEqual(manifest["format_version"], 1)
            self.assertEqual(manifest["model_version"], "isl-temporal-seq-v1")
            self.assertEqual(manifest["input"]["size"], TEMPORAL_FEATURE_DIM)
            self.assertEqual(manifest["output"]["labels"], classes)
            self.assertEqual(manifest["metadata"]["feature_schema"], TEMPORAL_SCHEMA)
            self.assertEqual(manifest["metadata"]["split_strategy"], "official_split")

            # Verify exact forward-pass parity between NumPy predictions and neurosense_nn.from_json
            loaded_model = from_json(result.model_path)
            self.assertEqual(loaded_model.input_size, TEMPORAL_FEATURE_DIM)
            mean, std, weights, biases, hidden_activation = _model_numpy_params(result.model)
            numpy_probs = _predict_temporal_mlp_numpy(
                np.asarray(test_features, dtype=np.float64),
                mean,
                std,
                weights,
                biases,
                hidden_activation,
            )
            nn_probs = loaded_model.predict(test_features)
            self.assertEqual(len(nn_probs), len(test_features))
            max_diff = max(
                abs(float(np_val) - float(nn_val))
                for np_row, nn_row in zip(numpy_probs.tolist(), nn_probs)
                for np_val, nn_val in zip(np_row, nn_row)
            )
            self.assertLess(max_diff, 1e-10)
            self.assertEqual(
                [classes[int(idx)] for idx in np.argmax(numpy_probs, axis=1)],
                loaded_model.predict_labels(test_features),
            )

            report = json.loads(result.report_path.read_text(encoding="utf-8"))
            self.assertEqual(report["split"]["strategy"], "official_split")
            self.assertEqual(report["split"]["train_samples"], 36)
            self.assertEqual(report["split"]["val_samples"], 9)
            self.assertEqual(report["split"]["test_samples"], 9)
            self.assertEqual(report["test"]["accuracy"], 1.0)

            # Also verify C++/Node/Python parity if binaries are present.
            verify_script = ROOT / "scripts" / "verify_exported_model.py"
            if verify_script.is_file():
                proc = subprocess.run(
                    [sys.executable, str(verify_script), str(result.model_path)],
                    cwd=str(ROOT),
                    env={"PYTHONPATH": str(ROOT / "engines" / "python")},
                    capture_output=True,
                    text=True,
                    check=False,
                )
                self.assertIn(proc.returncode, (0, 2), proc.stdout + proc.stderr)
                if proc.returncode == 0:
                    self.assertIn("parity OK", proc.stdout)


if __name__ == "__main__":
    unittest.main()
