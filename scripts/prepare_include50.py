"""Prepare the AI4Bharat INCLUDE-50 temporal ISL dataset in JSONL format.

Parses official ``include50_train.txt``, ``include50_val.txt``,
``include50_test.txt`` and ``label_map_include50.json`` (auto-fetching from
AI4Bharat/INCLUDE on GitHub if not cached under ``datasets/raw/include50/``),
maps the required categories to Zenodo record ``4010759`` ZIP archives, and
streams/processes category ZIPs one ``.MOV`` at a time using MediaPipe
``HandLandmarker`` and ``extract_bimanual_static_features``.

Usage:
  PYTHONPATH=engines/python python3 scripts/prepare_include50.py --plan-only
  PYTHONPATH=engines/python python3 scripts/prepare_include50.py --stream-zenodo --resume
  PYTHONPATH=engines/python python3 scripts/prepare_include50.py --download-zips --delete-zips
"""

from __future__ import annotations

import argparse
import json
import re
import struct
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import zipfile
import zlib
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Sequence

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_isl.landmarks import (  # noqa: E402
    FEATURE_DIM,
    HandObservation,
    extract_bimanual_static_features,
)
from neurosense_isl.temporal_pipeline import (  # noqa: E402
    TEMPORAL_FEATURE_DIM,
    TEMPORAL_FRAMES,
    TEMPORAL_SCHEMA,
    uniform_sample_indices,
)

GITHUB_RAW_BASE = "https://raw.githubusercontent.com/AI4Bharat/INCLUDE/master"
INCLUDE50_METADATA_URLS: dict[str, str] = {
    "include50_train.txt": f"{GITHUB_RAW_BASE}/train_test_paths/include50_train.txt",
    "include50_val.txt": f"{GITHUB_RAW_BASE}/train_test_paths/include50_val.txt",
    "include50_test.txt": f"{GITHUB_RAW_BASE}/train_test_paths/include50_test.txt",
    "label_map_include50.json": f"{GITHUB_RAW_BASE}/label_maps/label_map_include50.json",
}

ZENODO_RECORD_ID = "4010759"
ZENODO_FILE_BASE_URL = f"https://zenodo.org/api/records/{ZENODO_RECORD_ID}/files"

# Exact archive filenames published on Zenodo record 4010759, keyed by category folder.
ZENODO_4010759_CATEGORY_ZIPS: dict[str, tuple[str, ...]] = {
    "Adjectives": tuple(f"Adjectives_{i}of8.zip" for i in range(1, 9)),
    "Animals": ("Animals_1of2.zip", "Animals_2of2.zip"),
    "Clothes": ("Clothes_1of2.zip", "Clothes_2of2.zip"),
    "Colours": ("Colours_1of2.zip", "Colours_2of2.zip"),
    "Days_and_Time": tuple(f"Days_and_Time_{i}of3.zip" for i in range(1, 4)),
    "Electronics": ("Electronics_1of2.zip", "Electronics_2of2.zip"),
    "Greetings": ("Greetings_1of2.zip", "Greetings_2of2.zip"),
    "Home": tuple(f"Home_{i}of4.zip" for i in range(1, 5)),
    "Jobs": ("Jobs_1of2.zip", "Jobs_2of2.zip"),
    "Means_of_Transportation": (
        "Means_of_Transportation_1of2.zip",
        "Means_of_Transportation_2of2.zip",
    ),
    "People": tuple(f"People_{i}of5.zip" for i in range(1, 6)),
    "Places": tuple(f"Places_{i}of4.zip" for i in range(1, 5)),
    "Pronouns": ("Pronouns_1of2.zip", "Pronouns_2of2.zip"),
    "Seasons": ("Seasons_1of1.zip",),
    "Society": tuple(f"Society_{i}of3.zip" for i in range(1, 4)),
}


@dataclass(frozen=True)
class Include50Entry:
    """Single parsed clip entry from INCLUDE-50 official split files."""

    relative_path: str
    category: str
    class_dir: str
    label: str
    label_index: int
    official_split: str
    video_id: str
    signer_id: str


def normalize_include50_label(class_dir: str) -> str:
    """Convert an INCLUDE folder name like ``28. Store or Shop`` to ``storeorshop``."""
    stripped = re.sub(r"^\d+\.\s*", "", class_dir.strip())
    return re.sub(r"[^a-z0-9]", "", stripped.lower())


def ensure_include50_metadata(raw_dir: str | Path) -> dict[str, Path]:
    """Ensure split files and ``label_map_include50.json`` exist locally under ``raw_dir``."""
    target_dir = Path(raw_dir)
    target_dir.mkdir(parents=True, exist_ok=True)
    paths: dict[str, Path] = {}
    for filename, url in INCLUDE50_METADATA_URLS.items():
        dest = target_dir / filename
        if not dest.is_file():
            with urllib.request.urlopen(url, timeout=30) as response:
                dest.write_bytes(response.read())
        paths[filename] = dest
    return paths


