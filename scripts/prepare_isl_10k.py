"""Enumerate and stream-extract the 12,607+ video Indian Sign Language Data.gov corpus.

Queries Hugging Face dataset ``silentone0725/Indian_Sign_Language_Data.gov_Rencoded``
across directories ``A``-``Z`` and ``Numbers`` (following RFC 8288 ``Link: <...>; rel="next"``
and cursor pagination so >1000 entries per directory are never truncated), normalizes
filenames into clean sign labels + variant tags, and streams one ``.mp4`` at a time
to extract ``30x93 = 2790``-dim ``isl-bimanual-temporal-30x93-v1`` landmarks via
``prepare_include50`` helpers while immediately deleting every temporary video.

Usage:
  PYTHONPATH=engines/python python3 scripts/prepare_isl_10k.py --plan-only
  PYTHONPATH=engines/python python3 scripts/prepare_isl_10k.py --stream --resume --max-videos 50 --workers 4
"""

from __future__ import annotations

import argparse
import json
import os
import re
import string
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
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
    _HTTP_DEFAULT_HEADERS,
    _load_resumed_rows,
    extract_video_temporal_features,
    make_mediapipe_frame_extractor,
)

HF_DATASET_REPO = "silentone0725/Indian_Sign_Language_Data.gov_Rencoded"
HF_TREE_API_BASE = f"https://huggingface.co/api/datasets/{HF_DATASET_REPO}/tree/main"
HF_RESOLVE_BASE = f"https://huggingface.co/datasets/{HF_DATASET_REPO}/resolve/main"
ISL_10K_FOLDERS: tuple[str, ...] = (*string.ascii_uppercase, "Numbers")
VIDEO_EXTENSIONS = frozenset({".mp4", ".mov", ".m4v", ".avi", ".mkv", ".webm"})

_NEXT_LINK_RE = re.compile(r'<([^>]+)>\s*;\s*[^,]*\brel\s*=\s*"?next"?', re.IGNORECASE)
_VARIANT_PAREN_RE = re.compile(
    r"\s*\(("
    r"Sign[\s_]*\d+"
    r"|Sign[\s_]+(?:and|&)[\s_]+Explanation"
    r"|Explanation"
    r"|Variant[\s_]*\d+"
    r"|Part[\s_]*\d+"
    r"|\d+"
    r")\)\s*$",
    re.IGNORECASE,
)


@dataclass(frozen=True)
class Isl10kVideoEntry:
    """Single video discovered in the HF Indian Sign Language Data.gov repository."""

    path: str
    category: str
    label: str
    variant_tag: str
    size_bytes: int

    @property
    def signer_id(self) -> str:
        stem = Path(self.path).stem
        return f"isl10k_{self.category}_{stem}"

    @property
    def resolve_url(self) -> str:
        encoded = urllib.parse.quote(self.path.lstrip("/"), safe="/")
        return f"{HF_RESOLVE_BASE}/{encoded}"


TreePageFetcher = Callable[[str], tuple[list[dict[str, Any]], str | None]]
StreamOpener = Callable[[Isl10kVideoEntry], Any]


def parse_next_link_header(link_header: str | None) -> str | None:
    """Extract the ``rel=\"next\"`` URL from an HTTP ``Link`` header, if present."""
    if not link_header:
        return None
    for segment in link_header.split(","):
        match = _NEXT_LINK_RE.search(segment.strip())
        if match:
            return match.group(1).strip()
    return None


