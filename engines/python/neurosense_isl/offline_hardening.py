"""Offline (limited) ISL pipeline hardening.

Two focused fixes for the closed-set fallback mode:

1. Short-term ``0h``/``1h`` tracking dropouts are linearly interpolated instead
   of being fed to inference as zeroed landmark blocks. Long dropouts pause the
   window rather than predicting on empty frames.
2. A strict three-part OOV gate replaces a single loose confidence check.

Pure functions only: no MediaPipe / network dependency, so they are testable in
the plain Python unit environment.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Sequence

# 93-dim bimanual layout from landmarks.py: 21 points per hand (x, y, z) then
# per-hand metadata; indices 84/85 are the hand-presence flags.
LEFT_SLICE = slice(0, 42)
RIGHT_SLICE = slice(42, 84)
LEFT_PRESENT_INDEX = 84
RIGHT_PRESENT_INDEX = 85
MIN_HAND_FEATURES = 86

MAX_DROPOUT_FRAMES = 3
PAUSE_AFTER_MISSING_FRAMES = 5


@dataclass(frozen=True)
class DropoutRepair:
    frames: list[list[float]]
    hand_counts: list[int]
    paused: bool
    repaired_frames: int


@dataclass(frozen=True)
class OOVGateResult:
    accepted: bool
    reason: str  # accepted | low_top1 | low_margin | no_temporal_consensus


def _present(frame: Sequence[float], index: int) -> bool:
    return len(frame) > index and frame[index] > 0.5


def _interpolate_block(
    frames: list[list[float]],
    block: slice,
    present: list[bool],
    flag_index: int,
    max_gap: int,
) -> tuple[int, int]:
    """Fill absent runs of at most ``max_gap`` frames between two valid anchors.

    Returns ``(repaired_frames, longest_absent_run)``.
    """
    repaired = 0
    longest_run = 0
    index = 0
    while index < len(frames):
        if present[index]:
            index += 1
            continue
        start = index
        while index < len(frames) and not present[index]:
            index += 1
        end = index - 1
        run_length = end - start + 1
        longest_run = max(longest_run, run_length)
        if start == 0 or end == len(frames) - 1 or run_length > max_gap:
            continue  # no two-sided anchor: never invent landmarks
        before, after = start - 1, end + 1
        span = after - before
        for offset, frame_index in enumerate(range(start, end + 1), start=1):
            alpha = offset / span
            frames[frame_index][block] = [
                frames[before][block][j] * (1.0 - alpha)
                + frames[after][block][j] * alpha
                for j in range(len(frames[before][block]))
            ]
            frames[frame_index][flag_index] = 1.0
            present[frame_index] = True
            repaired += 1
    return repaired, longest_run


def interpolate_hand_dropouts(
    frames: Sequence[Sequence[float]],
    *,
    max_gap: int = MAX_DROPOUT_FRAMES,
    pause_after: int = PAUSE_AFTER_MISSING_FRAMES,
) -> DropoutRepair:
    """Repair 1-3 frame hand dropouts and flag windows that should be paused.

    ``frames`` uses the 115-dim holistic layout; presence is read from the
    bimanual hand flags at indices 84/85. Original rows are never mutated.
    """
    if max_gap < 0 or pause_after < max_gap:
        raise ValueError("require pause_after >= max_gap >= 0")
    copied = [list(frame) for frame in frames]
    for frame in copied:
        if len(frame) < MIN_HAND_FEATURES:
            raise ValueError("hand feature rows must have at least 86 values")
    if not copied:
        return DropoutRepair(frames=[], hand_counts=[], paused=True, repaired_frames=0)

    left_present = [_present(frame, LEFT_PRESENT_INDEX) for frame in copied]
    right_present = [_present(frame, RIGHT_PRESENT_INDEX) for frame in copied]
    repaired_left, longest_left = _interpolate_block(
        copied, LEFT_SLICE, left_present, LEFT_PRESENT_INDEX, max_gap
    )
    repaired_right, longest_right = _interpolate_block(
        copied, RIGHT_SLICE, right_present, RIGHT_PRESENT_INDEX, max_gap
    )
    hand_counts = [
        int(left_present[i]) + int(right_present[i]) for i in range(len(copied))
    ]
    paused = (
        max(longest_left, longest_right) > pause_after
        or not any(hand_counts)
    )
    return DropoutRepair(
        frames=copied,
        hand_counts=hand_counts,
        paused=paused,
        repaired_frames=repaired_left + repaired_right,
    )


def strict_oov_gate(
    top_probabilities: Sequence[float],
    class_id: int,
    recent_winners: Sequence[int],
    *,
    min_top1: float = 0.80,
    min_margin: float = 0.35,
    consensus_windows: int = 2,
) -> OOVGateResult:
    """Require top-1 >= 0.80, margin >= 0.35 and N consecutive window winners.

    ``recent_winners`` holds the winning class IDs of previous windows, oldest
    first. Temporal consensus is only satisfied when the last ``N-1`` winners
    already match ``class_id`` (the current window supplies the Nth).
    """
    if consensus_windows < 1:
        raise ValueError("consensus_windows must be >= 1")
    if not top_probabilities:
        return OOVGateResult(False, "low_top1")
    top1 = float(top_probabilities[0])
    top2 = float(top_probabilities[1]) if len(top_probabilities) > 1 else 0.0
    if top1 < min_top1:
        return OOVGateResult(False, "low_top1")
    if top1 - top2 < min_margin:
        return OOVGateResult(False, "low_margin")
    needed = consensus_windows - 1
    if len(recent_winners) < needed or any(
        winner != class_id for winner in list(recent_winners)[-needed:]
    ):
        return OOVGateResult(False, "no_temporal_consensus")
    return OOVGateResult(True, "accepted")