def parse_include50_splits(raw_dir: str | Path) -> tuple[list[Include50Entry], dict[str, int]]:
    """Parse ``include50_{train,val,test}.txt`` and ``label_map_include50.json``."""
    base = Path(raw_dir)
    label_map_path = base / "label_map_include50.json"
    label_map: dict[str, int] = json.loads(label_map_path.read_text(encoding="utf-8"))

    split_files = (
        ("train", base / "include50_train.txt"),
        ("val", base / "include50_val.txt"),
        ("test", base / "include50_test.txt"),
    )
    entries: list[Include50Entry] = []
    for split_name, split_path in split_files:
        for line_no, raw_line in enumerate(
            split_path.read_text(encoding="utf-8").splitlines(), start=1
        ):
            rel = raw_line.strip().replace("\\", "/").lstrip("/")
            if not rel:
                continue
            parts = [part for part in rel.split("/") if part]
            if len(parts) < 3:
                raise ValueError(f"{split_path}:{line_no}: unexpected path format {rel!r}")
            category = parts[0]
            class_dir = parts[1]
            label = normalize_include50_label(class_dir)
            if label not in label_map:
                raise ValueError(
                    f"{split_path}:{line_no}: normalized label {label!r} from {class_dir!r} "
                    "not found in label_map_include50.json"
                )
            stem = Path(parts[-1]).stem
            entries.append(
                Include50Entry(
                    relative_path=rel,
                    category=category,
                    class_dir=class_dir,
                    label=label,
                    label_index=int(label_map[label]),
                    official_split=split_name,
                    video_id=rel,
                    signer_id=f"include50_{category}_{label}_{stem}",
                )
            )
    return entries, label_map


def required_zenodo_zips(
    entries: Sequence[Include50Entry],
    category_zips: dict[str, Sequence[str]] | None = None,
) -> list[str]:
    """Return sorted Zenodo 4010759 ZIP filenames needed for ``entries``."""
    mapping = category_zips if category_zips is not None else ZENODO_4010759_CATEGORY_ZIPS
    categories = sorted({entry.category for entry in entries})
    zips: list[str] = []
    for category in categories:
        if category not in mapping:
            raise KeyError(f"unknown INCLUDE category {category!r} for Zenodo {ZENODO_RECORD_ID}")
        zips.extend(mapping[category])
    return sorted(set(zips))


def _coerce_frame_features(frame_item: Any) -> list[float]:
    if frame_item is None:
        return [0.0] * FEATURE_DIM
    if isinstance(frame_item, Sequence) and not isinstance(frame_item, (str, bytes)):
        if len(frame_item) == 0:
            return [0.0] * FEATURE_DIM
        if isinstance(frame_item[0], HandObservation):
            return extract_bimanual_static_features(frame_item).features
        if len(frame_item) == FEATURE_DIM and not isinstance(frame_item[0], Sequence):
            return [float(v) for v in frame_item]
    raise ValueError(
        f"unsupported frame item returned by frame_extractor: {type(frame_item).__name__}"
    )


def extract_video_temporal_features(
    video_path: str | Path,
    frame_extractor: Callable[[Path], Sequence[Any]],
    target_frames: int = TEMPORAL_FRAMES,
) -> list[float]:
    """Extract a flattened ``target_frames * 93`` feature vector from a video.

    ``frame_extractor(Path(video_path))`` returns an ordered sequence of frame
    observations (each either a ``Sequence[HandObservation]``, a 93-float vector,
    or empty/``None`` when no hands are detected). Frames are uniformly resampled
    via ``uniform_sample_indices`` and left-padded with ``0.0`` vectors (matching
    ``TemporalLandmarkBuffer``) when fewer than ``target_frames`` frames exist.
    """
    if target_frames < 1:
        raise ValueError(f"target_frames must be >= 1, got {target_frames}")
    raw_frames = list(frame_extractor(Path(video_path)))
    indices = uniform_sample_indices(len(raw_frames), target_frames=target_frames)
    sampled = [_coerce_frame_features(raw_frames[idx]) for idx in indices]

    pad_count = target_frames - len(sampled)
    if pad_count > 0:
        padded = [[0.0] * FEATURE_DIM for _ in range(pad_count)] + sampled
    else:
        padded = sampled[:target_frames]

    flat: list[float] = []
    for frame_vec in padded:
        flat.extend(frame_vec)
    return flat


