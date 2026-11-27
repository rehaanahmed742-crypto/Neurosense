"""Prepare a curated 36-class ASL Citizen temporal dataset in JSONL format.

Streams or reads ``ASL_Citizen.zip`` (Microsoft Research, MSRLA non-commercial
research terms), parses ``ASL_Citizen/splits/{train,val,test}.csv``, verifies
strict zero overlap of ``Participant ID`` across all splits, extracts
``30x93 = 2790``-dim ``isl-bimanual-temporal-30x93-v1`` hand landmarks using
MediaPipe ``HandLandmarker`` via ``prepare_include50`` helpers, and immediately
deletes every temporary video clip so zero raw ``.mp4`` videos remain on disk.

Usage:
  PYTHONPATH=engines/python python3 scripts/prepare_asl_citizen.py --stream-zip --plan-only
  PYTHONPATH=engines/python:/run/media/irfan/0ADF-7DAE/.neurosense_vision_pkgs python3 scripts/prepare_asl_citizen.py --stream-zip --resume --download-workers 6
  PYTHONPATH=engines/python:/run/media/irfan/0ADF-7DAE/.neurosense_vision_pkgs python3 scripts/prepare_asl_citizen.py --local-zip /path/to/ASL_Citizen.zip --resume
"""

from __future__ import annotations

import argparse
import csv
import io
import json
import re
import sys
import tempfile
import zipfile
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Sequence

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT / "engines" / "python") not in sys.path:
    sys.path.insert(0, str(ROOT / "engines" / "python"))
if str(ROOT / "scripts") not in sys.path:
    sys.path.insert(0, str(ROOT / "scripts"))

from neurosense_isl.temporal_pipeline import (  # noqa: E402
    TEMPORAL_FEATURE_DIM,
    TEMPORAL_FRAMES,
    TEMPORAL_SCHEMA,
)
from prepare_include50 import (  # noqa: E402
    RangeReader,
    RemoteZipEntry,
    _load_resumed_rows,
    extract_video_temporal_features,
    make_http_range_reader,
    make_mediapipe_frame_extractor,
    read_remote_zip_central_directory,
    read_remote_zip_entry,
)

ASL_CITIZEN_ZIP_URL = (
    "https://download.microsoft.com/download/b/8/8/"
    "b88c0bae-e6c1-43e1-8726-98cf5af36ca4/ASL_Citizen.zip"
)

# Curated 36-class Everyday & Emergency ASL Communication Subset (sorted canonical glosses).
ASL_CITIZEN_36_CLASSES: tuple[str, ...] = (
    "BAD",
    "BATHROOM",
    "CALL",
    "DOCTOR",
    "DRINK",
    "EAT",
    "FAMILY",
    "FINISH",
    "FRIEND",
    "GOOD",
    "HELLO",
    "HELP",
    "HOME",
    "HOSPITAL",
    "HUNGRY",
    "LOVE",
    "MORE",
    "NAME",
    "NEED",
    "NO",
    "PAIN",
    "PLEASE",
    "SICK",
    "SORRY",
    "STOP",
    "THANKYOU",
    "TIRED",
    "UNDERSTAND",
    "WAIT",
    "WANT",
    "WATER",
    "WHAT",
    "WHEN",
    "WHERE",
    "WHO",
    "YES",
)

ASL_CITIZEN_LABEL_MAP: dict[str, int] = {
    gloss: idx for idx, gloss in enumerate(ASL_CITIZEN_36_CLASSES)
}

# Canonical display gloss mapping including numbered ASL-LEX variants present in ASL Citizen.
ASL_CITIZEN_GLOSS_ALIASES: dict[str, str] = {
    **{gloss: gloss for gloss in ASL_CITIZEN_36_CLASSES},
    "DOCTOR1": "DOCTOR",
    "EAT1": "EAT",
    "DRINK1": "DRINK",
    "HOSPITAL1": "HOSPITAL",
    "CALL1": "CALL",
    "WHAT1": "WHAT",
    "WANT1": "WANT",
}

