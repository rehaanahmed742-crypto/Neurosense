"""Validate a user-supplied ISL manifest; never infer signers or split labels.

CSV columns: sample_id,path,label,signer_id,utterance_id,view,split.
Optional sha256 values are verified against the file contents. Paths must be
relative to the supplied dataset root. No data is downloaded or modified.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import math
from collections import Counter, defaultdict
from pathlib import Path

REQUIRED = ("sample_id", "path", "label", "signer_id", "utterance_id", "view", "split")
SPLITS = {"train", "val", "test"}


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _inspect_video(path: Path) -> dict:
    try:
        import cv2
    except ImportError as exc:
        raise RuntimeError("--inspect-video requires OpenCV") from exc
    capture = cv2.VideoCapture(str(path))
    try:
        ok, frame = capture.read()
        fps = float(capture.get(cv2.CAP_PROP_FPS))
        frames = int(capture.get(cv2.CAP_PROP_FRAME_COUNT))
        if not capture.isOpened() or not ok or frame is None:
            raise ValueError("first frame could not be decoded")
        if not math.isfinite(fps) or fps <= 0 or frames <= 0:
            raise ValueError("invalid reported FPS or frame count")
        return {"fps": fps, "frames": frames, "duration_s_reported": frames / fps,
                "width": int(frame.shape[1]), "height": int(frame.shape[0])}
    finally:
        capture.release()


def validate_manifest(manifest: Path, dataset_root: Path, *,
                      hash_files: bool = False, inspect_video: bool = False) -> dict:
    root = dataset_root.resolve(strict=True)
    if not root.is_dir():
        raise ValueError("dataset root is not a directory")
    errors: list[str] = []
    warnings: list[str] = []
    rows: list[dict[str, str]] = []
    with manifest.open(encoding="utf-8-sig", newline="") as source:
        reader = csv.DictReader(source)
        if not reader.fieldnames or any(c not in reader.fieldnames for c in REQUIRED):
            raise ValueError(f"manifest must contain columns: {', '.join(REQUIRED)}")
        if len(set(reader.fieldnames)) != len(reader.fieldnames):
            raise ValueError("manifest has duplicate column names")
        for line, raw in enumerate(reader, start=2):
            if None in raw:
                errors.append(f"line {line}: extra CSV fields")
                continue
            row = {k: (raw.get(k) or "").strip() for k in (*REQUIRED, "sha256")}
            missing = [key for key in REQUIRED if not row[key]]
            if missing:
                errors.append(f"line {line}: empty fields: {', '.join(missing)}")
                continue
            if row["split"] not in SPLITS:
                errors.append(f"line {line}: split must be train, val, or test")
                continue
            row["_line"] = str(line)
            rows.append(row)

    ids: set[str] = set()
    seen_paths: set[Path] = set()
    hashes: dict[str, tuple[str, str]] = {}
    signers: dict[str, set[str]] = defaultdict(set)
    utterances: dict[str, list[dict[str, str]]] = defaultdict(list)
    counts: Counter[str] = Counter()
    classes: Counter[str] = Counter()
    views: Counter[str] = Counter()
    train_classes: set[str] = set()
    other_classes: set[str] = set()
    videos: dict[str, dict] = {}
    for row in rows:
        line, sid, split = row["_line"], row["sample_id"], row["split"]
        if sid in ids:
            errors.append(f"line {line}: duplicate sample_id {sid}")
        ids.add(sid)
        signers[row["signer_id"]].add(split)
        utterances[row["utterance_id"]].append(row)
        counts[split] += 1
        classes[row["label"]] += 1
        views[row["view"]] += 1
        (train_classes if split == "train" else other_classes).add(row["label"])
        relative = Path(row["path"])
        if relative.is_absolute():
            errors.append(f"line {line}: path must be relative to dataset root")
            continue
        target = (root / relative).resolve()
        if not target.is_relative_to(root):
            errors.append(f"line {line}: path escapes dataset root")
            continue
        if target in seen_paths:
            errors.append(f"line {line}: path reused by multiple samples")
        seen_paths.add(target)
        if not target.is_file():
            errors.append(f"line {line}: missing file {row['path']}")
            continue
        expected = row["sha256"].lower()
        if expected and (len(expected) != 64 or any(c not in "0123456789abcdef" for c in expected)):
            errors.append(f"line {line}: invalid sha256")
            continue
        if hash_files or expected:
            try:
                digest = _sha256(target)
            except OSError as exc:
                errors.append(f"line {line}: could not hash file: {exc}")
                continue
            if expected and digest != expected:
                errors.append(f"line {line}: sha256 mismatch")
            previous = hashes.get(digest)
            if previous:
                detail = f"line {line}: identical file content to {previous[0]}"
                (errors if previous[1] != split else warnings).append(detail)
            else:
                hashes[digest] = (sid, split)
        if inspect_video:
            try:
                videos[sid] = _inspect_video(target)
            except (OSError, ValueError) as exc:
                errors.append(f"line {line}: unreadable video: {exc}")

    for signer, assigned in signers.items():
        if len(assigned) > 1:
            errors.append(f"signer {signer} appears in multiple splits: {sorted(assigned)}")
    for uid, group in utterances.items():
        for key in ("signer_id", "label", "split"):
            if len({r[key] for r in group}) > 1:
                errors.append(f"utterance {uid} has inconsistent {key} across views")
    for split in sorted(SPLITS - counts.keys()):
        errors.append(f"missing split: {split}")
    for label in sorted(other_classes - train_classes):
        errors.append(f"evaluation label absent from training: {label}")
    if not hash_files and not any(row["sha256"] for row in rows):
        warnings.append("File content hashes were not checked; duplicates may remain.")
    return {
        "schema_version": 1,
        "samples": len(rows),
        "classes": len(classes),
        "signers": len(signers),
        "split_counts": dict(sorted(counts.items())),
        "class_counts": dict(sorted(classes.items())),
        "view_counts": dict(sorted(views.items())),
        "inspected_videos": videos,
        "errors": errors,
        "warnings": warnings,
        "limitations": [
            "Signer and utterance IDs are supplied by the caller and must be independently verified.",
            "Video inspection, when requested, reads the first frame and reported metadata only.",
            "Manifest validation does not establish corpus completeness or annotation correctness.",
        ],
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("dataset_root", type=Path)
    parser.add_argument("--hash-files", action="store_true")
    parser.add_argument("--inspect-video", action="store_true")
    parser.add_argument("--output", type=Path, help="Create a new JSON report (never overwrite)")
    args = parser.parse_args()
    try:
        report = validate_manifest(args.manifest, args.dataset_root,
                                   hash_files=args.hash_files, inspect_video=args.inspect_video)
        data = json.dumps(report, indent=2, ensure_ascii=False) + "\n"
        if args.output:
            with args.output.open("x", encoding="utf-8") as dest:
                dest.write(data)
        else:
            print(data, end="")
        return 1 if report["errors"] else 0
    except (OSError, ValueError, RuntimeError) as exc:
        parser.exit(2, f"validation failed: {exc}\n")


if __name__ == "__main__":
    raise SystemExit(main())
