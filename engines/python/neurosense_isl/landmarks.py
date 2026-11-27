"""Multi-hand bimanual landmark extraction and temporal sequence buffering for ISL.

Implements the ``isl-bimanual-static-v1`` (93-float) feature layout with exact
rotation parity against Dart's ``rotateNormalizedPoint(..., mirror: false)``
and deterministic temporal windowing for dynamic/continuous ISL modeling.
"""

from __future__ import annotations

import math
from collections import deque
from dataclasses import dataclass
from typing import Sequence

FEATURE_SCHEMA = "isl-bimanual-static-v1"
FEATURE_DIM = 93
HAND_LANDMARK_COUNT = 21
VALID_HANDEDNESS = frozenset({"left", "right", "unknown"})


@dataclass(frozen=True)
class HandObservation:
    """Single detected hand observation in raw normalized frame coordinates."""

    handedness: str
    landmarks: Sequence[tuple[float, float]]


@dataclass(frozen=True)
class BimanualFrameFeatures:
    """Extracted ``isl-bimanual-static-v1`` feature vector and slot metadata."""

    features: list[float]
    left_present: bool
    right_present: bool
    rotation_degrees: int = 0
    schema: str = FEATURE_SCHEMA
    left_landmarks: tuple[tuple[float, float], ...] | None = None
    right_landmarks: tuple[tuple[float, float], ...] | None = None