SPLIT_FILENAMES: tuple[tuple[str, str], ...] = (
    ("train", "train.csv"),
    ("val", "val.csv"),
    ("test", "test.csv"),
)


@dataclass(frozen=True)
class AslCitizenEntry:
    """Single curated clip entry parsed from ASL Citizen split CSVs."""

    participant_id: str
    video_file: str
    raw_gloss: str
    asl_lex_code: str
    label: str
    label_index: int
    official_split: str
    video_id: str
    signer_id: str


@dataclass(frozen=True)
class AslCitizenSplitParseResult:
    """Parsed split entries plus participant-overlap and count verification metadata."""

    entries: list[AslCitizenEntry]
    label_map: dict[str, int]
    total_csv_rows_by_split: dict[str, int]
    subset_rows_by_split: dict[str, int]
    all_participants_by_split: dict[str, set[str]]
    subset_participants_by_split: dict[str, set[str]]
    zero_signer_overlap_verified: bool


def normalize_asl_citizen_gloss(raw_gloss: str) -> str | None:
    """Map an ASL Citizen CSV gloss to one of the 36 canonical display glosses, or ``None``."""
    cleaned = re.sub(r"[^A-Z0-9]", "", raw_gloss.strip().upper())
    if not cleaned:
        return None
    return ASL_CITIZEN_GLOSS_ALIASES.get(cleaned)


def verify_zero_participant_overlap(
    participants_by_split: dict[str, set[str]],
    *,
    context: str = "ASL Citizen splits",
) -> dict[str, int]:
    """Verify strict zero overlap of ``Participant ID`` across train, val, and test."""
    train = participants_by_split.get("train", set())
    val = participants_by_split.get("val", set())
    test = participants_by_split.get("test", set())

    overlaps = {
        "train_val": sorted(train & val),
        "train_test": sorted(train & test),
        "val_test": sorted(val & test),
    }
    non_empty = {pair: ids for pair, ids in overlaps.items() if ids}
    if non_empty:
        details = "; ".join(
            f"{pair}: {ids[:5]}{'...' if len(ids) > 5 else ''} ({len(ids)} shared)"
            for pair, ids in non_empty.items()
        )
        raise ValueError(f"Participant ID overlap detected in {context}: {details}")

    return {
        "train_val_overlap": 0,
        "train_test_overlap": 0,
        "val_test_overlap": 0,
    }


def _resolve_split_csv_path(base_dir: Path, filename: str) -> Path:
    direct = base_dir / filename
    if direct.is_file():
        return direct
    nested = base_dir / "splits" / filename
    if nested.is_file():
        return nested
    prefixed = base_dir / "ASL_Citizen" / "splits" / filename
    if prefixed.is_file():
        return prefixed
    return direct