def normalize_isl_10k_filename(path_or_name: str) -> tuple[str, str]:
    """Normalize an ISL 10k video filename into ``(clean_label, variant_tag)``.

    Examples:
      ``A/Aadhar_Card.mp4`` -> ``("Aadhar Card", "")``
      ``A/Association_(Sign_2).mp4`` -> ``("Association", "Sign 2")``
      ``A/Aam_Aadmi_Party_(AAP)_(Sign_2).mp4`` -> ``("Aam Aadmi Party (AAP)", "Sign 2")``
      ``Numbers/10_Ten.mp4`` -> ``("10 Ten", "")``
    """
    raw_name = path_or_name.replace("\\", "/").rsplit("/", 1)[-1]
    unquoted = urllib.parse.unquote(raw_name)
    stem = Path(unquoted).stem

    variants: list[str] = []
    current = stem.strip()
    while True:
        match = _VARIANT_PAREN_RE.search(current)
        if not match:
            break
        raw_variant = " ".join(match.group(1).replace("_", " ").split())
        if raw_variant:
            variants.append(raw_variant)
        current = current[: match.start()].rstrip(" _-")

    label = " ".join(current.replace("_", " ").split())
    if not label:
        label = " ".join(stem.replace("_", " ").split())
    variant_tag = " / ".join(reversed(variants))
    return label, variant_tag


def _fetch_hf_tree_page(url: str, *, timeout: int = 30, max_retries: int = 5) -> tuple[list[dict[str, Any]], str | None]:
    last_error: Exception | None = None
    for attempt in range(max_retries):
        req = urllib.request.Request(url, headers=_HTTP_DEFAULT_HEADERS)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as response:
                payload = json.loads(response.read().decode("utf-8"))
                if not isinstance(payload, list):
                    raise ValueError(f"unexpected HF tree response at {url}: {type(payload).__name__}")
                next_url = parse_next_link_header(response.headers.get("Link"))
                return payload, next_url
        except urllib.error.HTTPError as exc:
            last_error = exc
            if exc.code in (429, 500, 502, 503, 504) and attempt + 1 < max_retries:
                time.sleep(min(2**attempt, 20))
                continue
            raise
        except (urllib.error.URLError, TimeoutError, OSError) as exc:
            last_error = exc
            if attempt + 1 < max_retries:
                time.sleep(min(2**attempt, 20))
                continue
            raise
    raise RuntimeError(f"failed to fetch HF tree page {url}: {last_error}")


def enumerate_isl_10k_videos(
    folders: Sequence[str] = ISL_10K_FOLDERS,
    *,
    page_fetcher: TreePageFetcher | None = None,
) -> list[Isl10kVideoEntry]:
    """Enumerate all video files across ``A``-``Z`` and ``Numbers`` with full pagination."""
    fetcher = page_fetcher if page_fetcher is not None else _fetch_hf_tree_page
    entries: list[Isl10kVideoEntry] = []
    seen_paths: set[str] = set()

    for folder in folders:
        next_url: str | None = f"{HF_TREE_API_BASE}/{urllib.parse.quote(folder)}"
        visited_urls: set[str] = set()
        while next_url and next_url not in visited_urls:
            visited_urls.add(next_url)
            items, next_url = fetcher(next_url)
            for item in items:
                if item.get("type") != "file":
                    continue
                path = str(item.get("path") or "").strip()
                if not path or path in seen_paths:
                    continue
                if Path(path).suffix.lower() not in VIDEO_EXTENSIONS:
                    continue
                seen_paths.add(path)
                label, variant_tag = normalize_isl_10k_filename(path)
                size_bytes = int(item.get("size") or 0)
                entries.append(
                    Isl10kVideoEntry(
                        path=path,
                        category=folder,
                        label=label,
                        variant_tag=variant_tag,
                        size_bytes=size_bytes,
                    )
                )

    return entries


def build_isl_10k_plan(
    entries: Sequence[Isl10kVideoEntry],
    *,
    plan_path: Path | None = None,
) -> dict[str, Any]:
    """Summarize total videos, unique normalized classes, size in GiB, and folder counts."""
    total_bytes = sum(e.size_bytes for e in entries)
    unique_labels = sorted({e.label for e in entries})
    per_folder: dict[str, int] = {}
    for e in entries:
        per_folder[e.category] = per_folder.get(e.category, 0) + 1

    plan: dict[str, Any] = {
        "status": "plan_only",
        "dataset_repo": HF_DATASET_REPO,
        "feature_schema": TEMPORAL_SCHEMA,
        "temporal_frames": TEMPORAL_FRAMES,
        "feature_dim": TEMPORAL_FEATURE_DIM,
        "total_files": len(entries),
        "unique_normalized_classes": len(unique_labels),
        "total_bytes": total_bytes,
        "total_gib": round(total_bytes / (1024**3), 4),
        "folder_counts": per_folder,
        "sample_entries": [
            {
                "path": e.path,
                "category": e.category,
                "label": e.label,
                "variant_tag": e.variant_tag,
                "size_bytes": e.size_bytes,
            }
            for e in entries[:15]
        ],
    }
    if plan_path is not None:
        plan_path.parent.mkdir(parents=True, exist_ok=True)
        plan_path.write_text(json.dumps(plan, indent=2) + "\n", encoding="utf-8")
    return plan