def rotate_normalized_point(x: float, y: float, rotation_degrees: int) -> tuple[float, float]:
    """Rotate a normalized [0, 1] point clockwise without mirroring.

    Matches Dart's ``rotateNormalizedPoint(x, y, rotationDegrees, mirror: false)``
    in ``preview_transform.dart``:
      quarter_turns = (rotation_degrees // 90) % 4
      1 -> (1.0 - y, x)
      2 -> (1.0 - x, 1.0 - y)
      3 -> (y, 1.0 - x)
      else -> (x, y)
    """
    fx = float(x)
    fy = float(y)
    quarter_turns = (int(rotation_degrees) // 90) % 4
    if quarter_turns == 1:
        return (1.0 - fy, fx)
    if quarter_turns == 2:
        return (1.0 - fx, 1.0 - fy)
    if quarter_turns == 3:
        return (fy, 1.0 - fx)
    return (fx, fy)


def _as_finite_float(value: object, context: str) -> float:
    if isinstance(value, bool):
        raise ValueError(f"{context}: boolean is not a valid coordinate")
    try:
        numeric = float(value)  # type: ignore[arg-type]
    except (TypeError, ValueError) as error:
        raise ValueError(f"{context}: invalid numeric coordinate") from error
    if not math.isfinite(numeric):
        raise ValueError(f"{context}: non-finite coordinate")
    return numeric


def validate_hand_landmarks(
    hand: HandObservation | Sequence[Sequence[float]],
) -> list[tuple[float, float]]:
    """Strictly validate a hand has 21 finite (x, y) coordinates.

    Raises ``ValueError`` if handedness is invalid, the landmark count is not 21,
    or any coordinate is non-finite / malformed.
    """
    if isinstance(hand, HandObservation):
        if not isinstance(hand.handedness, str):
            raise ValueError("handedness must be a string")
        label = hand.handedness.strip().lower()
        if label not in VALID_HANDEDNESS:
            raise ValueError(f"invalid handedness: {hand.handedness!r}")
        points = hand.landmarks
    else:
        points = hand

    if isinstance(points, (str, bytes)) or not isinstance(points, Sequence):
        raise ValueError("landmarks must be a sequence of 21 (x, y) points")
    if len(points) != HAND_LANDMARK_COUNT:
        raise ValueError(f"expected {HAND_LANDMARK_COUNT} landmarks, got {len(points)}")

    validated: list[tuple[float, float]] = []
    for index, point in enumerate(points):
        if isinstance(point, (str, bytes)) or not isinstance(point, Sequence) or len(point) < 2:
            raise ValueError(f"landmark {index}: expected (x, y) pair")
        px = _as_finite_float(point[0], f"landmark {index}.x")
        py = _as_finite_float(point[1], f"landmark {index}.y")
        validated.append((px, py))
    return validated


def _dist(a: tuple[float, float], b: tuple[float, float]) -> float:
    return math.hypot(b[0] - a[0], b[1] - a[1])


def _flatten_hand(points: Sequence[tuple[float, float]] | None) -> list[float]:
    if points is None:
        return [0.0] * (HAND_LANDMARK_COUNT * 2)
    flat: list[float] = []
    for x, y in points:
        flat.append(x)
        flat.append(y)
    return flat


def extract_bimanual_static_features(
    hands: Sequence[HandObservation],
    rotation_degrees: int = 0,
    *,
    strict: bool = False,
) -> BimanualFrameFeatures:
    """Extract a 93-float ``isl-bimanual-static-v1`` vector from hand observations.

    Invalid hands are ignored when ``strict=False`` and raise ``ValueError`` when
    ``strict=True``. Coordinates are rotated upright by ``rotation_degrees`` with
    no automatic mirroring.
    """
    rotated_hands: list[tuple[str, list[tuple[float, float]]]] = []
    for hand in hands:
        try:
            validated = validate_hand_landmarks(hand)
        except (ValueError, TypeError):
            if strict:
                raise
            continue
        label = hand.handedness.strip().lower()
        rotated = [rotate_normalized_point(x, y, rotation_degrees) for x, y in validated]
        rotated_hands.append((label, rotated))

    left_count = sum(1 for label, _ in rotated_hands if label == "left")
    right_count = sum(1 for label, _ in rotated_hands if label == "right")

    left_slot: list[tuple[float, float]] | None = None
    right_slot: list[tuple[float, float]] | None = None
    unassigned: list[tuple[float, float, int, list[tuple[float, float]]]] = []

    for index, (label, pts) in enumerate(rotated_hands):
        if label == "left" and left_count == 1 and left_slot is None:
            left_slot = pts
        elif label == "right" and right_count == 1 and right_slot is None:
            right_slot = pts
        else:
            wrist_x, wrist_y = pts[0]
            unassigned.append((wrist_x, wrist_y, index, pts))

    # Deterministic spatial fallback for 'unknown' or duplicate explicit labels:
    # smaller rotated wrist x -> left slot, larger rotated wrist x -> right slot.
    unassigned.sort(key=lambda item: (item[0], item[1], item[2]))
    for _, _, _, pts in unassigned:
        if left_slot is not None and right_slot is not None:
            break
        if left_slot is None:
            left_slot = pts
        elif right_slot is None:
            right_slot = pts

    left_present = left_slot is not None
    right_present = right_slot is not None

    if left_slot is not None and right_slot is not None:
        dx = right_slot[0][0] - left_slot[0][0]
        dy = right_slot[0][1] - left_slot[0][1]
        inter_dist = math.hypot(dx, dy)
    else:
        dx = 0.0
        dy = 0.0
        inter_dist = 0.0

    left_palm_span = _dist(left_slot[0], left_slot[9]) if left_slot is not None else 0.0
    right_palm_span = _dist(right_slot[0], right_slot[9]) if right_slot is not None else 0.0
    left_pinch = _dist(left_slot[4], left_slot[8]) if left_slot is not None else 0.0
    right_pinch = _dist(right_slot[4], right_slot[8]) if right_slot is not None else 0.0

    features = (
        _flatten_hand(left_slot)
        + _flatten_hand(right_slot)
        + [
            1.0 if left_present else 0.0,
            1.0 if right_present else 0.0,
            dx,
            dy,
            inter_dist,
            left_palm_span,
            right_palm_span,
            left_pinch,
            right_pinch,
        ]
    )

    return BimanualFrameFeatures(
        features=features,
        left_present=left_present,
        right_present=right_present,
        rotation_degrees=int(rotation_degrees),
        schema=FEATURE_SCHEMA,
        left_landmarks=tuple(left_slot) if left_slot is not None else None,
        right_landmarks=tuple(right_slot) if right_slot is not None else None,
    )


class TemporalLandmarkBuffer:
    """Fixed-horizon temporal buffer with monotonic/staleness guards and masks.

    When fewer than ``max_frames`` frames have been pushed, ``sequence()``
    left-pads with ``0.0`` feature vectors and ``0.0`` mask entries so the
    most recent observations remain right-aligned at the end of the window.
    When more than ``max_frames`` frames are pushed, only the latest
    ``max_frames`` observations are retained.
    """

    def __init__(
        self,
        max_frames: int = 30,
        feature_dim: int = FEATURE_DIM,
        max_stale_ms: int = 1000,
    ) -> None:
        if max_frames < 1:
            raise ValueError(f"max_frames must be >= 1, got {max_frames}")
        if feature_dim < 1:
            raise ValueError(f"feature_dim must be >= 1, got {feature_dim}")
        if max_stale_ms < 0:
            raise ValueError(f"max_stale_ms must be >= 0, got {max_stale_ms}")
        self.max_frames = int(max_frames)
        self.feature_dim = int(feature_dim)
        self.max_stale_ms = int(max_stale_ms)
        self._frames: deque[list[float]] = deque(maxlen=self.max_frames)
        self._masks: deque[float] = deque(maxlen=self.max_frames)
        self.last_timestamp_ms: int | None = None

    def __len__(self) -> int:
        return len(self._frames)

    def push(
        self,
        features: Sequence[float],
        timestamp_ms: int,
        has_hands: bool,
        now_ms: int | None = None,
    ) -> bool:
        """Validate and append one frame if monotonic, fresh, and finite."""
        if isinstance(timestamp_ms, bool) or not isinstance(timestamp_ms, int):
            return False
        if self.last_timestamp_ms is not None and timestamp_ms <= self.last_timestamp_ms:
            return False
        if now_ms is not None:
            if isinstance(now_ms, bool) or not isinstance(now_ms, int):
                return False
            if (now_ms - timestamp_ms) > self.max_stale_ms:
                return False
        if isinstance(features, (str, bytes)) or not isinstance(features, Sequence):
            return False
        if len(features) != self.feature_dim:
            return False

        validated: list[float] = []
        for value in features:
            if isinstance(value, bool):
                return False
            try:
                numeric = float(value)
            except (TypeError, ValueError):
                return False
            if not math.isfinite(numeric):
                return False
            validated.append(numeric)

        self._frames.append(validated)
        self._masks.append(1.0 if has_hands else 0.0)
        self.last_timestamp_ms = timestamp_ms
        return True

    def sequence(self) -> tuple[list[list[float]], list[float]]:
        """Return ``(frames, mask)`` of exact length ``max_frames`` (left-padded)."""
        pad_count = self.max_frames - len(self._frames)
        frames = [[0.0] * self.feature_dim for _ in range(pad_count)] + [
            list(frame) for frame in self._frames
        ]
        mask = [0.0] * pad_count + list(self._masks)
        return frames, mask

    def reset(self) -> None:
        """Clear buffered frames, masks, and timestamp watermark."""
        self._frames.clear()
        self._masks.clear()
        self.last_timestamp_ms = None
