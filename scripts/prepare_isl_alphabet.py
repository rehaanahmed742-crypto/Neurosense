"""Convert Singh et al. 2022 ISL Alphabet & Digits ZIP into 93-float JSONL.

Streams images directly from the ZIP archive (never extracts to disk), runs
MediaPipe 2-hand ``HandLandmarker``, encodes ``isl-bimanual-static-v1`` features,
and writes balanced JSONL rows plus a preparation stats summary.

Usage:
  PYTHONPATH=engines/python python3 scripts/prepare_isl_alphabet.py
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_isl.landmarks import FEATURE_DIM, FEATURE_SCHEMA  # noqa: E402
from neurosense_isl.singh_loader import prepare_singh_isl_jsonl  # noqa: E402


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--archive",
        default=str(ROOT / "datasets/raw/singh_isl_2022.zip"),
        help="Path to the Singh et al. 2022 ISL ZIP archive.",
    )
    parser.add_argument(
        "--output",
        default=str(ROOT / "datasets/processed/isl_alphabet_bimanual.jsonl"),
        help="Destination JSONL path.",
    )
    parser.add_argument(
        "--stats",
        default=str(ROOT / "datasets/documentation/singh_isl_preparation_stats.json"),
        help="Destination JSON stats summary path.",
    )
    parser.add_argument(
        "--task",
        default=str(ROOT / "apps/flutter_app/assets/mediapipe/hand_landmarker.task"),
        help="Path to MediaPipe hand_landmarker.task bundle.",
    )
    parser.add_argument(
        "--max-per-class",
        type=int,
        default=360,
        help="Maximum balanced samples written per normalized class.",
    )
    parser.add_argument(
        "--max-per-cohort-per-class",
        type=int,
        default=None,
        help="Optional hard cap per (cohort, class) pair.",
    )
    parser.add_argument(
        "--include-hindi",
        action="store_true",
        help="Include Hindi classes in addition to English A-Z and digits 0-9.",
    )
    parser.add_argument(
        "--seed",
        type=int,
        default=42,
        help="Deterministic seed for intra-cohort shuffling before round-robin sampling.",
    )
    args = parser.parse_args(argv)

    archive_path = Path(args.archive)
    task_path = Path(args.task)
    if not archive_path.is_file():
        print(f"[no_archive] Singh et al. 2022 archive not found: {archive_path}", file=sys.stderr)
        return 1
    if not task_path.is_file():
        print(f"[no_task] MediaPipe hand_landmarker.task not found: {task_path}", file=sys.stderr)
        return 1

    stats = prepare_singh_isl_jsonl(
        zip_path=archive_path,
        output_path=args.output,
        task_path=task_path,
        max_per_class=args.max_per_class,
        max_per_cohort_per_class=args.max_per_cohort_per_class,
        include_hindi=args.include_hindi,
        seed=args.seed,
    )
    summary = stats.as_dict()
    summary.update(
        {
            "source_archive": str(archive_path),
            "task_bundle": str(task_path),
            "schema": FEATURE_SCHEMA,
            "feature_dim": FEATURE_DIM,
            "max_per_class": args.max_per_class,
            "max_per_cohort_per_class": args.max_per_cohort_per_class,
            "include_hindi": args.include_hindi,
            "seed": args.seed,
            "note": (
                "Singh et al. 2022 (CC BY 4.0) does not encode per-subject IDs in "
                "filenames; signer_id uses cohort '<age_group>_<sleeve_type>'."
            ),
        }
    )
    stats_path = Path(args.stats)
    stats_path.parent.mkdir(parents=True, exist_ok=True)
    stats_path.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(summary, indent=2))
    return 0 if stats.written > 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
