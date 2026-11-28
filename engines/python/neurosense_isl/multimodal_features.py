"""Multimodal ISL feature extraction (`isl-multimodal-holistic-v1`).

Combines the 93-dim bimanual hand representation (`isl-bimanual-static-v1`)
with 18 upper-body pose coordinates (9 landmarks normalized to shoulder
midpoint & shoulder width) and 4 strictly linguistic spatial/motion scalars
(pose validity mask, left/right hand-to-head distance, bimanual motion energy)
for a total of 115 floats per frame.

Privacy & Safety:
- Processes geometric skeletal landmarks only.
- Never performs identity recognition, emotion classification, or sensitive
  attribute inference.
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Iterable, Sequence

from neurosense_isl.landmarks import (
    FEATURE_DIM as BIMANUAL_FEATURE_DIM,
    HandObservation,
    extract_bimanual_static_features,
    rotate_normalized_point,
)

MULTIMODAL_SCHEMA_VERSION = "isl-multimodal-holistic-v1"
POSE_UPPER_BODY_LANDMARKS = 9
POSE_FEATURE_DIM = POSE_UPPER_BODY_LANDMARKS * 2  # 18
LINGUISTIC_SPATIAL_DIM = 4
MULTIMODAL_FEATURE_DIM = (
    BIMANUAL_FEATURE_DIM + POSE_FEATURE_DIM + LINGUISTIC_SPATIAL_DIM
)  # 115

# Canonical MediaPipe Pose 33-point landmark indices used for signing space:
# nose (0), left/right shoulder (11,12), left/right elbow (13,14),
# left/right wrist (15,16), left/right hip (23,24).
CANONICAL_POSE_INDICES = (0, 11, 12, 13, 14, 15, 16, 23, 24)


@dataclass(frozen=True)
class UpperBodyPoseObservation:
    """9 upper-body normalized 2D landmarks in canonical order."""

    points: tuple[tuple[float, float], ...]
    visibility: tuple[float, ...] | None = None


@dataclass(frozen=True)
class MultimodalFrameResult:
    """Extracted 115-float frame vector and validity flags."""

    features: list[float]
    left_present: bool
    right_present: bool
    pose_valid: bool
    motion_energy: float

    @property
    def has_any_hand(self) -> bool:
        return self.left_present or self.right_present


def _finite_point(pt: Sequence[float]) -> tuple[float, float]:
    if len(pt) < 2:
        raise ValueError("each landmark must have at least (x, y)")
    x = float(pt[0])
    y = float(pt[1])
    if not (math.isfinite(x) and math.isfinite(y)):
        raise ValueError("pose coordinates must be finite")
    return x, y


def pose_from_mediapipe_33(
    landmarks: Sequence[Sequence[float]],
    visibility: Sequence[float] | None = None,
) -> UpperBodyPoseObservation | None:
    """Slices canonical 9 upper-body landmarks from a 33-point MediaPipe Pose."""
    if len(landmarks) < 25:
        return None
    pts = tuple(_finite_point(landmarks[idx]) for idx in CANONICAL_POSE_INDICES)
    vis = (
        tuple(float(visibility[idx]) for idx in CANONICAL_POSE_INDICES)
        if visibility is not None and len(visibility) >= 25
        else None
    )
    return UpperBodyPoseObservation(points=pts, visibility=vis)


def extract_multimodal_frame(
    hands: Iterable[HandObservation],
    pose: UpperBodyPoseObservation | None = None,
    *,
    rotation_degrees: int = 0,
    prev_bimanual: Sequence[float] | None = None,
    min_pose_visibility: float = 0.25,
) -> MultimodalFrameResult:
    """Extract 115-dim `isl-multimodal-holistic-v1` features for one frame.

    Layout:
      [0..92]   : `isl-bimanual-static-v1` (93 floats, rotated upright, unmirrored)
      [93..110] : 9 upper-body pose points (x, y) normalized by shoulder midpoint
                  and shoulder span (clamped to >= 0.05), zeroed when missing
      [111]     : pose_valid (1.0 if upper-body pose is usable, else 0.0)
      [112]     : left_hand_to_head_dist (upright normalized distance, 0.0 if missing)
      [113]     : right_hand_to_head_dist (upright normalized distance, 0.0 if missing)
      [114]     : bimanual_motion_energy (mean wrist delta vs prev_bimanual, [0, 1])
    """
    hand_list = list(hands)
    bimanual = extract_bimanual_static_features(hand_list, rotation_degrees=rotation_degrees)
    features = list(bimanual.features)

    pose_features = [0.0] * POSE_FEATURE_DIM
    pose_valid = False
    nose_upright: tuple[float, float] | None = None

    if pose is not None and len(pose.points) == POSE_UPPER_BODY_LANDMARKS:
        rotated_pose = [
            rotate_normalized_point(
                _finite_point(pt)[0],
                _finite_point(pt)[1],
                rotation_degrees,
            )
            for pt in pose.points
        ]
        vis_ok = True
        if pose.visibility is not None and len(pose.visibility) == POSE_UPPER_BODY_LANDMARKS:
            # Require nose (0) and shoulders (1, 2) to have sufficient visibility.
            if (
                pose.visibility[0] < min_pose_visibility
                or pose.visibility[1] < min_pose_visibility
                or pose.visibility[2] < min_pose_visibility
            ):
                vis_ok = False

        if vis_ok:
            nose_upright = rotated_pose[0]
            l_shoulder = rotated_pose[1]
            r_shoulder = rotated_pose[2]
            mid_x = 0.5 * (l_shoulder[0] + r_shoulder[0])
            mid_y = 0.5 * (l_shoulder[1] + r_shoulder[1])
            shoulder_span = math.hypot(
                r_shoulder[0] - l_shoulder[0], r_shoulder[1] - l_shoulder[1]
            )
            scale = max(shoulder_span, 0.05)

            for idx, (px, py) in enumerate(rotated_pose):
                point_visible = True
                if (
                    pose.visibility is not None
                    and len(pose.visibility) == POSE_UPPER_BODY_LANDMARKS
                    and pose.visibility[idx] < min_pose_visibility
                ):
                    point_visible = False
                if point_visible:
                    pose_features[idx * 2] = (px - mid_x) / scale
                    pose_features[idx * 2 + 1] = (py - mid_y) / scale
            pose_valid = True

    features.extend(pose_features)
    features.append(1.0 if pose_valid else 0.0)

    left_to_head = 0.0
    right_to_head = 0.0
    if pose_valid and nose_upright is not None:
        if bimanual.left_present:
            left_to_head = math.hypot(
                bimanual.features[0] - nose_upright[0],
                bimanual.features[1] - nose_upright[1],
            )
        if bimanual.right_present:
            right_to_head = math.hypot(
                bimanual.features[42] - nose_upright[0],
                bimanual.features[43] - nose_upright[1],
            )

    motion_energy = 0.0
    if prev_bimanual is not None and len(prev_bimanual) >= BIMANUAL_FEATURE_DIM:
        deltas: list[float] = []
        if bimanual.left_present and prev_bimanual[84] > 0.5:
            deltas.append(
                math.hypot(
                    bimanual.features[0] - prev_bimanual[0],
                    bimanual.features[1] - prev_bimanual[1],
                )
            )
        if bimanual.right_present and prev_bimanual[85] > 0.5:
            deltas.append(
                math.hypot(
                    bimanual.features[42] - prev_bimanual[42],
                    bimanual.features[43] - prev_bimanual[43],
                )
            )
        if deltas:
            motion_energy = min(1.0, max(0.0, sum(deltas) / len(deltas)))

    features.extend([left_to_head, right_to_head, motion_energy])
    return MultimodalFrameResult(
        features=features,
        left_present=bimanual.left_present,
        right_present=bimanual.right_present,
        pose_valid=pose_valid,
        motion_energy=motion_energy,
    )