def parse_asl_citizen_splits(splits_dir: str | Path) -> AslCitizenSplitParseResult:
    """Parse ``train.csv``, ``val.csv``, ``test.csv`` and enforce zero signer overlap."""
    base = Path(splits_dir)
    entries: list[AslCitizenEntry] = []
    seen_video_ids: set[str] = set()
    total_csv_rows_by_split: dict[str, int] = {"train": 0, "val": 0, "test": 0}
    subset_rows_by_split: dict[str, int] = {"train": 0, "val": 0, "test": 0}
    all_participants_by_split: dict[str, set[str]] = {
        "train": set(),
        "val": set(),
        "test": set(),
    }
    subset_participants_by_split: dict[str, set[str]] = {
        "train": set(),
        "val": set(),
        "test": set(),
    }

    for split_name, filename in SPLIT_FILENAMES:
        csv_path = _resolve_split_csv_path(base, filename)
        if not csv_path.is_file():
            raise FileNotFoundError(f"ASL Citizen split CSV not found: {csv_path}")

        with csv_path.open("r", encoding="utf-8-sig", newline="") as handle:
            reader = csv.DictReader(handle)
            if reader.fieldnames is None:
                raise ValueError(f"empty CSV file: {csv_path}")
            normalized_fields = {name.strip(): name for name in reader.fieldnames if name}
            for required_col in ("Participant ID", "Video file", "Gloss"):
                if required_col not in normalized_fields:
                    raise ValueError(
                        f"{csv_path}: missing required column {required_col!r}; "
                        f"found {reader.fieldnames}"
                    )

            pid_col = normalized_fields["Participant ID"]
            vid_col = normalized_fields["Video file"]
            gloss_col = normalized_fields["Gloss"]
            lex_col = normalized_fields.get("ASL-LEX Code")

            for row_num, raw_row in enumerate(reader, start=2):
                participant_id = str(raw_row.get(pid_col) or "").strip()
                video_file = str(raw_row.get(vid_col) or "").strip()
                raw_gloss = str(raw_row.get(gloss_col) or "").strip()
                asl_lex_code = str(raw_row.get(lex_col) or "").strip() if lex_col else ""

                if not participant_id or not video_file or not raw_gloss:
                    raise ValueError(
                        f"{csv_path}:{row_num}: empty required field in row {raw_row!r}"
                    )

                total_csv_rows_by_split[split_name] += 1
                all_participants_by_split[split_name].add(participant_id)

                canonical_label = normalize_asl_citizen_gloss(raw_gloss)
                if canonical_label is None:
                    continue

                norm_video_file = video_file.replace("\\", "/").lstrip("/")
                video_id = norm_video_file
                if video_id in seen_video_ids:
                    raise ValueError(
                        f"{csv_path}:{row_num}: duplicate video_id {video_id!r} across splits"
                    )
                seen_video_ids.add(video_id)

                subset_rows_by_split[split_name] += 1
                subset_participants_by_split[split_name].add(participant_id)

                entries.append(
                    AslCitizenEntry(
                        participant_id=participant_id,
                        video_file=norm_video_file,
                        raw_gloss=raw_gloss,
                        asl_lex_code=asl_lex_code,
                        label=canonical_label,
                        label_index=ASL_CITIZEN_LABEL_MAP[canonical_label],
                        official_split=split_name,
                        video_id=video_id,
                        signer_id=participant_id,
                    )
                )

    verify_zero_participant_overlap(
        all_participants_by_split,
        context="all ASL Citizen CSV rows",
    )
    verify_zero_participant_overlap(
        subset_participants_by_split,
        context="36-class ASL Citizen subset",
    )

    return AslCitizenSplitParseResult(
        entries=entries,
        label_map=dict(ASL_CITIZEN_LABEL_MAP),
        total_csv_rows_by_split=total_csv_rows_by_split,
        subset_rows_by_split=subset_rows_by_split,
        all_participants_by_split=all_participants_by_split,
        subset_participants_by_split=subset_participants_by_split,
        zero_signer_overlap_verified=True,
    )


def _find_archive_member(
    member_names: Sequence[str],
    expected_suffixes: Sequence[str],
) -> str | None:
    normalized_targets = [s.replace("\\", "/").lstrip("/").lower() for s in expected_suffixes]
    lowered_members = [
        (name, name.replace("\\", "/").lstrip("/").lower()) for name in member_names
    ]
    for target in normalized_targets:
        for orig_name, norm_name in lowered_members:
            if norm_name == target or norm_name.endswith("/" + target):
                return orig_name
    return None


def _build_video_member_index(member_names: Sequence[str]) -> dict[str, str]:
    """Index archive members by normalized relative path and basename for fast lookup."""
    index: dict[str, str] = {}
    for name in member_names:
        norm = name.replace("\\", "/").lstrip("/").lower()
        if not norm or norm.endswith("/"):
            continue
        index.setdefault(norm, name)
        if "/videos/" in norm:
            after_videos = norm.split("/videos/", 1)[1]
            index.setdefault(f"videos/{after_videos}", name)
            index.setdefault(after_videos, name)
        elif norm.startswith("videos/"):
            index.setdefault(norm[len("videos/") :], name)
        basename = norm.rsplit("/", 1)[-1]
        index.setdefault(f"__basename__:{basename}", name)
    return index


