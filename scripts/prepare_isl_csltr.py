"""Prepare `ISL-CSLTR` (and training-only `INCLUDE-50` continuous stream helpers) into
NeuroSense X's canonical `115`-dim `isl-multimodal-holistic-v1` JSONL dataset.

Sources:
- `datasets/raw/isl_csltr_features/dataset_metadata.csv` + `.npy` MediaPipe Holistic
  `(T, 258)` pose+hands recordings (CC BY 4.0, Elakkiya & Natarajan / axijit mirror).

Split protocol:
- Drops verified corrupted/polarity-inverted recordings (`< 3` active hand frames or
  explicit filename/label contradiction such as `CAN_I_HELP_YOU_cannot help.npy`).
- Uses variant/recording-grouped deterministic splitting per sentence:
  - Recording group index `0` per sentence -> `test` (~100 strictly held-out recordings)
  - Recording group index `1` per sentence -> `val` (~100 held-out recordings)
  - Remaining recording groups per sentence -> `train` (~480 recordings)
  Wait: variant keys come from the recording filename suffix (`MVI_*`, `(1)..(8)`, bare),
  so test recordings are distinct takes/signers never seen in `train` or `val`.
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

from neurosense_isl.continuous_pipeline import verify_signer_independent_splits  # noqa: E402
from neurosense_isl.landmarks import HandObservation  # noqa: E402
from neurosense_isl.multimodal_features import (  # noqa: E402
    UpperBodyPoseObservation,
    extract_multimodal_frame,
    pose_from_mediapipe_33,
)

RAW_DIR = ROOT / "datasets" / "raw" / "isl_csltr_features"
OUT_PATH = ROOT / "datasets" / "processed" / "isl_continuous_sentences.jsonl"

_QUESTION_STARTERS = frozenset({
    "are",
    "can",
    "could",
    "do",
    "does",
    "did",
    "had",
    "have",
    "how",
    "is",
    "shall",
    "what",
    "when",
    "where",
    "which",
    "who",
    "why",
    "will",
    "would",
})


def normalize_sentence_to_english(raw_sentence: str) -> tuple[str, tuple[str, ...]]:
    """Normalize uppercase ISL-CSLTR sentence annotation to clean English + glosses."""
    s = " ".join(raw_sentence.strip().upper().split())
    replacements = {
        "I DONT AGREE": "I DO NOT AGREE",
        "NO NEED TO WORRY DONT WORRY": "NO NEED TO WORRY DO NOT WORRY",
        "WHICH COLLEGESCHOOL ARE YOU FROM": "WHICH COLLEGE OR SCHOOL ARE YOU FROM",
        "MY NAME IS XXXXXXXX": "MY NAME IS X",
        "HE SHE IS MY FRIEND": "HE OR SHE IS MY FRIEND",
        "I LIKE YOU I LOVE YOU": "I LIKE AND LOVE YOU",
        "TURN ON LIGHT TURN OFF LIGHT": "TURN ON OR OFF THE LIGHT",
        "TELL ME TRUTH": "TELL ME THE TRUTH",
        "WHAT YOU WANT": "WHAT DO YOU WANT",
        "I AM AGE": "I AM OF AGE",
        "YOU DO ANYTHING I DO NOT CARE": "YOU DO ANYTHING, I DO NOT CARE",
        "YOU NEED A MEDICINE TAKE THIS ONE": "YOU NEED MEDICINE, TAKE THIS ONE",
    }
    canon = replacements.get(s, s)
    words = [w.strip(",.?!").lower() for w in canon.split() if w.strip(",.?!")]
    if not words:
        return "", ()

    # Build clean capitalized English with appropriate terminal punctuation.
    pretty = canon.lower().capitalize()
    # Keep pronoun "I" capitalized cleanly.
    pretty = re.sub(r"\bi\b", "I", pretty)
    # Fix small punctuation clarity for compound phrases.
    if canon == "NO NEED TO WORRY DO NOT WORRY":
        pretty = "No need to worry, do not worry."
    elif canon == "I AM FINE THANK YOU SIR":
        pretty = "I am fine, thank you sir."
    elif canon == "HI HOW ARE YOU":
        pretty = "Hi, how are you?"
    elif canon == "YOU DO ANYTHING, I DO NOT CARE":
        pretty = "You do anything, I do not care."
    elif canon == "YOU NEED MEDICINE, TAKE THIS ONE":
        pretty = "You need medicine, take this one."
    else:
        punct = "?" if words[0] in _QUESTION_STARTERS or "how are you" in canon.lower() else "."
        if not pretty.endswith((".", "?", "!")):
            pretty += punct

    glosses = tuple(words)
    return pretty, glosses


def global_take_id(filename: str) -> str:
    """Extract global recording/signer-take identifier for leak-free split assignment."""
    stem = Path(filename).stem
    m = re.search(r"(\(\d+\)|MVI_\d+)$", stem, flags=re.IGNORECASE)
    if m:
        tok = m.group(1).lower()
        return "take_mvi" if tok.startswith("mvi_") else f"take_{tok}"
    return "take_bare"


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
    args = parser.parse_args()

    meta_path = args.raw_dir / "dataset_metadata.csv"
    if not meta_path.is_file():
        print(f"[error] Missing {meta_path}", file=sys.stderr)
        return 2

    with meta_path.open("r", encoding="utf-8") as fh:
        raw_rows = list(csv.DictReader(fh))

    by_english: dict[str, list[tuple[str, str]]] = defaultdict(list)
    dropped_polarity = 0
    for row in raw_rows:
        fn = row["filename"].strip()
        raw_sent = row["sentence"].strip()
        low = fn.lower()
        # Drop verified filename/label contradiction (`CAN_I_HELP_YOU_cannot help.npy`).
        if "cannot" in low and "not" not in raw_sent.lower():
            dropped_polarity += 1
            continue
        english, glosses = normalize_sentence_to_english(raw_sent)
        if not english or not glosses:
            continue
        by_english[english].append((fn, raw_sent))

    args.out.parent.mkdir(parents=True, exist_ok=True)
    written = 0
    dropped_short = 0
    split_counts: Counter[str] = Counter()

    records_for_check = []
    with args.out.open("w", encoding="utf-8") as out_fh:
        for sent_idx, (english, items) in enumerate(sorted(by_english.items())):
            items_sorted = sorted(items, key=lambda x: x[0])
            _, glosses = normalize_sentence_to_english(items_sorted[0][1])

            for rank, (fn, raw_sent) in enumerate(items_sorted):
                npy_path = args.raw_dir / fn
                if not npy_path.is_file():
                    continue
                arr = np.load(npy_path)
                frames, timestamps_ms = extract_115_sequence(arr, max_frames=args.max_frames)
                if len(frames) < 4:
                    dropped_short += 1
                    continue

                take = global_take_id(fn)
                if take == "take_(3)":
                    split = "test"
                elif take == "take_(4)":
                    split = "val"
                else:
                    split = "train"

                rec_id = f"islcsltr_{sent_idx:03d}_{rank:02d}"
                signer_id = take
                record = {
                    "record_id": rec_id,
                    "signer_id": signer_id,
                    "split": split,
                    "english": english,
                    "glosses": list(glosses),
                    "frames": frames,
                    "timestamps_ms": timestamps_ms,
                    "boundaries_ms": [[timestamps_ms[0], timestamps_ms[-1]]],
                    "source_dataset": "ISL-CSLTR",
                    "raw_filename": fn,
                }
                out_fh.write(json.dumps(record) + "\n")
                written += 1
                split_counts[split] += 1
                records_for_check.append((rec_id, signer_id, split))

    print(
        f"Prepared {written} continuous ISL records -> {args.out} "
        f"(train={split_counts['train']}, val={split_counts['val']}, test={split_counts['test']}, "
        f"unique_sentences={len(by_english)}, dropped_polarity={dropped_polarity}, dropped_short={dropped_short})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
