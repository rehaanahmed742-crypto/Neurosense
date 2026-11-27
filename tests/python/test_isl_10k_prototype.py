"""Hermetic unit tests for the 10k+ ISL prototype encoder & HF streaming extractor.

Zero network calls! All datasets and HTTP streams in this file are synthetic test fixtures.
"""

from __future__ import annotations

import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))
sys.path.insert(0, str(ROOT / "scripts"))

from neurosense_isl.landmarks import FEATURE_DIM, HandObservation  # noqa: E402
from neurosense_isl.pipeline import load_isl_config  # noqa: E402
from neurosense_isl.prototype_encoder import (  # noqa: E402
    PROTOTYPE_DTYPE,
    PROTOTYPE_INDEX_FORMAT,
    decode_float16_prototypes,
    encode_features,
    encode_float16_prototypes,
    evaluate_prototype_retrieval,
    index_jsonl_prototypes,
    query_top_k,
    run_prototype_encoder_experiment,
)
from neurosense_isl.temporal_pipeline import (  # noqa: E402
    TEMPORAL_FEATURE_DIM,
    TEMPORAL_SCHEMA,
)
from prepare_isl_10k import (  # noqa: E402
    Isl10kVideoEntry,
    enumerate_isl_10k_videos,
    normalize_isl_10k_filename,
    parse_next_link_header,
    prepare_isl_10k_dataset,
    stream_and_extract_single_video,
)


def _make_hand(wrist_x: float, wrist_y: float, scale: float = 1.0) -> list[tuple[float, float]]:
    return [(wrist_x + 0.01 * i * scale, wrist_y - 0.012 * i * scale) for i in range(21)]


def _write_synthetic_multi_signer_jsonl(
    path: Path,
    *,
    num_classes: int = 8,
    signers_per_split: tuple[int, int, int] = (4, 2, 2),
) -> list[str]:
    rng = np.random.default_rng(1234)
    labels = [f"SIGN_{c:02d}" for c in range(num_classes)]
    class_centers = rng.normal(0.0, 1.5, size=(num_classes, TEMPORAL_FEATURE_DIM))
    splits = ("train", "val", "test")

    rows: list[str] = []
    for split_name, n_signers in zip(splits, signers_per_split):
        for s_idx in range(n_signers):
            signer_id = f"{split_name}_signer_{s_idx}"
            signer_bias = rng.normal(0.0, 0.15, size=(TEMPORAL_FEATURE_DIM,))
            for cls_idx, label in enumerate(labels):
                vec = (
                    class_centers[cls_idx]
                    + signer_bias
                    + rng.normal(0.0, 0.25, size=(TEMPORAL_FEATURE_DIM,))
                )
                rows.append(
                    json.dumps(
                        {
                            "schema": TEMPORAL_SCHEMA,
                            "label": label,
                            "signer_id": signer_id,
                            "video_id": f"{signer_id}/{label}.mp4",
                            "official_split": split_name,
                            "landmarks": [round(float(v), 5) for v in vec],
                        }
                    )
                )
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(rows) + "\n", encoding="utf-8")
    return labels