def _lookup_video_member(
    member_index: dict[str, str],
    entry: AslCitizenEntry,
) -> str | None:
    rel = entry.video_file.replace("\\", "/").lstrip("/").lower()
    candidates = (
        f"asl_citizen/videos/{rel}",
        f"videos/{rel}",
        rel,
        f"__basename__:{rel.rsplit('/', 1)[-1]}",
    )
    for key in candidates:
        match = member_index.get(key)
        if match is not None:
            return match
    return None


def _split_csvs_cached(raw_dir: Path) -> bool:
    return all(_resolve_split_csv_path(raw_dir, fname).is_file() for _, fname in SPLIT_FILENAMES)


def _write_split_csv_to_raw(raw_dir: Path, filename: str, payload: bytes) -> None:
    splits_dir = raw_dir / "splits"
    splits_dir.mkdir(parents=True, exist_ok=True)
    (splits_dir / filename).write_bytes(payload)


def _process_asl_clip(
    *,
    entry: AslCitizenEntry,
    write_clip: Callable[[Any], None],
    extractor: Callable[[Path], Sequence[Any]],
    out_stream: Any,
    written_by_split: dict[str, int],
    failed_videos: list[dict[str, str]],
) -> bool:
    suffix = Path(entry.video_file).suffix or ".mp4"
    tmp_path: Path | None = None
    try:
        with tempfile.NamedTemporaryFile(suffix=suffix, delete=False) as tmp_file:
            tmp_path = Path(tmp_file.name)
            write_clip(tmp_file)
        features = extract_video_temporal_features(
            tmp_path,
            extractor,
            target_frames=TEMPORAL_FRAMES,
        )
    except Exception as error:  # pragma: no cover - runtime extraction guard
        failed_videos.append({"video_id": entry.video_id, "error": str(error)})
        return False
    finally:
        if tmp_path is not None and tmp_path.exists():
            tmp_path.unlink()

    row = {
        "schema": TEMPORAL_SCHEMA,
        "feature_schema": TEMPORAL_SCHEMA,
        "label": entry.label,
        "label_index": entry.label_index,
        "raw_gloss": entry.raw_gloss,
        "asl_lex_code": entry.asl_lex_code,
        "signer_id": entry.signer_id,
        "video_id": entry.video_id,
        "official_split": entry.official_split,
        "landmarks": features,
    }
    out_stream.write(json.dumps(row) + "\n")
    out_stream.flush()
    written_by_split[entry.official_split] += 1
    return True


def _build_class_counts(entries: Sequence[AslCitizenEntry]) -> dict[str, int]:
    counts: dict[str, int] = {gloss: 0 for gloss in ASL_CITIZEN_36_CLASSES}
    for entry in entries:
        counts[entry.label] = counts.get(entry.label, 0) + 1
    return counts


