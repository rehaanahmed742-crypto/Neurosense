"""Export deterministic ISL bimanual & temporal parity fixtures for Python and Dart.

Synthetic test coordinates only — not research data.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_isl.landmarks import (  # noqa: E402
    FEATURE_DIM,
    FEATURE_SCHEMA,
    HandObservation,
    TemporalLandmarkBuffer,
    extract_bimanual_static_features,
)

OUTPUT_PATHS = (
    ROOT / "tests" / "fixtures" / "isl_landmark_parity.json",
    ROOT / "apps" / "flutter_app" / "test" / "fixtures" / "isl_landmark_parity.json",
)


def _make_hand_points(base_x: float, base_y: float, scale: float) -> list[list[float]]:
    points: list[list[float]] = []
    for i in range(21):
        px = round(base_x + ((i % 5) - 2) * 0.02 * scale + (i * 0.004 * scale), 6)
        py = round(base_y - (i // 5) * 0.04 * scale - (i % 3) * 0.005 * scale, 6)
        points.append([px, py])
    return points


def _build_frame_cases() -> list[dict]:
    left_pts = _make_hand_points(0.30, 0.72, 1.0)
    right_pts = _make_hand_points(0.70, 0.68, 1.1)

    raw_cases = [
        (
            "single_left_0deg",
            0,
            [{"handedness": "left", "landmarks": left_pts}],
        ),
        (
            "single_right_0deg",
            0,
            [{"handedness": "right", "landmarks": right_pts}],
        ),
        (
            "bimanual_0deg",
            0,
            [
                {"handedness": "left", "landmarks": left_pts},
                {"handedness": "right", "landmarks": right_pts},
            ],
        ),
        (
            "bimanual_90deg",
            90,
            [
                {"handedness": "left", "landmarks": left_pts},
                {"handedness": "right", "landmarks": right_pts},
            ],
        ),
        (
            "bimanual_180deg",
            180,
            [
                {"handedness": "left", "landmarks": left_pts},
                {"handedness": "right", "landmarks": right_pts},
            ],
        ),
        (
            "bimanual_270deg",
            270,
            [
                {"handedness": "left", "landmarks": left_pts},
                {"handedness": "right", "landmarks": right_pts},
            ],
        ),
        (
            "unknown_handedness_sorted_by_wrist_x",
            0,
            [
                {"handedness": "unknown", "landmarks": right_pts},
                {"handedness": "unknown", "landmarks": left_pts},
            ],
        ),
        (
            "no_hands_0deg",
            0,
            [],
        ),
    ]

    cases: list[dict] = []
    for name, rotation_degrees, raw_hands in raw_cases:
        observations = [
            HandObservation(
                handedness=item["handedness"],
                landmarks=[(pt[0], pt[1]) for pt in item["landmarks"]],
            )
            for item in raw_hands
        ]
        extracted = extract_bimanual_static_features(
            observations,
            rotation_degrees=rotation_degrees,
        )
        cases.append(
            {
                "name": name,
                "rotation_degrees": rotation_degrees,
                "hands": raw_hands,
                "expected_left_present": extracted.left_present,
                "expected_right_present": extracted.right_present,
                "expected_features": extracted.features,
            }
        )
    return cases


def _build_temporal_case() -> dict:
    max_frames = 30
    max_stale_ms = 1000
    buffer = TemporalLandmarkBuffer(
        max_frames=max_frames,
        feature_dim=FEATURE_DIM,
        max_stale_ms=max_stale_ms,
    )
    left_pts = _make_hand_points(0.28, 0.70, 1.0)
    right_pts = _make_hand_points(0.72, 0.66, 1.05)

    push_specs = [
        (
            1000,
            1050,
            True,
            0,
            [{"handedness": "left", "landmarks": left_pts}],
        ),
        (
            1050,
            1100,
            True,
            90,
            [
                {"handedness": "left", "landmarks": left_pts},
                {"handedness": "right", "landmarks": right_pts},
            ],
        ),
        (
            1050,  # non-monotonic -> rejected
            1120,
            True,
            0,
            [{"handedness": "right", "landmarks": right_pts}],
        ),
        (
            1100,
            2500,  # stale (2500 - 1100 = 1400 > 1000) -> rejected
            True,
            0,
            [{"handedness": "right", "landmarks": right_pts}],
        ),
        (
            1120,
            1150,
            False,
            0,
            [],
        ),
        (
            1180,
            1200,
            True,
            0,
            [
                {"handedness": "left", "landmarks": left_pts},
                {"handedness": "right", "landmarks": right_pts},
            ],
        ),
    ]

    pushes: list[dict] = []
    for timestamp_ms, now_ms, has_hands, rotation_degrees, raw_hands in push_specs:
        observations = [
            HandObservation(
                handedness=item["handedness"],
                landmarks=[(pt[0], pt[1]) for pt in item["landmarks"]],
            )
            for item in raw_hands
        ]
        extracted = extract_bimanual_static_features(
            observations,
            rotation_degrees=rotation_degrees,
        )
        accepted = buffer.push(
            extracted.features,
            timestamp_ms=timestamp_ms,
            has_hands=has_hands,
            now_ms=now_ms,
        )
        pushes.append(
            {
                "timestamp_ms": timestamp_ms,
                "now_ms": now_ms,
                "has_hands": has_hands,
                "rotation_degrees": rotation_degrees,
                "hands": raw_hands,
                "features": extracted.features,
                "expected_accepted": accepted,
            }
        )

    sequence, mask = buffer.sequence()
    return {
        "max_frames": max_frames,
        "feature_dim": FEATURE_DIM,
        "max_stale_ms": max_stale_ms,
        "pushes": pushes,
        "expected_sequence": sequence,
        "expected_mask": mask,
    }


def main() -> None:
    payload = {
        "schema": FEATURE_SCHEMA,
        "feature_dim": FEATURE_DIM,
        "note": "Deterministic synthetic fixtures for Python/Dart ISL landmark parity. NOT research data.",
        "frame_cases": _build_frame_cases(),
        "temporal_buffer_case": _build_temporal_case(),
    }
    serialized = json.dumps(payload, indent=2) + "\n"
    for destination in OUTPUT_PATHS:
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(serialized, encoding="utf-8")
        print(f"Wrote ISL parity fixture to {destination}")


if __name__ == "__main__":
    main()
