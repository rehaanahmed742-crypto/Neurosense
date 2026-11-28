"""Generate the cross-language 115-dim multimodal ISL parity fixture."""

from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_isl.landmarks import HandObservation  # noqa: E402
from neurosense_isl.multimodal_features import (  # noqa: E402
    MULTIMODAL_FEATURE_DIM,
    MULTIMODAL_SCHEMA_VERSION,
    UpperBodyPoseObservation,
    extract_multimodal_frame,
)


def _hand(base_x: float, base_y: float, handedness: str) -> HandObservation:
    pts = [
        (round(base_x + (i % 5) * 0.02, 6), round(base_y + (i // 5) * 0.02, 6))
        for i in range(21)
    ]
    return HandObservation(handedness=handedness, landmarks=pts)


def build_fixture() -> dict[str, object]:
    pose = UpperBodyPoseObservation(
        points=(
            (0.50, 0.22),  # nose
            (0.38, 0.36),  # left shoulder
            (0.62, 0.36),  # right shoulder
            (0.30, 0.52),  # left elbow
            (0.70, 0.52),  # right elbow
            (0.35, 0.64),  # left wrist
            (0.65, 0.60),  # right wrist
            (0.41, 0.72),  # left hip
            (0.59, 0.72),  # right hip
        ),
        visibility=(0.95, 0.96, 0.96, 0.9, 0.9, 0.85, 0.85, 0.8, 0.8),
    )

    frame1 = extract_multimodal_frame(
        hands=[_hand(0.34, 0.62, "Left"), _hand(0.64, 0.58, "Right")],
        pose=pose,
        rotation_degrees=90,
        prev_bimanual=None,
    )
    frame2 = extract_multimodal_frame(
        hands=[_hand(0.38, 0.50, "Left"), _hand(0.60, 0.44, "Right")],
        pose=pose,
        rotation_degrees=90,
        prev_bimanual=frame1.features[:93],
    )
    no_pose = extract_multimodal_frame(
        hands=[_hand(0.45, 0.55, "Right")],
        pose=None,
        rotation_degrees=0,
        prev_bimanual=frame1.features[:93],
    )

    return {
        "schema_version": MULTIMODAL_SCHEMA_VERSION,
        "feature_dim": MULTIMODAL_FEATURE_DIM,
        "cases": [
            {
                "name": "bimanual_with_pose_rot90_frame1",
                "rotation_degrees": 90,
                "hands": [
                    {
                        "handedness": "Left",
                        "points": [list(p) for p in _hand(0.34, 0.62, "Left").landmarks],
                    },
                    {
                        "handedness": "Right",
                        "points": [list(p) for p in _hand(0.64, 0.58, "Right").landmarks],
                    },
                ],
                "pose_points": [list(p) for p in pose.points],
                "pose_visibility": list(pose.visibility or ()),
                "prev_bimanual": None,
                "expected_features": frame1.features,
                "expected_pose_valid": frame1.pose_valid,
            },
            {
                "name": "bimanual_with_pose_rot90_frame2_motion",
                "rotation_degrees": 90,
                "hands": [
                    {
                        "handedness": "Left",
                        "points": [list(p) for p in _hand(0.38, 0.50, "Left").landmarks],
                    },
                    {
                        "handedness": "Right",
                        "points": [list(p) for p in _hand(0.60, 0.44, "Right").landmarks],
                    },
                ],
                "pose_points": [list(p) for p in pose.points],
                "pose_visibility": list(pose.visibility or ()),
                "prev_bimanual": frame1.features[:93],
                "expected_features": frame2.features,
                "expected_pose_valid": frame2.pose_valid,
            },
            {
                "name": "single_hand_missing_pose",
                "rotation_degrees": 0,
                "hands": [
                    {
                        "handedness": "Right",
                        "points": [list(p) for p in _hand(0.45, 0.55, "Right").landmarks],
                    },
                ],
                "pose_points": None,
                "pose_visibility": None,
                "prev_bimanual": frame1.features[:93],
                "expected_features": no_pose.features,
                "expected_pose_valid": no_pose.pose_valid,
            },
        ],
    }


def main() -> int:
    out = ROOT / "tests" / "fixtures" / "isl_multimodal_parity.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(build_fixture(), indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