def prepare_asl_citizen_dataset(
    *,
    raw_dir: Path,
    output_path: Path,
    stats_path: Path,
    landmarker_model: Path,
    local_zip: Path | None = None,
    stream_zip: bool = False,
    zip_url: str = ASL_CITIZEN_ZIP_URL,
    resume: bool = False,
    plan_only: bool = False,
    max_videos: int | None = None,
    download_workers: int = 6,
    frame_extractor: Callable[[Path], Sequence[Any]] | None = None,
    range_reader_factory: Callable[[str], RangeReader] | None = None,
) -> dict[str, Any]:
    """Prepare the 36-class ASL Citizen temporal dataset without retaining raw videos."""
    use_remote_stream = range_reader_factory is not None or (
        stream_zip and local_zip is None
    )

    remote_reader: RangeReader | None = None
    remote_entries: list[RemoteZipEntry] = []
    remote_total_size = 0

    def _get_remote_cd() -> tuple[RangeReader, list[RemoteZipEntry], int]:
        nonlocal remote_reader, remote_entries, remote_total_size
        if remote_reader is None:
            remote_reader = (
                range_reader_factory(zip_url)
                if range_reader_factory is not None
                else make_http_range_reader(zip_url)
            )
            remote_entries, remote_total_size = read_remote_zip_central_directory(remote_reader)
        return remote_reader, remote_entries, remote_total_size

    if not _split_csvs_cached(raw_dir):
        if local_zip is not None:
            if not local_zip.is_file():
                raise FileNotFoundError(f"local ASL_Citizen.zip not found: {local_zip}")
            with zipfile.ZipFile(local_zip, "r") as zf:
                names = zf.namelist()
                for _, fname in SPLIT_FILENAMES:
                    member = _find_archive_member(
                        names,
                        (f"ASL_Citizen/splits/{fname}", f"splits/{fname}", fname),
                    )
                    if member is None:
                        raise FileNotFoundError(
                            f"{fname} not found inside local ZIP: {local_zip}"
                        )
                    _write_split_csv_to_raw(raw_dir, fname, zf.read(member))
        elif use_remote_stream:
            reader, entries_cd, total_sz = _get_remote_cd()
            by_name = {item.filename: item for item in entries_cd}
            names = list(by_name.keys())
            for _, fname in SPLIT_FILENAMES:
                member = _find_archive_member(
                    names,
                    (f"ASL_Citizen/splits/{fname}", f"splits/{fname}", fname),
                )
                if member is None:
                    raise FileNotFoundError(f"{fname} not found in remote ZIP {zip_url}")
                _write_split_csv_to_raw(
                    raw_dir,
                    fname,
                    read_remote_zip_entry(reader, by_name[member], total_sz),
                )
        else:
            raise FileNotFoundError(
                f"ASL Citizen split CSVs not found under {raw_dir}; "
                "pass --stream-zip or --local-zip"
            )

    parsed = parse_asl_citizen_splits(raw_dir)
    entries = parsed.entries
    class_counts = _build_class_counts(entries)

    participants_summary = {
        "all_csv_rows": {k: len(v) for k, v in parsed.all_participants_by_split.items()},
        "subset_36_classes": {
            k: len(v) for k, v in parsed.subset_participants_by_split.items()
        },
        "zero_signer_overlap_verified": parsed.zero_signer_overlap_verified,
        "train_val_overlap": 0,
        "train_test_overlap": 0,
        "val_test_overlap": 0,
    }

    if plan_only:
        plan: dict[str, Any] = {
            "status": "plan_only",
            "source": "Microsoft ASL Citizen (MSRLA Non-Commercial Research Only)",
            "zip_url": zip_url,
            "local_zip": str(local_zip) if local_zip is not None else None,
            "feature_schema": TEMPORAL_SCHEMA,
            "temporal_frames": TEMPORAL_FRAMES,
            "feature_dim": TEMPORAL_FEATURE_DIM,
            "num_classes": len(parsed.label_map),
            "classes": list(ASL_CITIZEN_36_CLASSES),
            "total_csv_rows_by_split": parsed.total_csv_rows_by_split,
            "expected_entries": len(entries),
            "expected_split_counts": parsed.subset_rows_by_split,
            "participants": participants_summary,
            "class_counts": class_counts,
        }
        if local_zip is not None and local_zip.is_file():
            with zipfile.ZipFile(local_zip, "r") as zf:
                idx = _build_video_member_index(zf.namelist())
                plan["matched_archive_videos"] = sum(
                    1 for entry in entries if _lookup_video_member(idx, entry) is not None
                )
        elif use_remote_stream:
            _, entries_cd, total_sz = _get_remote_cd()
            idx = _build_video_member_index([item.filename for item in entries_cd])
            plan["remote_zip_bytes"] = total_sz
            plan["remote_zip_entries"] = len(entries_cd)
            plan["matched_archive_videos"] = sum(
                1 for entry in entries if _lookup_video_member(idx, entry) is not None
            )
        return plan

    if local_zip is None and not use_remote_stream:
        raise ValueError("Specify --stream-zip or --local-zip to extract video features")
    if local_zip is not None and not local_zip.is_file():
        raise FileNotFoundError(f"local ASL_Citizen.zip not found: {local_zip}")

    resumed_existing = 0
    resumed_by_split: dict[str, int] = {"train": 0, "val": 0, "test": 0}
    append_mode = False
    if resume:
        existing_ids, resumed_by_split, append_mode = _load_resumed_rows(output_path)
        resumed_existing = len(existing_ids)
    else:
        existing_ids = set()

    pending_entries = [entry for entry in entries if entry.video_id not in existing_ids]
    if max_videos is not None:
        pending_entries = pending_entries[: max(0, max_videos)]

    written_by_split: dict[str, int] = {"train": 0, "val": 0, "test": 0}
    failed_videos: list[dict[str, str]] = []
    unmatched_videos: list[str] = []
    written = 0

    output_path.parent.mkdir(parents=True, exist_ok=True)
    file_mode = "a" if append_mode else "w"

    with output_path.open(file_mode, encoding="utf-8") as out_stream:
        if pending_entries:
            extractor = (
                frame_extractor
                if frame_extractor is not None
                else make_mediapipe_frame_extractor(
                    landmarker_model, target_frames=TEMPORAL_FRAMES
                )
            )

            if local_zip is not None:
                with zipfile.ZipFile(local_zip, "r") as zf:
                    member_index = _build_video_member_index(zf.namelist())
                    for entry in pending_entries:
                        member = _lookup_video_member(member_index, entry)
                        if member is None:
                            unmatched_videos.append(entry.video_id)
                            continue

                        def _copy_local(
                            dst: Any, archive: zipfile.ZipFile = zf, name: str = member
                        ) -> None:
                            with archive.open(name, "r") as src:
                                while True:
                                    chunk = src.read(1024 * 1024)
                                    if not chunk:
                                        break
                                    dst.write(chunk)

                        if _process_asl_clip(
                            entry=entry,
                            write_clip=_copy_local,
                            extractor=extractor,
                            out_stream=out_stream,
                            written_by_split=written_by_split,
                            failed_videos=failed_videos,
                        ):
                            written += 1
            else:
                reader, entries_cd, total_sz = _get_remote_cd()
                remote_by_name = {item.filename: item for item in entries_cd}
                member_index = _build_video_member_index(list(remote_by_name.keys()))

                matched_items: list[tuple[AslCitizenEntry, RemoteZipEntry]] = []
                for entry in pending_entries:
                    member = _lookup_video_member(member_index, entry)
                    if member is None:
                        unmatched_videos.append(entry.video_id)
                        continue
                    matched_items.append((entry, remote_by_name[member]))

                workers = max(1, download_workers)
                if workers == 1 or len(matched_items) <= 1:
                    for entry, remote_entry in matched_items:
                        try:
                            payload = read_remote_zip_entry(reader, remote_entry, total_sz)
                        except Exception as exc:
                            failed_videos.append(
                                {"video_id": entry.video_id, "error": f"range fetch failed: {exc}"}
                            )
                            continue
                        if _process_asl_clip(
                            entry=entry,
                            write_clip=lambda f, data=payload: f.write(data),
                            extractor=extractor,
                            out_stream=out_stream,
                            written_by_split=written_by_split,
                            failed_videos=failed_videos,
                        ):
                            written += 1
                else:
                    batch_size = workers * 2
                    for offset in range(0, len(matched_items), batch_size):
                        batch = matched_items[offset : offset + batch_size]
                        with ThreadPoolExecutor(max_workers=workers) as pool:
                            futures = [
                                (
                                    entry,
                                    pool.submit(
                                        read_remote_zip_entry, reader, remote_entry, total_sz
                                    ),
                                )
                                for entry, remote_entry in batch
                            ]
                            for entry, fut in futures:
                                try:
                                    payload = fut.result()
                                except Exception as exc:
                                    failed_videos.append(
                                        {
                                            "video_id": entry.video_id,
                                            "error": f"range fetch failed: {exc}",
                                        }
                                    )
                                    continue
                                if _process_asl_clip(
                                    entry=entry,
                                    write_clip=lambda f, data=payload: f.write(data),
                                    extractor=extractor,
                                    out_stream=out_stream,
                                    written_by_split=written_by_split,
                                    failed_videos=failed_videos,
                                ):
                                    written += 1

    summary: dict[str, Any] = {
        "source": "Microsoft ASL Citizen (MSRLA Non-Commercial Research Only)",
        "zip_url": zip_url,
        "mode": "local_zip" if local_zip is not None else "stream_zip",
        "feature_schema": TEMPORAL_SCHEMA,
        "temporal_frames": TEMPORAL_FRAMES,
        "feature_dim": TEMPORAL_FEATURE_DIM,
        "num_classes": len(parsed.label_map),
        "classes": list(ASL_CITIZEN_36_CLASSES),
        "total_csv_rows_by_split": parsed.total_csv_rows_by_split,
        "expected_entries": len(entries),
        "expected_split_counts": parsed.subset_rows_by_split,
        "participants": participants_summary,
        "class_counts": class_counts,
        "stream_zip": bool(use_remote_stream),
        "resume": resume,
        "resumed_existing": resumed_existing,
        "resumed_by_split": resumed_by_split,
        "written": written,
        "written_by_split": written_by_split,
        "total_written": resumed_existing + written,
        "unmatched_videos": unmatched_videos,
        "failed_videos": failed_videos,
        "raw_videos_retained": 0,
        "output_path": str(output_path),
    }
    stats_path.parent.mkdir(parents=True, exist_ok=True)
    stats_path.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    return summary


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--raw-dir",
        type=Path,
        default=ROOT / "datasets/raw/asl_citizen",
        help="Directory holding cached ASL Citizen split CSVs (zero videos stored)",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=ROOT / "datasets/processed/asl_citizen_temporal.jsonl",
        help="Destination JSONL path",
    )
    parser.add_argument(
        "--stats",
        type=Path,
        default=ROOT / "datasets/documentation/asl_citizen_preparation_stats.json",
        help="Destination preparation stats & zero-overlap verification JSON path",
    )
    parser.add_argument(
        "--landmarker-model",
        type=Path,
        default=ROOT / "apps/flutter_app/assets/mediapipe/hand_landmarker.task",
        help="Path to MediaPipe hand_landmarker.task bundle",
    )
    parser.add_argument(
        "--local-zip",
        type=Path,
        default=None,
        help="Optional path to a local ASL_Citizen.zip archive",
    )
    parser.add_argument(
        "--stream-zip",
        action="store_true",
        help="Stream matching clips from ASL_Citizen.zip via HTTP Range requests",
    )
    parser.add_argument(
        "--zip-url",
        type=str,
        default=ASL_CITIZEN_ZIP_URL,
        help="Official ASL_Citizen.zip URL for HTTP Range streaming",
    )
    parser.add_argument(
        "--plan-only",
        action="store_true",
        help="Parse splits, verify zero participant overlap, and print plan without extracting clips",
    )
    parser.add_argument(
        "--resume",
        action="store_true",
        help="Append to --output skipping already written video_id rows",
    )
    parser.add_argument(
        "--download-workers",
        type=int,
        default=6,
        help="Concurrent HTTP Range download workers when streaming (default: 6)",
    )
    parser.add_argument(
        "--max-videos",
        type=int,
        default=None,
        help="Optional cap on newly processed videos",
    )
    args = parser.parse_args(argv)

    summary = prepare_asl_citizen_dataset(
        raw_dir=args.raw_dir,
        output_path=args.output,
        stats_path=args.stats,
        landmarker_model=args.landmarker_model,
        local_zip=args.local_zip,
        stream_zip=args.stream_zip,
        zip_url=args.zip_url,
        resume=args.resume,
        plan_only=args.plan_only,
        max_videos=args.max_videos,
        download_workers=args.download_workers,
    )
    print(json.dumps(summary, indent=2))
    if args.plan_only:
        return 0
    return 0 if summary["total_written"] > 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
