"""Prepare `ISL-CSLTR` (and training-only `INCLUDE-50` continuous stream helpers) into
NeuroSense X's canonical `115`-dim `isl-multimodal-holistic-v1` JSONL dataset.

Sources:
- `datasets/raw/isl_csltr_features/dataset_metadata.csv` + `.npy` MediaPipe Holistic
  `(T, 258)` pose+hands recordings (CC BY 4.0, Elakkiya & Natarajan / axijit mirror).

The source CSV contains only filenames and English sentences. It does not
establish signer identity or ISL glosses. A separately verified annotation
manifest is mandatory; filename suffixes and English words are never used as
substitutes for signer identity or gloss labels.
"""

from __future__ import annotations

import argparse
import csv
import json
import math
import os
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

import numpy as np  # noqa: E402

from neurosense_isl.landmarks import HandObservation  # noqa: E402
from neurosense_isl.multimodal_features import (  # noqa: E402
    UpperBodyPoseObservation,
    extract_multimodal_frame,
    pose_from_mediapipe_33,
)

RAW_DIR = ROOT / "datasets" / "raw" / "isl_csltr_features"
OUT_PATH = ROOT / "datasets" / "processed" / "isl_continuous_sentences.jsonl"

def global_take_id(filename: str) -> str:
    """Extract a filename take token for diagnostics, not signer identity."""
    stem = Path(filename).stem
    m = re.search(r"(\(\d+\)|MVI_\d+)$", stem, flags=re.IGNORECASE)
    if m:
        tok = m.group(1).lower()
        return "take_mvi" if tok.startswith("mvi_") else f"take_{tok}"
    return "take_bare"


def load_verified_annotations(path: Path) -> dict[str, dict]:
    """Load explicitly supplied signer and gloss annotations for each file.

    The flags and provenance are supplied by the researcher; they cannot prove
    the annotations correct and must be independently audited before training.
    """
    required = {"filename", "signer_id", "recording_id", "split", "glosses_json",
                "signer_provenance", "gloss_provenance", "signer_id_verified", "glosses_verified"}
    result: dict[str, dict] = {}
    with path.open(encoding="utf-8-sig", newline="") as fh:
        reader = csv.DictReader(fh)
        if not reader.fieldnames or not required.issubset(reader.fieldnames):
            raise ValueError(f"annotation CSV requires {sorted(required)}")
        for line, row in enumerate(reader, start=2):
            filename = (row.get("filename") or "").strip()
            if not filename or filename in result or Path(filename).name != filename:
                raise ValueError(f"line {line}: invalid or duplicate filename")
            signer = (row.get("signer_id") or "").strip()
            recording = (row.get("recording_id") or "").strip()
            split = (row.get("split") or "").strip()
            signer_source = (row.get("signer_provenance") or "").strip()
            gloss_source = (row.get("gloss_provenance") or "").strip()
            if (not signer or not recording or split not in {"train", "val", "test"}
                    or not signer_source or not gloss_source
                    or (row.get("signer_id_verified") or "").strip().lower() != "true"
                    or (row.get("glosses_verified") or "").strip().lower() != "true"):
                raise ValueError(f"line {line}: missing verified signer, recording, split or provenance")
            try:
                glosses = json.loads(row.get("glosses_json") or "")
            except json.JSONDecodeError as exc:
                raise ValueError(f"line {line}: invalid glosses_json") from exc
            if not isinstance(glosses, list) or not glosses or any(not isinstance(x, str) or not x.strip() for x in glosses):
                raise ValueError(f"line {line}: glosses_json must be a nonempty string array")
            result[filename] = {"signer_id": signer, "recording_id": recording, "split": split,
                                "glosses": [x.strip() for x in glosses],
                                "signer_provenance": signer_source, "gloss_provenance": gloss_source,
                                "signer_id_verified": True, "glosses_verified": True}
    return result


def extract_115_sequence(
    raw_arr: np.ndarray,
    *,
    max_frames: int = 64,
    fps: float = 25.0,
) -> tuple[list[list[float]], list[int]]:
    """Convert raw `(T, 258)` MediaPipe Holistic array to clean trimmed `(T', 115)`."""
    if raw_arr.ndim != 2 or raw_arr.shape[1] != 258:
        raise ValueError(f"Expected (T, 258), got {raw_arr.shape}")

    # Trim dead leading/trailing spans where neither hand is present, keeping 2 pad frames.
    l_active = np.max(np.abs(raw_arr[:, 132:195]), axis=1) > 1e-6
    r_active = np.max(np.abs(raw_arr[:, 195:258]), axis=1) > 1e-6
    any_hand = np.where(l_active | r_active)[0]
    if len(any_hand) < 3:
        return [], []

    start = max(0, int(any_hand[0]) - 2)
    end = min(len(raw_arr), int(any_hand[-1]) + 3)
    trimmed = raw_arr[start:end]

    # Uniformly downsample long sequences so mobile & training stay bounded.
    t_len = len(trimmed)
    if t_len > max_frames:
        indices = np.linspace(0, t_len - 1, num=max_frames, dtype=int)
    else:
        indices = np.arange(t_len, dtype=int)

    prev_bimanual: list[float] | None = None
    out_frames: list[list[float]] = []
    timestamps_ms: list[int] = []
    dt_ms = 1000.0 / fps

    for orig_idx in indices:
        row = trimmed[int(orig_idx)]
        pose33 = [(float(row[i * 4]), float(row[i * 4 + 1])) for i in range(33)]
        pose_vis = [float(row[i * 4 + 3]) for i in range(33)]
        pose_obs: UpperBodyPoseObservation | None = pose_from_mediapipe_33(pose33, pose_vis)

        hands: list[HandObservation] = []
        left_slice = row[132:195]
        if float(np.max(np.abs(left_slice))) > 1e-6:
            pts = tuple((float(left_slice[j * 3]), float(left_slice[j * 3 + 1])) for j in range(21))
            if all(math.isfinite(x) and math.isfinite(y) for x, y in pts):
                hands.append(HandObservation(handedness="Left", landmarks=pts))

        right_slice = row[195:258]
        if float(np.max(np.abs(right_slice))) > 1e-6:
            pts = tuple((float(right_slice[j * 3]), float(right_slice[j * 3 + 1])) for j in range(21))
            if all(math.isfinite(x) and math.isfinite(y) for x, y in pts):
                hands.append(HandObservation(handedness="Right", landmarks=pts))

        res = extract_multimodal_frame(
            hands,
            pose=pose_obs,
            rotation_degrees=0,
            prev_bimanual=prev_bimanual,
        )
        prev_bimanual = res.features[:93]
        out_frames.append([round(v, 5) for v in res.features])
        timestamps_ms.append(int(round(int(orig_idx) * dt_ms)))

    return out_frames, timestamps_ms