def make_mediapipe_frame_extractor(
    landmarker_model_path: str | Path,
    target_frames: int = TEMPORAL_FRAMES,
) -> Callable[[Path], list[list[HandObservation]]]:
    """Create a lazy OpenCV + MediaPipe HandLandmarker frame extractor."""
    import cv2  # type: ignore[import-not-found]
    import mediapipe as mp  # type: ignore[import-not-found]
    from mediapipe.tasks import python as mp_python  # type: ignore[import-not-found]
    from mediapipe.tasks.python import vision  # type: ignore[import-not-found]

    model_file = Path(landmarker_model_path)
    if not model_file.is_file():
        raise FileNotFoundError(f"MediaPipe hand_landmarker.task not found: {model_file}")

    options = vision.HandLandmarkerOptions(
        base_options=mp_python.BaseOptions(model_asset_path=str(model_file)),
        num_hands=2,
        min_hand_detection_confidence=0.5,
        min_hand_presence_confidence=0.5,
        min_tracking_confidence=0.5,
    )
    landmarker = vision.HandLandmarker.create_from_options(options)

    def _detect_frame(bgr_frame: Any) -> list[HandObservation]:
        rgb = cv2.cvtColor(bgr_frame, cv2.COLOR_BGR2RGB)
        mp_image = mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb)
        result = landmarker.detect(mp_image)
        observations: list[HandObservation] = []
        if not result.hand_landmarks:
            return observations
        for idx, hand_lms in enumerate(result.hand_landmarks):
            handedness = "unknown"
            if result.handedness and idx < len(result.handedness) and result.handedness[idx]:
                raw_cat = result.handedness[idx][0].category_name or "unknown"
                handedness = raw_cat.strip().lower()
                if handedness not in {"left", "right"}:
                    handedness = "unknown"
            points = [(float(lm.x), float(lm.y)) for lm in hand_lms]
            observations.append(HandObservation(handedness=handedness, landmarks=points))
        return observations

    def _extract(video_path: Path) -> list[list[HandObservation]]:
        cap = cv2.VideoCapture(str(video_path))
        if not cap.isOpened():
            raise RuntimeError(f"failed to open video: {video_path}")
        try:
            frame_count = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
            frames_obs: list[list[HandObservation]] = []
            if frame_count > 0:
                indices = uniform_sample_indices(frame_count, target_frames=target_frames)
                for frame_idx in indices:
                    cap.set(cv2.CAP_PROP_POS_FRAMES, frame_idx)
                    ok, frame = cap.read()
                    if not ok or frame is None:
                        frames_obs.append([])
                    else:
                        frames_obs.append(_detect_frame(frame))
                return frames_obs

            while True:
                ok, frame = cap.read()
                if not ok or frame is None:
                    break
                frames_obs.append(_detect_frame(frame))
            return frames_obs
        finally:
            cap.release()

    return _extract


RangeReader = Callable[[int, int | None], tuple[bytes, int]]

_CONTENT_RANGE_RE = re.compile(r"^bytes\s+(\d+)-(\d+)/(\d+|\*)$", re.IGNORECASE)
_EOCD_TAIL_SIZES: tuple[int, ...] = (131072, 524288)
_HTTP_DEFAULT_HEADERS: dict[str, str] = {
    "User-Agent": "curl/8.5.0",
    "Accept": "*/*",
}


@dataclass(frozen=True)
class RemoteZipEntry:
    """Central Directory metadata for a single member inside a remote ZIP."""

    filename: str
    compress_type: int
    compress_size: int
    file_size: int
    local_header_offset: int
    flags: int
    crc32: int
    fname_len: int
    extra_len: int


def _parse_content_range_total(header_val: str | None, fallback_len: int) -> int:
    if header_val:
        match = _CONTENT_RANGE_RE.match(header_val.strip())
        if match:
            total_str = match.group(3)
            if total_str != "*":
                return int(total_str)
            return int(match.group(2)) + 1
    return fallback_len


def _format_range_spec(start: int, end: int | None) -> str:
    if start < 0 and end is None:
        return f"{start}"
    if start >= 0 and end is not None and end >= start:
        return f"{start}-{end}"
    raise ValueError(f"invalid byte range ({start!r}, {end!r})")