def _resolve_temp_dir(root: Path = ROOT) -> str | None:
    env_tmp = os.environ.get("TMPDIR", "").strip()
    if env_tmp:
        Path(env_tmp).mkdir(parents=True, exist_ok=True)
        return env_tmp
    for candidate in (root / ".tmp_extract", root.parent / ".tmp_extract"):
        if candidate.is_dir():
            return str(candidate)
    return None


def _default_stream_opener(entry: Isl10kVideoEntry, *, timeout: int = 120) -> Any:
    req = urllib.request.Request(entry.resolve_url, headers=_HTTP_DEFAULT_HEADERS)
    return urllib.request.urlopen(req, timeout=timeout)


def _download_entry_to_temp(
    entry: Isl10kVideoEntry,
    stream_opener: StreamOpener,
    temp_dir: str | None,
) -> Path:
    suffix = Path(entry.path).suffix or ".mp4"
    tmp_path: Path | None = None
    try:
        with tempfile.NamedTemporaryFile(suffix=suffix, dir=temp_dir, delete=False) as tmp_file:
            tmp_path = Path(tmp_file.name)
            with stream_opener(entry) as src:
                while True:
                    chunk = src.read(262144)
                    if not chunk:
                        break
                    tmp_file.write(chunk)
        return tmp_path
    except Exception:
        if tmp_path is not None and tmp_path.exists():
            tmp_path.unlink()
        raise


def stream_and_extract_single_video(
    entry: Isl10kVideoEntry,
    *,
    stream_opener: StreamOpener,
    extractor: Callable[[Path], Sequence[Any]],
    temp_dir: str | None = None,
) -> list[float]:
    """Stream one video to a temp file, extract 30x93 features, and ALWAYS delete temp file."""
    tmp_path: Path | None = None
    try:
        tmp_path = _download_entry_to_temp(entry, stream_opener, temp_dir)
        return extract_video_temporal_features(
            tmp_path,
            extractor,
            target_frames=TEMPORAL_FRAMES,
        )
    finally:
        if tmp_path is not None and tmp_path.exists():
            tmp_path.unlink()


