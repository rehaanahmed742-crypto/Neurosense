"""Stream Singh et al. 2022 ISL Alphabet & Digits ZIP into 93-float JSONL.

Reads JPEG/image bytes directly from the ZIP archive in memory (never extracting
images to disk), decodes via OpenCV, extracts up to two hands via MediaPipe's
``HandLandmarker`` task bundle (or an injectable extractor for unit tests),
encodes ``isl-bimanual-static-v1`` (93-float) features, filters zero-hand
frames, and writes balanced JSONL rows compatible with ``neurosense_isl.pipeline``.

Note on ``signer_id``: Singh et al. 2022 organizes images by age group and
sleeve type (e.g. ``Adults/Full Sleeves``) without per-subject identifiers in
directory or file names. Accordingly, ``signer_id`` is set honestly to the
cohort identifier ``f"{age_group}_{sleeve_type}"``.
"""

from __future__ import annotations

import json
import random
import re
import zipfile
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path, PurePosixPath
from typing import Callable, Sequence

from .landmarks import (
    FEATURE_SCHEMA,
    HandObservation,
    extract_bimanual_static_features,
)

ENGLISH_ALPHABET: tuple[str, ...] = tuple("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
DIGITS: tuple[str, ...] = tuple("0123456789")
DEFAULT_ISL_LABELS: frozenset[str] = frozenset(ENGLISH_ALPHABET + DIGITS)

LABEL_ALIASES: dict[str, str] = {
    "E1": "E",
    "E2": "E",
    "9A": "9",
    "9B": "9",
}

IMAGE_EXTENSIONS: frozenset[str] = frozenset({".jpg", ".jpeg", ".png", ".bmp", ".webp"})

# Callback receives (image_bytes, zip_member_path) and returns detected hands,
# or None if image decoding failed.
LandmarkExtractor = Callable[[bytes, str], Sequence[HandObservation] | None]


@dataclass(frozen=True)
class SinghMemberInfo:
    """Parsed metadata for a single Singh et al. 2022 ZIP archive image entry."""

    member_path: str
    age_group: str
    sleeve_type: str
    cohort: str
    signer_id: str
    video_id: str
    raw_label: str
    label: str
    filename: str


@dataclass
class SinghPrepStats:
    """Detailed accounting for a Singh et al. 2022 JSONL preparation run."""

    entries_seen: int = 0
    candidate_images: int = 0
    valid: int = 0
    written: int = 0
    excluded: dict[str, int] = field(default_factory=dict)
    per_class_counts: dict[str, int] = field(default_factory=dict)
    per_cohort_counts: dict[str, int] = field(default_factory=dict)
    per_cohort_class_counts: dict[str, dict[str, int]] = field(default_factory=dict)
    cohorts: set[str] = field(default_factory=set)
    raw_labels_mapped: dict[str, str] = field(default_factory=dict)

    def exclude(self, reason: str) -> None:
        self.excluded[reason] = self.excluded.get(reason, 0) + 1

    def as_dict(self) -> dict:
        return {
            "entries_seen": self.entries_seen,
            "candidate_images": self.candidate_images,
            "valid": self.valid,
            "written": self.written,
            "excluded": dict(sorted(self.excluded.items())),
            "per_class_counts": dict(sorted(self.per_class_counts.items())),
            "per_cohort_counts": dict(sorted(self.per_cohort_counts.items())),
            "per_cohort_class_counts": {
                cohort: dict(sorted(counts.items()))
                for cohort, counts in sorted(self.per_cohort_class_counts.items())
            },
            "cohorts": sorted(self.cohorts),
            "signers": len(self.cohorts),
            "raw_labels_mapped": dict(sorted(self.raw_labels_mapped.items())),
        }


def _sanitize_cohort_part(token: str) -> str:
    return re.sub(r"[^A-Za-z0-9]+", "_", token.strip()).strip("_")


def normalize_singh_label(raw_label: str, *, include_hindi: bool = False) -> str | None:
    """Normalize a Singh et al. 2022 class directory name.

    Maps ``E1``/``E2`` -> ``E`` and ``9a``/``9b`` -> ``9``, preserves English
    ``A``-``Z`` and digits ``0``-``9``, and excludes Hindi/other classes unless
    ``include_hindi=True``.
    """
    cleaned = raw_label.strip()
    if not cleaned:
        return None
    upper = cleaned.upper()
    if upper in LABEL_ALIASES:
        return LABEL_ALIASES[upper]
    if len(upper) == 1 and (("A" <= upper <= "Z") or ("0" <= upper <= "9")):
        return upper
    if include_hindi:
        return cleaned
    return None


_CATEGORY_FOLDERS: frozenset[str] = frozenset(
    {"english alphabet", "numerals", "hindi vowels"}
)


def classify_singh_member_path(
    member_path: str,
    *,
    include_hindi: bool = False,
) -> tuple[SinghMemberInfo | None, str | None]:
    """Parse a ZIP member path into ``(SinghMemberInfo, exclusion_reason)``."""
    normalized = member_path.replace("\\", "/").strip()
    if not normalized or normalized.endswith("/"):
        return None, "directory"

    posix = PurePosixPath(normalized)
    parts = [part for part in posix.parts if part not in ("", ".")]
    if not parts:
        return None, "unrecognized_path"

    if "__MACOSX" in parts or posix.name.startswith("._"):
        return None, "macos_metadata"

    if posix.suffix.lower() not in IMAGE_EXTENSIONS:
        return None, "non_image_file"

    if len(parts) < 4:
        return None, "unrecognized_path"

    # Real Singh et al. 2022 layout includes a category folder before <Class>/<Image>:
    # .../<AgeGroup>/<SleeveType>/<English Alphabet|Numerals|Hindi Vowels>/<Class>/<Image>
    if len(parts) >= 5 and parts[-3].strip().lower() in _CATEGORY_FOLDERS:
        age_group = _sanitize_cohort_part(parts[-5])
        sleeve_type = _sanitize_cohort_part(parts[-4])
    else:
        age_group = _sanitize_cohort_part(parts[-4])
        sleeve_type = _sanitize_cohort_part(parts[-3])
    raw_label = parts[-2].strip()
    filename = parts[-1]
    if not age_group or not sleeve_type or not raw_label:
        return None, "unrecognized_path"

    label = normalize_singh_label(raw_label, include_hindi=include_hindi)
    if label is None:
        return None, "hindi_or_unsupported_label"

    cohort = f"{age_group}_{sleeve_type}"
    # Singh et al. 2022 has no per-person IDs; cohort is the honest signer group.
    signer_id = cohort
    video_id = f"{cohort}/{raw_label}/{posix.stem}"
    return (
        SinghMemberInfo(
            member_path=member_path,
            age_group=age_group,
            sleeve_type=sleeve_type,
            cohort=cohort,
            signer_id=signer_id,
            video_id=video_id,
            raw_label=raw_label,
            label=label,
            filename=filename,
        ),
        None,
    )


def parse_singh_member_path(
    member_path: str,
    *,
    include_hindi: bool = False,
) -> SinghMemberInfo | None:
    """Return ``SinghMemberInfo`` for a valid ZIP member path, else ``None``."""
    info, _reason = classify_singh_member_path(member_path, include_hindi=include_hindi)
    return info


class MediaPipeHandLandmarkExtractor:
    """Decode image bytes via OpenCV and run MediaPipe Tasks ``HandLandmarker``."""

    def __init__(
        self,
        task_path: str | Path,
        *,
        num_hands: int = 2,
        min_hand_detection_confidence: float = 0.5,
        min_hand_presence_confidence: float = 0.5,
    ) -> None:
        self.task_path = Path(task_path)
        self.num_hands = int(num_hands)
        self.min_hand_detection_confidence = float(min_hand_detection_confidence)
        self.min_hand_presence_confidence = float(min_hand_presence_confidence)
        self._cv2 = None
        self._np = None
        self._mp = None
        self._landmarker = None

    def _ensure_initialized(self) -> None:
        if self._landmarker is not None:
            return
        if not self.task_path.is_file():
            raise FileNotFoundError(f"MediaPipe hand landmarker task not found: {self.task_path}")
        try:
            import cv2
            import mediapipe as mp
            import numpy as np
            from mediapipe.tasks import python as mp_python
            from mediapipe.tasks.python import vision as mp_vision
        except ImportError as error:
            raise RuntimeError(
                "Preparing Singh et al. 2022 images requires 'opencv-python', 'numpy', "
                "and 'mediapipe' installed in the active Python environment."
            ) from error

        base_options = mp_python.BaseOptions(model_asset_path=str(self.task_path))
        options = mp_vision.HandLandmarkerOptions(
            base_options=base_options,
            running_mode=mp_vision.RunningMode.IMAGE,
            num_hands=self.num_hands,
            min_hand_detection_confidence=self.min_hand_detection_confidence,
            min_hand_presence_confidence=self.min_hand_presence_confidence,
            min_tracking_confidence=0.5,
        )
        self._cv2 = cv2
        self._np = np
        self._mp = mp
        self._landmarker = mp_vision.HandLandmarker.create_from_options(options)

    def __enter__(self) -> MediaPipeHandLandmarkExtractor:
        self._ensure_initialized()
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()

    def close(self) -> None:
        if self._landmarker is not None:
            self._landmarker.close()
            self._landmarker = None

    def __call__(self, image_bytes: bytes, _member_path: str = "") -> list[HandObservation] | None:
        self._ensure_initialized()
        assert self._cv2 is not None and self._np is not None and self._mp is not None
        assert self._landmarker is not None

        buffer = self._np.frombuffer(image_bytes, dtype=self._np.uint8)
        bgr = self._cv2.imdecode(buffer, self._cv2.IMREAD_COLOR)
        if bgr is None:
            return None
        rgb = self._cv2.cvtColor(bgr, self._cv2.COLOR_BGR2RGB)
        mp_image = self._mp.Image(image_format=self._mp.ImageFormat.SRGB, data=rgb)
        result = self._landmarker.detect(mp_image)

        observations: list[HandObservation] = []
        hand_landmarks = result.hand_landmarks or []
        handedness_list = result.handedness or []
        for idx, landmarks in enumerate(hand_landmarks):
            handedness = "unknown"
            if idx < len(handedness_list) and handedness_list[idx]:
                category = str(handedness_list[idx][0].category_name or "").strip().lower()
                if category in {"left", "right"}:
                    handedness = category
            points = [(float(pt.x), float(pt.y)) for pt in landmarks]
            observations.append(HandObservation(handedness=handedness, landmarks=points))
        return observations


def _interleave_by_cohort_for_label(
    items: Sequence[SinghMemberInfo],
    *,
    seed: int | None,
) -> list[SinghMemberInfo]:
    """Order candidates for one class round-robin across cohorts (and raw variants)."""
    by_cohort: dict[str, list[SinghMemberInfo]] = defaultdict(list)
    for info in sorted(items, key=lambda item: item.member_path):
        by_cohort[info.cohort].append(info)

    rng = random.Random(seed) if seed is not None else None
    cohort_queues: list[list[SinghMemberInfo]] = []
    for cohort in sorted(by_cohort.keys()):
        bucket = by_cohort[cohort]
        if rng is not None:
            rng.shuffle(bucket)
        cohort_queues.append(bucket)

    ordered: list[SinghMemberInfo] = []
    idx = 0
    while True:
        progressed = False
        for queue in cohort_queues:
            if idx < len(queue):
                ordered.append(queue[idx])
                progressed = True
        if not progressed:
            break
        idx += 1
    return ordered


def prepare_singh_isl_jsonl(
    zip_path: str | Path,
    output_path: str | Path,
    *,
    task_path: str | Path = Path("apps/flutter_app/assets/mediapipe/hand_landmarker.task"),
    max_per_class: int | None = 360,
    max_per_cohort_per_class: int | None = None,
    include_hindi: bool = False,
    seed: int | None = 42,
    extractor: LandmarkExtractor | None = None,
) -> SinghPrepStats:
    """Stream Singh et al. 2022 images from ZIP to a balanced 93-float JSONL file."""
    if max_per_class is not None and max_per_class < 1:
        raise ValueError(f"max_per_class must be >= 1, got {max_per_class}")
    if max_per_cohort_per_class is not None and max_per_cohort_per_class < 1:
        raise ValueError(
            f"max_per_cohort_per_class must be >= 1, got {max_per_cohort_per_class}"
        )

    stats = SinghPrepStats()
    destination = Path(output_path)
    destination.parent.mkdir(parents=True, exist_ok=True)

    candidates_by_label: dict[str, list[SinghMemberInfo]] = defaultdict(list)
    with zipfile.ZipFile(zip_path) as archive:
        for member_info in sorted(archive.infolist(), key=lambda m: m.filename):
            if member_info.is_dir():
                continue
            stats.entries_seen += 1
            parsed, reason = classify_singh_member_path(
                member_info.filename,
                include_hindi=include_hindi,
            )
            if parsed is None:
                stats.exclude(reason or "unrecognized_path")
                continue
            stats.candidate_images += 1
            candidates_by_label[parsed.label].append(parsed)

        per_class: dict[str, int] = defaultdict(int)
        per_cohort_class: dict[tuple[str, str], int] = defaultdict(int)

        owned_extractor: MediaPipeHandLandmarkExtractor | None = None
        active_extractor: LandmarkExtractor
        if extractor is not None:
            active_extractor = extractor
        else:
            owned_extractor = MediaPipeHandLandmarkExtractor(task_path)
            owned_extractor.__enter__()
            active_extractor = owned_extractor

        try:
            with destination.open("w", encoding="utf-8") as out:
                for label in sorted(candidates_by_label.keys()):
                    ordered = _interleave_by_cohort_for_label(
                        candidates_by_label[label],
                        seed=seed,
                    )
                    for info in ordered:
                        if (
                            max_per_cohort_per_class is not None
                            and per_cohort_class[(info.cohort, label)] >= max_per_cohort_per_class
                        ):
                            stats.exclude("cohort_cap")
                            continue
                        if max_per_class is not None and per_class[label] >= max_per_class:
                            stats.exclude("class_cap")
                            continue

                        image_bytes = archive.read(info.member_path)
                        hands = active_extractor(image_bytes, info.member_path)
                        if hands is None:
                            stats.exclude("image_decode_failed")
                            continue

                        bimanual = extract_bimanual_static_features(hands, rotation_degrees=0)
                        if not bimanual.left_present and not bimanual.right_present:
                            stats.exclude("no_hands_detected")
                            continue

                        row = {
                            "landmarks": bimanual.features,
                            "label": info.label,
                            "signer_id": info.signer_id,
                            "video_id": info.video_id,
                            "schema": FEATURE_SCHEMA,
                            "source_path": info.member_path,
                        }
                        out.write(json.dumps(row, separators=(",", ":")) + "\n")

                        stats.valid += 1
                        stats.written += 1
                        per_class[label] += 1
                        per_cohort_class[(info.cohort, label)] += 1
                        stats.per_class_counts[label] = per_class[label]
                        stats.per_cohort_counts[info.cohort] = (
                            stats.per_cohort_counts.get(info.cohort, 0) + 1
                        )
                        cohort_map = stats.per_cohort_class_counts.setdefault(info.cohort, {})
                        cohort_map[label] = per_cohort_class[(info.cohort, label)]
                        stats.cohorts.add(info.cohort)
                        if info.raw_label != info.label:
                            stats.raw_labels_mapped[info.raw_label] = info.label
        finally:
            if owned_extractor is not None:
                owned_extractor.close()

    return stats