def _curl_fetch_range(url: str, range_spec: str, timeout: int = 60) -> tuple[bytes, int]:
    """Fallback HTTP Range fetcher using ``curl`` (bypasses urllib-hostile WAFs)."""
    proc = subprocess.run(
        [
            "curl",
            "-sSL",
            "--fail-with-body",
            "-D",
            "-",
            "-H",
            f"Range: bytes={range_spec}",
            url,
        ],
        capture_output=True,
        timeout=timeout,
        check=False,
    )
    if proc.returncode != 0:
        err_msg = proc.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"curl range fetch failed ({proc.returncode}) for {url}: {err_msg}")

    raw = proc.stdout
    pos = 0
    last_headers: dict[str, str] = {}
    last_status = 200
    while raw[pos : pos + 5] == b"HTTP/":
        sep_idx = raw.find(b"\r\n\r\n", pos)
        sep_len = 4
        if sep_idx == -1:
            sep_idx = raw.find(b"\n\n", pos)
            sep_len = 2
        if sep_idx == -1:
            break
        header_block = raw[pos:sep_idx].decode("iso-8859-1", errors="replace")
        lines = header_block.splitlines()
        if lines:
            status_parts = lines[0].split(None, 2)
            if len(status_parts) >= 2 and status_parts[1].isdigit():
                last_status = int(status_parts[1])
        last_headers = {}
        for hline in lines[1:]:
            if ":" in hline:
                k, v = hline.split(":", 1)
                last_headers[k.strip().lower()] = v.strip()
        pos = sep_idx + sep_len

    body = raw[pos:]
    if last_status not in (200, 206):
        raise RuntimeError(f"curl range fetch returned HTTP {last_status} for {url}")
    total_size = _parse_content_range_total(last_headers.get("content-range"), len(body))
    if last_status == 200 and last_headers.get("content-range") is None:
        if range_spec.startswith("-"):
            body = body[int(range_spec) :]
        elif "-" in range_spec:
            s_str, e_str = range_spec.split("-", 1)
            body = body[int(s_str) : int(e_str) + 1]
    return body, total_size