class Isl10kNormalizationAndPaginationTest(unittest.TestCase):
    def test_label_normalization_variants_and_numbers(self) -> None:
        self.assertEqual(
            normalize_isl_10k_filename("A/Aadhar_Card.mp4"),
            ("Aadhar Card", ""),
        )
        self.assertEqual(
            normalize_isl_10k_filename("A/Association_(Sign_2).mp4"),
            ("Association", "Sign 2"),
        )
        self.assertEqual(
            normalize_isl_10k_filename("A/Aam_Aadmi_Party_(AAP)_(Sign_2).mp4"),
            ("Aam Aadmi Party (AAP)", "Sign 2"),
        )
        self.assertEqual(
            normalize_isl_10k_filename("Numbers/10_Ten.mp4"),
            ("10 Ten", ""),
        )
        self.assertEqual(
            normalize_isl_10k_filename("Numbers/10000000_One_Crore.mp4"),
            ("10000000 One Crore", ""),
        )
        self.assertEqual(
            normalize_isl_10k_filename("A/Able_(Explanation).mp4"),
            ("Able", "Explanation"),
        )

    def test_link_header_parsing_and_paginated_enumeration_over_1000(self) -> None:
        cursor_url = (
            "https://huggingface.co/api/datasets/silentone0725/"
            "Indian_Sign_Language_Data.gov_Rencoded/tree/main/A?limit=1000&cursor=abc123"
        )
        self.assertEqual(
            parse_next_link_header(f'<{cursor_url}>; rel="next"'),
            cursor_url,
        )
        self.assertEqual(
            parse_next_link_header(
                f'<https://example.org/prev>; rel="prev", <{cursor_url}>; rel="next"'
            ),
            cursor_url,
        )
        self.assertIsNone(parse_next_link_header('<https://example.org/prev>; rel="prev"'))
        self.assertIsNone(parse_next_link_header(None))

        page1_items = [
            {"type": "file", "path": f"A/Word_{i:04d}.mp4", "size": 1024}
            for i in range(1000)
        ]
        page2_items = [
            {"type": "file", "path": f"A/Word_{i:04d}.mp4", "size": 2048}
            for i in range(1000, 1205)
        ]
        page2_items.append({"type": "file", "path": "A/Word_0001_(Sign_2).mp4", "size": 512})
        numbers_items = [
            {"type": "file", "path": "Numbers/1_One.mp4", "size": 4096},
            {"type": "file", "path": "Numbers/README.txt", "size": 100},
        ]

        pages: dict[str, tuple[list[dict[str, object]], str | None]] = {
            "https://huggingface.co/api/datasets/silentone0725/Indian_Sign_Language_Data.gov_Rencoded/tree/main/A": (
                page1_items,
                cursor_url,
            ),
            cursor_url: (page2_items, None),
            "https://huggingface.co/api/datasets/silentone0725/Indian_Sign_Language_Data.gov_Rencoded/tree/main/Numbers": (
                numbers_items,
                None,
            ),
        }

        entries = enumerate_isl_10k_videos(
            folders=("A", "Numbers"),
            page_fetcher=lambda url: pages[url],
        )
        self.assertEqual(len(entries), 1207)
        self.assertEqual(entries[-1].label, "1 One")
        self.assertEqual(entries[-2].label, "Word 0001")
        self.assertEqual(entries[-2].variant_tag, "Sign 2")

    def test_streaming_extraction_and_guaranteed_temp_cleanup(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            seen_temp_paths: list[Path] = []
            entry = Isl10kVideoEntry(
                path="A/Aadhar_Card.mp4",
                category="A",
                label="Aadhar Card",
                variant_tag="",
                size_bytes=128,
            )

            def _fake_extractor(video_path: Path) -> list[list[HandObservation]]:
                seen_temp_paths.append(video_path)
                self.assertTrue(video_path.is_file())
                self.assertEqual(video_path.read_bytes(), b"FAKE_MP4_STREAM_DATA")
                return [[HandObservation("right", _make_hand(0.4, 0.6))] for _ in range(10)]

            features = stream_and_extract_single_video(
                entry,
                stream_opener=lambda _e: io.BytesIO(b"FAKE_MP4_STREAM_DATA"),
                extractor=_fake_extractor,
                temp_dir=str(tmp_dir),
            )
            self.assertEqual(len(features), TEMPORAL_FEATURE_DIM)
            self.assertEqual(len(seen_temp_paths), 1)
            self.assertFalse(seen_temp_paths[0].exists())
            self.assertEqual(list(tmp_dir.iterdir()), [])

            # Even when extraction raises, temp .mp4 MUST still be deleted.
            failing_paths: list[Path] = []

            def _failing_extractor(video_path: Path) -> list[list[HandObservation]]:
                failing_paths.append(video_path)
                self.assertTrue(video_path.is_file())
                raise RuntimeError("corrupt video stream")

            with self.assertRaises(RuntimeError):
                stream_and_extract_single_video(
                    entry,
                    stream_opener=lambda _e: io.BytesIO(b"CORRUPT_BYTES"),
                    extractor=_failing_extractor,
                    temp_dir=str(tmp_dir),
                )
            self.assertEqual(len(failing_paths), 1)
            self.assertFalse(failing_paths[0].exists())
            self.assertEqual(list(tmp_dir.iterdir()), [])

    def test_prepare_isl_10k_plan_only_and_stream_resume(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            out_jsonl = root / "isl_10k.jsonl"
            plan_json = root / "isl_10k_plan.json"
            items = [
                {"type": "file", "path": "A/Apple.mp4", "size": 1024 * 1024},
                {"type": "file", "path": "A/Association_(Sign_2).mp4", "size": 2 * 1024 * 1024},
            ]

            plan = prepare_isl_10k_dataset(
                output_path=out_jsonl,
                plan_path=plan_json,
                landmarker_model=root / "unused.task",
                plan_only=True,
                folders=("A",),
                page_fetcher=lambda _u: (items, None),
            )
            self.assertTrue(plan_json.is_file())
            self.assertEqual(plan["total_files"], 2)
            self.assertEqual(plan["unique_normalized_classes"], 2)
            self.assertFalse(out_jsonl.exists())

            def _ok_extractor(_p: Path) -> list[list[HandObservation]]:
                return [[HandObservation("left", _make_hand(0.2, 0.7))] for _ in range(5)]

            summary1 = prepare_isl_10k_dataset(
                output_path=out_jsonl,
                plan_path=plan_json,
                landmarker_model=root / "unused.task",
                stream=True,
                max_videos=1,
                workers=1,
                folders=("A",),
                page_fetcher=lambda _u: (items, None),
                stream_opener=lambda _e: io.BytesIO(b"VIDEO1"),
                frame_extractor=_ok_extractor,
                temp_dir=str(root),
            )
            self.assertEqual(summary1["written"], 1)

            summary2 = prepare_isl_10k_dataset(
                output_path=out_jsonl,
                plan_path=plan_json,
                landmarker_model=root / "unused.task",
                stream=True,
                resume=True,
                workers=2,
                folders=("A",),
                page_fetcher=lambda _u: (items, None),
                stream_opener=lambda _e: io.BytesIO(b"VIDEO2"),
                frame_extractor=_ok_extractor,
                temp_dir=str(root),
            )
            self.assertEqual(summary2["resumed_existing"], 1)
            self.assertEqual(summary2["written"], 1)
            self.assertEqual(summary2["total_written"], 2)
            lines = [json.loads(line) for line in out_jsonl.read_text(encoding="utf-8").splitlines()]
            self.assertEqual([r["label"] for r in lines], ["Apple", "Association"])
            self.assertEqual([r["variant_tag"] for r in lines], ["", "Sign 2"])


class PrototypeEncoderTest(unittest.TestCase):
    def test_float16_roundtrip_and_experiment_config(self) -> None:
        cfg_path = ROOT / "research" / "experiments" / "isl_10k_prototype.json"
        cfg = load_isl_config(cfg_path)
        self.assertEqual(cfg.model["embedding_dim"], 64)
        self.assertEqual(cfg.model["format_version"], PROTOTYPE_INDEX_FORMAT)

        rng = np.random.default_rng(7)
        vecs = rng.normal(0.0, 1.0, size=(12, 64))
        vecs /= np.linalg.norm(vecs, axis=1, keepdims=True)
        b64 = encode_float16_prototypes(vecs)
        decoded = decode_float16_prototypes(b64, 12, 64)
        self.assertEqual(decoded.shape, (12, 64))
        np.testing.assert_allclose(decoded, vecs.astype("<f2").astype(np.float32), atol=1e-3)

    def test_missing_dataset_returns_no_dataset(self) -> None:
        cfg_path = ROOT / "research" / "experiments" / "isl_10k_prototype.json"
        cfg = load_isl_config(cfg_path)
        with tempfile.TemporaryDirectory() as tmp:
            tmp_root = Path(tmp)
            result = run_prototype_encoder_experiment(cfg, tmp_root)
            self.assertEqual(result.status, "no_dataset")
            self.assertFalse((tmp_root / cfg.output["model_path"]).exists())
            self.assertFalse((tmp_root / cfg.output["report_path"]).exists())

            proc = subprocess.run(
                [
                    sys.executable,
                    "-m",
                    "neurosense_isl.prototype_encoder",
                    "train",
                    "--config",
                    str(cfg_path),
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

    def test_metric_encoder_training_l2_norm_and_top1_top5_above_chance(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_root = Path(tmp)
            dataset_path = tmp_root / "datasets" / "processed" / "synth.jsonl"
            labels = _write_synthetic_multi_signer_jsonl(dataset_path, num_classes=8)

            cfg_data = json.loads(
                (ROOT / "research" / "experiments" / "isl_10k_prototype.json").read_text(
                    encoding="utf-8"
                )
            )
            cfg_data["dataset"]["path"] = str(dataset_path)
            cfg_data["dataset"]["source"] = "synthetic test fixture"
            cfg_data["training"]["epochs"] = 35
            cfg_data["training"]["batch_size"] = 16
            cfg_data["training"]["learning_rate"] = 0.005
            cfg_path = tmp_root / "cfg.json"
            cfg_path.write_text(json.dumps(cfg_data), encoding="utf-8")

            cfg = load_isl_config(cfg_path)
            result = run_prototype_encoder_experiment(cfg, tmp_root)
            self.assertEqual(result.status, "ok", result.message)
            assert result.manifest is not None
            assert result.report is not None

            manifest = result.manifest
            self.assertEqual(manifest["format_version"], PROTOTYPE_INDEX_FORMAT)
            self.assertEqual(manifest["prototype_dtype"], PROTOTYPE_DTYPE)
            self.assertEqual(manifest["input_size"], TEMPORAL_FEATURE_DIM)
            self.assertEqual(manifest["embedding_dim"], 64)
            self.assertEqual(manifest["prototype_count"], len(labels))
            self.assertIn("index_one_shot_warning", manifest["metadata"])

            # Verify L2-normalized embeddings & Top-1/Top-5 > chance (1/8 = 0.125, 5/8 = 0.625).
            rows = [json.loads(line) for line in dataset_path.read_text(encoding="utf-8").splitlines()]
            test_rows = [r for r in rows if r["official_split"] == "test"]
            embs = encode_features(manifest, [r["landmarks"] for r in test_rows])
            self.assertEqual(embs.shape, (len(test_rows), 64))
            np.testing.assert_allclose(np.linalg.norm(embs, axis=1), np.ones(len(test_rows)), atol=1e-5)

            top3 = query_top_k(manifest, test_rows[0]["landmarks"], k=3)
            self.assertEqual(len(top3), 3)
            self.assertEqual(top3[0]["label"], test_rows[0]["label"])

            test_r1 = result.report["test"]["recall_at_1"]
            test_r5 = result.report["test"]["recall_at_5"]
            self.assertGreater(test_r1, 0.50)
            self.assertGreater(test_r5, 0.85)

            # Verify indexing averages multiple videos for a normalized label.
            dict_jsonl = tmp_root / "dict_10k.jsonl"
            dict_rows = [
                {
                    "schema": TEMPORAL_SCHEMA,
                    "label": "Aadhar Card",
                    "signer_id": "isl10k_A_1",
                    "video_id": "A/Aadhar_Card.mp4",
                    "landmarks": test_rows[0]["landmarks"],
                },
                {
                    "schema": TEMPORAL_SCHEMA,
                    "label": "Aadhar Card",
                    "signer_id": "isl10k_A_2",
                    "video_id": "A/Aadhar_Card_(Sign_2).mp4",
                    "landmarks": test_rows[len(labels)]["landmarks"],
                },
                {
                    "schema": TEMPORAL_SCHEMA,
                    "label": "Banana",
                    "signer_id": "isl10k_B_1",
                    "video_id": "B/Banana.mp4",
                    "landmarks": test_rows[1]["landmarks"],
                },
            ]
            dict_jsonl.write_text("\n".join(json.dumps(r) for r in dict_rows) + "\n", encoding="utf-8")

            indexed_out = tmp_root / "indexed_proto.json"
            indexed = index_jsonl_prototypes(
                encoder_path=tmp_root / cfg.output["model_path"],
                jsonl_path=dict_jsonl,
                output_path=indexed_out,
                source_tag="isl_10k_dict",
            )
            self.assertEqual(indexed["labels"], ["Aadhar Card", "Banana"])
            self.assertEqual(indexed["prototype_count"], 2)
            self.assertEqual(indexed["metadata"]["multi_video_averaged_labels"], 1)
            decoded_dict_protos = decode_float16_prototypes(indexed["prototypes_b64"], 2, 64)
            np.testing.assert_allclose(
                np.linalg.norm(decoded_dict_protos, axis=1), np.ones(2), atol=2e-3
            )

            eval_metrics = evaluate_prototype_retrieval(
                manifest,
                [],
            )
            self.assertEqual(eval_metrics["samples"], 0)
            self.assertEqual(FEATURE_DIM, 93)


if __name__ == "__main__":
    unittest.main()