def prepare_isl_10k_dataset(
    *,
    output_path: Path,
    plan_path: Path,
    landmarker_model: Path,
    plan_only: bool = False,
    stream: bool = False,
    resume: bool = False,
    max_videos: int | None = None,
    workers: int = 4,
    folders: Sequence[str] = ISL_10K_FOLDERS,
    page_fetcher: TreePageFetcher | None = None,
    stream_opener: StreamOpener | None = None,
    frame_extractor: Callable[[Path], Sequence[Any]] | None = None,
    temp_dir: str | None = None,
) -> dict[str, Any]:
    """Enumerate HF ISL 10k dataset and optionally stream-extract 30x93 temporal landmarks."""
    entries = enumerate_isl_10k_videos(folders=folders, page_fetcher=page_fetcher)
    if plan_only:
        return build_isl_10k_plan(entries, plan_path=plan_path)

    if not stream:
        raise ValueError("Specify --plan-only or --stream to run ISL 10k preparation")

    resolved_tmp = temp_dir if temp_dir is not None else _resolve_temp_dir(ROOT)
    opener = stream_opener if stream_opener is not None else _default_stream_opener
    extractor = (
        frame_extractor
        if frame_extractor is not None
        else make_mediapipe_frame_extractor(landmarker_model, target_frames=TEMPORAL_FRAMES)
    )

    resumed_existing = 0
    append_mode = False
    if resume:
        existing_ids, _, append_mode = _load_resumed_rows(output_path)
        resumed_existing = len(existing_ids)
    else:
        existing_ids = set()

    pending = [entry for entry in entries if entry.path not in existing_ids]
    if max_videos is not None:
        pending = pending[: max(0, max_videos)]

    written = 0
    failed_videos: list[dict[str, str]] = []
    output_path.parent.mkdir(parents=True, exist_ok=True)
    file_mode = "a" if append_mode else "w"

    def _write_row(out_stream: Any, entry: Isl10kVideoEntry, features: list[float]) -> None:
        row = {
            "schema": TEMPORAL_SCHEMA,
            "label": entry.label,
            "variant_tag": entry.variant_tag,
            "category": entry.category,
            "signer_id": entry.signer_id,
            "video_id": entry.path,
            "source_tag": "isl-10k-datagov",
            "landmarks": features,
        }
        out_stream.write(json.dumps(row) + "\n")
        out_stream.flush()

    worker_count = max(1, workers)
    with output_path.open(file_mode, encoding="utf-8") as out_stream:
        if worker_count == 1 or len(pending) <= 1:
            for entry in pending:
                try:
                    features = stream_and_extract_single_video(
                        entry,
                        stream_opener=opener,
                        extractor=extractor,
                        temp_dir=resolved_tmp,
                    )
                except Exception as exc:  # pragma: no cover - runtime extraction guard
                    failed_videos.append({"video_id": entry.path, "error": str(exc)})
                    continue
                _write_row(out_stream, entry, features)
                written += 1
        else:
            batch_size = worker_count * 2
            for offset in range(0, len(pending), batch_size):
                batch = pending[offset : offset + batch_size]
                with ThreadPoolExecutor(max_workers=worker_count) as pool:
                    futures = [
                        (
                            entry,
                            pool.submit(_download_entry_to_temp, entry, opener, resolved_tmp),
                        )
                        for entry in batch
                    ]
                    for entry, fut in futures:
                        tmp_path: Path | None = None
                        try:
                            tmp_path = fut.result()
                            features = extract_video_temporal_features(
                                tmp_path,
                                extractor,
                                target_frames=TEMPORAL_FRAMES,
                            )
                        except Exception as exc:  # pragma: no cover - runtime extraction guard
                            failed_videos.append({"video_id": entry.path, "error": str(exc)})
                            continue
                        finally:
                            if tmp_path is not None and tmp_path.exists():
                                tmp_path.unlink()
                        _write_row(out_stream, entry, features)
                        written += 1

    return {
        "status": "ok",
        "dataset_repo": HF_DATASET_REPO,
        "feature_schema": TEMPORAL_SCHEMA,
        "total_discovered": len(entries),
        "resume": resume,
        "resumed_existing": resumed_existing,
        "written": written,
        "total_written": resumed_existing + written,
        "failed_videos": failed_videos,
        "raw_videos_retained": 0,
        "output_path": str(output_path),
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--output",
        type=Path,
        default=ROOT / "datasets/processed/isl_10k_dict_temporal.jsonl",
    )
    parser.add_argument(
        "--plan-output",
        type=Path,
        default=ROOT / "datasets/documentation/isl_10k_plan.json",
    )
    parser.add_argument(
        "--landmarker-model",
        type=Path,
        default=ROOT / "apps/flutter_app/assets/mediapipe/hand_landmarker.task",
    )
    parser.add_argument("--plan-only", action="store_true")
    parser.add_argument("--stream", action="store_true")
    parser.add_argument("--resume", action="store_true")
    parser.add_argument("--max-videos", type=int, default=None)
    parser.add_argument("--workers", type=int, default=4)
    args = parser.parse_args(argv)

    summary = prepare_isl_10k_dataset(
        output_path=args.output,
        plan_path=args.plan_output,
        landmarker_model=args.landmarker_model,
        plan_only=args.plan_only,
        stream=args.stream,
        resume=args.resume,
        max_videos=args.max_videos,
        workers=args.workers,
    )
    print(json.dumps(summary, indent=2))
    if args.plan_only:
        return 0
    return 0 if summary["total_written"] > 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