def fetch_http_range(
    url: str,
    start: int,
    end: int | None,
    *,
    timeout: int = 60,
    max_retries: int = 5,
) -> tuple[bytes, int]:
    """Fetch an inclusive byte range (or negative suffix) with retries and curl fallback."""
    range_spec = _format_range_spec(start, end)
    headers = {**_HTTP_DEFAULT_HEADERS, "Range": f"bytes={range_spec}"}
    last_error: Exception | None = None

    for attempt in range(max_retries):
        req = urllib.request.Request(url, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as response:
                status = getattr(response, "status", 200)
                body = response.read()
                content_range = response.headers.get("Content-Range")
                total_size = _parse_content_range_total(content_range, len(body))
                if status == 200 and content_range is None:
                    if start < 0 and end is None:
                        body = body[start:]
                    elif start >= 0 and end is not None:
                        body = body[start : end + 1]
                return body, total_size
        except urllib.error.HTTPError as exc:
            last_error = exc
            if exc.code == 403:
                return _curl_fetch_range(url, range_spec, timeout=timeout)
            if exc.code in (429, 500, 502, 503, 504) and attempt + 1 < max_retries:
                retry_after = exc.headers.get("Retry-After") if exc.headers else None
                wait_s = min(2**attempt, 30)
                if retry_after and retry_after.strip().isdigit():
                    wait_s = min(max(int(retry_after.strip()), 1), 65)
                time.sleep(wait_s)
                continue
            break
        except (urllib.error.URLError, TimeoutError, OSError) as exc:
            last_error = exc
            if attempt + 1 < max_retries:
                time.sleep(min(2**attempt, 30))
                continue
            break

    try:
        return _curl_fetch_range(url, range_spec, timeout=timeout)
    except Exception as curl_exc:
        if last_error is not None:
            raise RuntimeError(
                f"range request failed for {url} ({range_spec}): {last_error}; curl: {curl_exc}"
            ) from curl_exc
        raise


def make_http_range_reader(url: str, *, timeout: int = 60) -> RangeReader:
    """Create a ``RangeReader`` callback bound to ``url``."""

    def _read_range(start: int, end: int | None) -> tuple[bytes, int]:
        return fetch_http_range(url, start, end, timeout=timeout)

    return _read_range


def _find_eocd_offset(tail: bytes) -> int:
    search_limit = len(tail)
    while search_limit >= 22:
        pos = tail.rfind(b"PK\x05\x06", 0, search_limit)
        if pos < 0:
            break
        if pos + 22 <= len(tail):
            comment_len = struct.unpack_from("<H", tail, pos + 20)[0]
            if pos + 22 + comment_len == len(tail):
                return pos
        search_limit = pos + 3
    return -1


def read_remote_zip_central_directory(
    range_reader: RangeReader,
    tail_sizes: Sequence[int] = _EOCD_TAIL_SIZES,
) -> tuple[list[RemoteZipEntry], int]:
    """Read EOCD (ZIP32/ZIP64) and Central Directory entries via HTTP Range requests."""
    tail = b""
    total_size = 0
    eocd_pos = -1
    for tail_size in tail_sizes:
        tail, total_size = range_reader(-tail_size, None)
        eocd_pos = _find_eocd_offset(tail)
        if eocd_pos >= 0:
            break
    if eocd_pos < 0:
        raise zipfile.BadZipFile("ZIP End of Central Directory record not found")

    tail_offset = max(0, total_size - len(tail))
    _, disk_num, cd_disk, entries_disk, entries_total, cd_size, cd_offset, _ = struct.unpack_from(
        "<IHHHHIIH", tail, eocd_pos
    )

    is_zip64 = (
        disk_num == 0xFFFF
        or cd_disk == 0xFFFF
        or entries_disk == 0xFFFF
        or entries_total == 0xFFFF
        or cd_size == 0xFFFFFFFF
        or cd_offset == 0xFFFFFFFF
    )
    if is_zip64:
        loc_pos = eocd_pos - 20
        if loc_pos < 0 or tail[loc_pos : loc_pos + 4] != b"PK\x06\x07":
            raise zipfile.BadZipFile("ZIP64 EOCD locator missing")
        _, _, z64_eocd_offset, _ = struct.unpack_from("<IIQI", tail, loc_pos)
        if z64_eocd_offset >= tail_offset and z64_eocd_offset + 56 <= tail_offset + len(tail):
            rel = z64_eocd_offset - tail_offset
            z64_buf = tail[rel : rel + 56]
        else:
            z64_buf, _ = range_reader(z64_eocd_offset, z64_eocd_offset + 55)
        if len(z64_buf) < 56 or z64_buf[:4] != b"PK\x06\x06":
            raise zipfile.BadZipFile("invalid ZIP64 EOCD record")
        _, _, _, _, _, _, _, entries_total, cd_size, cd_offset = struct.unpack_from(
            "<IQHHIIQQQQ", z64_buf, 0
        )

    if cd_size == 0:
        return [], total_size

    if cd_offset >= tail_offset and cd_offset + cd_size <= tail_offset + len(tail):
        rel = cd_offset - tail_offset
        cd_bytes = tail[rel : rel + cd_size]
    else:
        cd_bytes, _ = range_reader(cd_offset, cd_offset + cd_size - 1)

    remote_entries: list[RemoteZipEntry] = []
    offset = 0
    while offset + 46 <= len(cd_bytes) and len(remote_entries) < entries_total:
        if cd_bytes[offset : offset + 4] != b"PK\x01\x02":
            raise zipfile.BadZipFile(f"unexpected central directory signature at {offset}")
        (
            _,
            _,
            _,
            flags,
            compress_type,
            _,
            _,
            crc32,
            compress_size,
            file_size,
            fname_len,
            extra_len,
            comment_len,
            disk_start,
            _,
            _,
            local_header_offset,
        ) = struct.unpack_from("<IHHHHHHIIIHHHHHII", cd_bytes, offset)

        fname_start = offset + 46
        extra_start = fname_start + fname_len
        comment_start = extra_start + extra_len
        next_offset = comment_start + comment_len
        if next_offset > len(cd_bytes):
            raise zipfile.BadZipFile("truncated central directory entry")

        raw_fname = cd_bytes[fname_start:extra_start]
        encoding = "utf-8" if (flags & 0x800) else "cp437"
        filename = raw_fname.decode(encoding, errors="replace")

        if (
            file_size == 0xFFFFFFFF
            or compress_size == 0xFFFFFFFF
            or local_header_offset == 0xFFFFFFFF
            or disk_start == 0xFFFF
        ):
            extra = cd_bytes[extra_start:comment_start]
            epos = 0
            while epos + 4 <= len(extra):
                eid, esize = struct.unpack_from("<HH", extra, epos)
                epos += 4
                edata = extra[epos : epos + esize]
                epos += esize
                if eid == 0x0001:
                    zpos = 0
                    if file_size == 0xFFFFFFFF and zpos + 8 <= len(edata):
                        file_size = struct.unpack_from("<Q", edata, zpos)[0]
                        zpos += 8
                    if compress_size == 0xFFFFFFFF and zpos + 8 <= len(edata):
                        compress_size = struct.unpack_from("<Q", edata, zpos)[0]
                        zpos += 8
                    if local_header_offset == 0xFFFFFFFF and zpos + 8 <= len(edata):
                        local_header_offset = struct.unpack_from("<Q", edata, zpos)[0]
                        zpos += 8
                    break

        remote_entries.append(
            RemoteZipEntry(
                filename=filename,
                compress_type=compress_type,
                compress_size=compress_size,
                file_size=file_size,
                local_header_offset=local_header_offset,
                flags=flags,
                crc32=crc32,
                fname_len=fname_len,
                extra_len=extra_len,
            )
        )
        offset = next_offset

    return remote_entries, total_size


def read_remote_zip_entry(
    range_reader: RangeReader,
    entry: RemoteZipEntry,
    total_size: int,
) -> bytes:
    """Fetch and decompress a single ZIP entry via HTTP Range without reading the whole ZIP."""
    fetch_start = entry.local_header_offset
    fetch_end = min(
        total_size - 1,
        entry.local_header_offset
        + 30
        + entry.fname_len
        + entry.extra_len
        + entry.compress_size
        + 128,
    )
    buf, _ = range_reader(fetch_start, fetch_end)
    if len(buf) < 30 or buf[:4] != b"PK\x03\x04":
        raise zipfile.BadZipFile(
            f"invalid local file header for {entry.filename!r} at {fetch_start}"
        )

    local_fname_len, local_extra_len = struct.unpack_from("<HH", buf, 26)
    data_start = 30 + local_fname_len + local_extra_len
    data_end = data_start + entry.compress_size
    if data_end > len(buf):
        extra_end = min(total_size - 1, fetch_start + data_end - 1)
        more, _ = range_reader(fetch_start + len(buf), extra_end)
        buf = buf + more

    compressed = buf[data_start:data_end]
    if len(compressed) != entry.compress_size:
        raise zipfile.BadZipFile(
            f"truncated payload for {entry.filename!r}: expected {entry.compress_size}, got {len(compressed)}"
        )

    if entry.compress_type == zipfile.ZIP_STORED:
        data = compressed
    elif entry.compress_type == zipfile.ZIP_DEFLATED:
        decomp = zlib.decompressobj(-zlib.MAX_WBITS)
        data = decomp.decompress(compressed) + decomp.flush()
    else:
        raise NotImplementedError(
            f"unsupported ZIP compression method {entry.compress_type} for {entry.filename!r}"
        )

    if len(data) != entry.file_size:
        raise zipfile.BadZipFile(
            f"size mismatch for {entry.filename!r}: expected {entry.file_size}, got {len(data)}"
        )
    if (zlib.crc32(data) & 0xFFFFFFFF) != (entry.crc32 & 0xFFFFFFFF):
        raise zipfile.BadZipFile(f"CRC32 mismatch for {entry.filename!r}")
    return data


def _download_zenodo_zip(zip_name: str, dest: Path) -> Path:
    url = f"{ZENODO_FILE_BASE_URL}/{zip_name}/content"
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    req = urllib.request.Request(url, headers=_HTTP_DEFAULT_HEADERS)
    with urllib.request.urlopen(req, timeout=120) as response, tmp.open("wb") as out:
        while True:
            chunk = response.read(1024 * 1024)
            if not chunk:
                break
            out.write(chunk)
    tmp.replace(dest)
    return dest


def _match_zip_member(
    zip_names: Sequence[str],
    entry: Include50Entry,
) -> str | None:
    target = entry.relative_path.lower()
    for name in zip_names:
        norm = name.replace("\\", "/").lstrip("/").lower()
        if norm == target or norm.endswith("/" + target):
            return name
    return None


def _load_resumed_rows(output_path: Path) -> tuple[set[str], dict[str, int], bool]:
    """Read existing valid JSONL rows when resuming and sanitize truncated tail if needed."""
    existing_video_ids: set[str] = set()
    resumed_by_split: dict[str, int] = {"train": 0, "val": 0, "test": 0}
    if not output_path.is_file():
        return existing_video_ids, resumed_by_split, False

    raw_text = output_path.read_text(encoding="utf-8")
    valid_lines: list[str] = []
    had_corrupt_line = False
    for raw_line in raw_text.splitlines():
        stripped = raw_line.strip()
        if not stripped:
            continue
        try:
            row = json.loads(stripped)
        except json.JSONDecodeError:
            had_corrupt_line = True
            continue
        vid = row.get("video_id")
        if isinstance(vid, str) and vid:
            existing_video_ids.add(vid)
            split_val = row.get("official_split")
            if split_val in resumed_by_split:
                resumed_by_split[split_val] += 1
        valid_lines.append(stripped)

    if had_corrupt_line or (raw_text and not raw_text.endswith("\n")):
        output_path.write_text(
            ("\n".join(valid_lines) + "\n") if valid_lines else "",
            encoding="utf-8",
        )
    return existing_video_ids, resumed_by_split, bool(valid_lines)


def _process_matched_clip(
    *,
    entry: Include50Entry,
    write_clip: Callable[[Any], None],
    extractor: Callable[[Path], Sequence[Any]],
    out_stream: Any,
    written_by_split: dict[str, int],
    failed_videos: list[dict[str, str]],
) -> bool:
    tmp_path: Path | None = None
    try:
        with tempfile.NamedTemporaryFile(suffix=".MOV", delete=False) as tmp_file:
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
        "label": entry.label,
        "label_index": entry.label_index,
        "category": entry.category,
        "signer_id": entry.signer_id,
        "video_id": entry.video_id,
        "official_split": entry.official_split,
        "landmarks": features,
    }
    out_stream.write(json.dumps(row) + "\n")
    out_stream.flush()
    written_by_split[entry.official_split] += 1
    return True