def main() -> int:
    parser = argparse.ArgumentParser(description="Prepare 115-dim ISL-CSLTR continuous JSONL.")
    parser.add_argument("--raw-dir", type=Path, default=RAW_DIR)
    parser.add_argument("--out", type=Path, default=OUT_PATH)
    parser.add_argument("--max-frames", type=int, default=64)
    parser.add_argument("--annotations", type=Path, required=True,
                        help="CSV with independently verified signer, recording, split and gloss metadata")
    args = parser.parse_args()
    if args.max_frames < 4:
        print("[error] max-frames must be at least 4", file=sys.stderr)
        return 2

    meta_path = args.raw_dir / "dataset_metadata.csv"
    if not meta_path.is_file():
        print(f"[error] Missing {meta_path}", file=sys.stderr)
        return 2
    if args.out.exists():
        print(f"[output_exists] Refusing to overwrite {args.out}", file=sys.stderr)
        return 2

    try:
        annotations = load_verified_annotations(args.annotations)
    except (OSError, ValueError) as exc:
        print(f"[invalid_annotations] {exc}", file=sys.stderr)
        return 2

    with meta_path.open("r", encoding="utf-8") as fh:
        raw_rows = list(csv.DictReader(fh))

    by_english: dict[str, list[tuple[str, str]]] = defaultdict(list)
    dropped_polarity = 0
    source_filenames: set[str] = set()
    for row in raw_rows:
        fn = row["filename"].strip()
        if fn in source_filenames:
            print(f"[duplicate_source_filename] {fn}", file=sys.stderr)
            return 2
        source_filenames.add(fn)
        raw_sent = row["sentence"].strip()
        low = fn.lower()
        # Drop verified filename/label contradiction (`CAN_I_HELP_YOU_cannot help.npy`).
        if "cannot" in low and "not" not in raw_sent.lower():
            dropped_polarity += 1
            continue
        english = " ".join(raw_sent.split())
        if not english or fn not in annotations:
            print(f"[missing_annotation] {fn}", file=sys.stderr)
            return 2
        by_english[english].append((fn, raw_sent))

    referenced = {fn for items in by_english.values() for fn, _ in items}
    if set(annotations) - source_filenames:
        print("[invalid_annotations] Annotation rows not present in source metadata", file=sys.stderr)
        return 2
    for key in ("signer_id", "recording_id"):
        split_by_id: dict[str, set[str]] = defaultdict(set)
        for fn in referenced:
            annotation = annotations[fn]
            split_by_id[annotation[key]].add(annotation["split"])
        if any(len(splits) > 1 for splits in split_by_id.values()):
            print(f"[split_leakage] {key} occurs in multiple splits", file=sys.stderr)
            return 2
    if {annotations[fn]["split"] for fn in referenced} != {"train", "val", "test"}:
        print("[invalid_annotations] All three splits must be present", file=sys.stderr)
        return 2

    args.out.parent.mkdir(parents=True, exist_ok=True)
    written = 0
    dropped_short = 0
    split_counts: Counter[str] = Counter()

    with args.out.open("x", encoding="utf-8") as out_fh:
        for sent_idx, (english, items) in enumerate(sorted(by_english.items())):
            items_sorted = sorted(items, key=lambda x: x[0])

            for rank, (fn, raw_sent) in enumerate(items_sorted):
                npy_path = args.raw_dir / fn
                if not npy_path.is_file():
                    continue
                arr = np.load(npy_path)
                frames, timestamps_ms = extract_115_sequence(arr, max_frames=args.max_frames)
                if len(frames) < 4:
                    dropped_short += 1
                    continue

                annotation = annotations[fn]
                split = annotation["split"]
                rec_id = f"islcsltr_{sent_idx:03d}_{rank:02d}"
                record = {
                    "record_id": rec_id,
                    **annotation,
                    "english": english,
                    "frames": frames,
                    "timestamps_ms": timestamps_ms,
                    "boundaries_ms": [[timestamps_ms[0], timestamps_ms[-1]]],
                    "source_dataset": "ISL-CSLTR",
                    "raw_filename": fn,
                }
                out_fh.write(json.dumps(record) + "\n")
                written += 1
                split_counts[split] += 1

    print(
        f"Prepared {written} continuous ISL records -> {args.out} "
        f"(train={split_counts['train']}, val={split_counts['val']}, test={split_counts['test']}, "
        f"unique_sentences={len(by_english)}, dropped_polarity={dropped_polarity}, dropped_short={dropped_short})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