def prepare_include50_dataset(
    *,
    raw_dir: Path,
    output_path: Path,
    stats_path: Path,
    landmarker_model: Path,
    download_zips: bool = False,
    delete_zips: bool = False,
    stream_zenodo: bool = False,
    resume: bool = False,
    plan_only: bool = False,
    max_videos: int | None = None,
    download_workers: int = 4,
    frame_extractor: Callable[[Path], Sequence[Any]] | None = None,
    range_reader_factory: Callable[[str], RangeReader] | None = None,
) -> dict[str, Any]:
    """Process INCLUDE-50 splits and write temporal JSONL + stats summary."""
    ensure_include50_metadata(raw_dir)
    entries, label_map = parse_include50_splits(raw_dir)
    needed_zips = required_zenodo_zips(entries)

    split_counts: dict[str, int] = {"train": 0, "val": 0, "test": 0}
    for entry in entries:
        split_counts[entry.official_split] += 1

    if plan_only:
        plan = {
            "status": "plan_only",
            "total_entries": len(entries),
            "num_classes": len(label_map),
            "split_counts": split_counts,
            "required_zenodo_zips": needed_zips,
            "feature_schema": TEMPORAL_SCHEMA,
            "temporal_frames": TEMPORAL_FRAMES,
            "feature_dim": TEMPORAL_FEATURE_DIM,
        }
        return plan

    extractor = (
        frame_extractor
        if frame_extractor is not None
        else make_mediapipe_frame_extractor(landmarker_model, target_frames=TEMPORAL_FRAMES)
    )

    entries_by_rel = {entry.relative_path.lower(): entry for entry in entries}
    seen_rel: set[str] = set()
    resumed_existing = 0
    resumed_by_split: dict[str, int] = {"train": 0, "val": 0, "test": 0}
    append_mode = False
    if resume:
        existing_ids, resumed_by_split, append_mode = _load_resumed_rows(output_path)
        resumed_existing = len(existing_ids)
        for vid in existing_ids:
            seen_rel.add(vid.replace("\\", "/").lstrip("/").lower())
    else:
        existing_ids = set()

    zip_to_categories: dict[str, set[str]] = {}
    for category, znames in ZENODO_4010759_CATEGORY_ZIPS.items():
        for zname in znames:
            zip_to_categories.setdefault(zname, set()).add(category)

    written_by_split: dict[str, int] = {"train": 0, "val": 0, "test": 0}
    processed_zips: list[str] = []
    missing_zips: list[str] = []
    failed_videos: list[dict[str, str]] = []
    written = 0

    output_path.parent.mkdir(parents=True, exist_ok=True)
    file_mode = "a" if append_mode else "w"
    with output_path.open(file_mode, encoding="utf-8") as out_stream:
        for zip_name in needed_zips:
            if max_videos is not None and written >= max_videos:
                break

            zip_cats = zip_to_categories.get(zip_name)
            if zip_cats is not None and not any(
                entry.category in zip_cats
                and entry.relative_path.lower() not in seen_rel
                and entry.video_id not in existing_ids
                for entry in entries
            ):
                continue

            zip_path = raw_dir / zip_name
            use_range_stream = range_reader_factory is not None or (
                stream_zenodo and not zip_path.is_file()
            )
            if use_range_stream:
                reader = (
                    range_reader_factory(zip_name)
                    if range_reader_factory is not None
                    else make_http_range_reader(f"{ZENODO_FILE_BASE_URL}/{zip_name}/content")
                )
                processed_zips.append(zip_name)
                remote_entries, total_size = read_remote_zip_central_directory(reader)
                remote_by_name = {re_entry.filename: re_entry for re_entry in remote_entries}
                member_names = list(remote_by_name.keys())
                matched_items: list[tuple[Include50Entry, RemoteZipEntry]] = []
                for entry in entries:
                    if max_videos is not None and written + len(matched_items) >= max_videos:
                        break
                    rel_key = entry.relative_path.lower()
                    if rel_key in seen_rel or entry.video_id in existing_ids:
                        continue
                    member = _match_zip_member(member_names, entry)
                    if member is None:
                        continue
                    seen_rel.add(rel_key)
                    matched_items.append((entry, remote_by_name[member]))

                workers = max(1, download_workers)
                if workers == 1 or len(matched_items) <= 1:
                    for entry, remote_entry in matched_items:
                        if _process_matched_clip(
                            entry=entry,
                            write_clip=lambda f, rr=reader, re_ent=remote_entry, sz=total_size: f.write(
                                read_remote_zip_entry(rr, re_ent, sz)
                            ),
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
                                (entry, pool.submit(read_remote_zip_entry, reader, remote_entry, total_size))
                                for entry, remote_entry in batch
                            ]
                            for entry, fut in futures:
                                try:
                                    payload = fut.result()
                                except Exception as exc:
                                    failed_videos.append(
                                        {"video_id": entry.video_id, "error": f"range fetch failed: {exc}"}
                                    )
                                    continue
                                if _process_matched_clip(
                                    entry=entry,
                                    write_clip=lambda f, data=payload: f.write(data),
                                    extractor=extractor,
                                    out_stream=out_stream,
                                    written_by_split=written_by_split,
                                    failed_videos=failed_videos,
                                ):
                                    written += 1
                continue

            if not zip_path.is_file():
                if download_zips:
                    _download_zenodo_zip(zip_name, zip_path)
                else:
                    missing_zips.append(zip_name)
                    continue

            processed_zips.append(zip_name)
            with zipfile.ZipFile(zip_path, "r") as zf:
                member_names = zf.namelist()
                for entry in entries:
                    if max_videos is not None and written >= max_videos:
                        break
                    rel_key = entry.relative_path.lower()
                    if rel_key in seen_rel or entry.video_id in existing_ids:
                        continue
                    member = _match_zip_member(member_names, entry)
                    if member is None:
                        continue

                    seen_rel.add(rel_key)

                    def _copy_local_member(
                        dst: Any, archive: zipfile.ZipFile = zf, name: str = member
                    ) -> None:
                        with archive.open(name, "r") as src:
                            while True:
                                chunk = src.read(1024 * 1024)
                                if not chunk:
                                    break
                                dst.write(chunk)

                    if _process_matched_clip(
                        entry=entry,
                        write_clip=_copy_local_member,
                        extractor=extractor,
                        out_stream=out_stream,
                        written_by_split=written_by_split,
                        failed_videos=failed_videos,
                    ):
                        written += 1

            if delete_zips and zip_path.is_file():
                zip_path.unlink()

    summary: dict[str, Any] = {
        "source": f"AI4Bharat INCLUDE-50 (Zenodo {ZENODO_RECORD_ID})",
        "feature_schema": TEMPORAL_SCHEMA,
        "temporal_frames": TEMPORAL_FRAMES,
        "feature_dim": TEMPORAL_FEATURE_DIM,
        "num_classes": len(label_map),
        "expected_entries": len(entries),
        "expected_split_counts": split_counts,
        "stream_zenodo": stream_zenodo,
        "resume": resume,
        "resumed_existing": resumed_existing,
        "resumed_by_split": resumed_by_split,
        "written": written,
        "written_by_split": written_by_split,
        "total_written": resumed_existing + written,
        "required_zenodo_zips": needed_zips,
        "processed_zips": processed_zips,
        "missing_zips": missing_zips,
        "unmatched_entries": len(entries_by_rel) - len(seen_rel),
        "failed_videos": failed_videos,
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
        default=ROOT / "datasets/raw/include50",
        help="Directory holding cached split files and category ZIPs",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=ROOT / "datasets/processed/isl_include50_temporal.jsonl",
    )
    parser.add_argument(
        "--stats",
        type=Path,
        default=ROOT / "datasets/documentation/include50_preparation_stats.json",
    )
    parser.add_argument(
        "--landmarker-model",
        type=Path,
        default=ROOT / "apps/flutter_app/assets/mediapipe/hand_landmarker.task",
    )
    parser.add_argument(
        "--download-zips",
        action="store_true",
        help="Download missing Zenodo 4010759 category ZIPs sequentially",
    )
    parser.add_argument(
        "--delete-zips",
        action="store_true",
        help="Delete each category ZIP immediately after processing it",
    )
    parser.add_argument(
        "--stream-zenodo",
        action="store_true",
        help="Stream matching .MOV clips via HTTP Range requests without downloading full ZIPs",
    )
    parser.add_argument(
        "--resume",
        action="store_true",
        help="Skip video_id rows already present in --output JSONL and append remaining clips",
    )
    parser.add_argument(
        "--plan-only",
        action="store_true",
        help="Fetch/parse metadata and print required Zenodo ZIPs without extracting videos",
    )
    parser.add_argument(
        "--max-videos",
        type=int,
        default=None,
        help="Optional cap on processed videos (useful for smoke runs)",
    )
    parser.add_argument(
        "--download-workers",
        type=int,
        default=4,
        help="Concurrent HTTP range download workers when streaming from Zenodo (default: 4)",
    )
    args = parser.parse_args(argv)

    summary = prepare_include50_dataset(
        raw_dir=args.raw_dir,
        output_path=args.output,
        stats_path=args.stats,
        landmarker_model=args.landmarker_model,
        download_zips=args.download_zips,
        delete_zips=args.delete_zips,
        stream_zenodo=args.stream_zenodo,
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
