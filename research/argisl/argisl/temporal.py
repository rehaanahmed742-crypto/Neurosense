"""Explicitly masked, timestamp-based landmark utilities.

These generic utilities are NOT the official HWGATE preprocessing and are not
compatible with an official checkpoint until input parity has been verified.
"""
from __future__ import annotations

import numpy as np


def resample_landmarks(points, present, timestamps_ms, frames: int, *, max_gap_ms: float):
    """Resample between observed neighbors only; never fill missing landmarks."""
    points = np.asarray(points, dtype=np.float64)
    present = np.asarray(present, dtype=bool)
    times = np.asarray(timestamps_ms, dtype=np.float64)
    if points.ndim != 3 or points.shape[2] not in (2, 3):
        raise ValueError("points must have shape [time, joints, 2 or 3]")
    if present.shape != points.shape[:2] or times.shape != (points.shape[0],):
        raise ValueError("mask or timestamp shape does not match points")
    if not len(times) or frames < 1 or not np.isfinite(max_gap_ms) or max_gap_ms <= 0:
        raise ValueError("nonempty sequence, positive frame count and gap are required")
    if not np.isfinite(times).all() or np.any(np.diff(times) <= 0):
        raise ValueError("timestamps must be finite and strictly increasing")
    if not np.isfinite(points[present]).all():
        raise ValueError("observed landmarks must be finite")
    out_times = np.linspace(times[0], times[-1], frames)
    out = np.zeros((frames, *points.shape[1:]), dtype=np.float64)
    mask = np.zeros((frames, points.shape[1]), dtype=bool)
    for i, timestamp in enumerate(out_times):
        right = int(np.searchsorted(times, timestamp, side="left"))
        if right < len(times) and times[right] == timestamp:
            mask[i] = present[right]
            out[i, mask[i]] = points[right, mask[i]]
            continue
        if right == 0 or right == len(times):
            continue
        left = right - 1
        gap = times[right] - times[left]
        if gap > max_gap_ms:
            continue
        mask[i] = present[left] & present[right]
        alpha = (timestamp - times[left]) / gap
        out[i, mask[i]] = (1 - alpha) * points[left, mask[i]] + alpha * points[right, mask[i]]
    return out, mask, out_times


def normalize_body(points, present, *, origin: int, left_shoulder: int, right_shoulder: int):
    """Subtract a named origin and scale by 2-D shoulder width in each frame.

    Missing or degenerate reference joints mask the entire frame. Indices must
    be supplied by the caller's documented landmark schema.
    """
    points = np.asarray(points, dtype=np.float64)
    present = np.asarray(present, dtype=bool)
    if points.ndim != 3 or points.shape[2] not in (2, 3) or present.shape != points.shape[:2]:
        raise ValueError("incompatible points and mask shapes")
    if any(index < 0 or index >= points.shape[1] for index in (origin, left_shoulder, right_shoulder)):
        raise ValueError("reference landmark index out of range")
    if not np.isfinite(points[present]).all():
        raise ValueError("observed landmarks must be finite")
    out = np.zeros_like(points)
    mask = present.copy()
    for frame in range(len(points)):
        if not all(present[frame, index] for index in (origin, left_shoulder, right_shoulder)):
            mask[frame] = False
            continue
        scale = np.linalg.norm(points[frame, left_shoulder, :2] - points[frame, right_shoulder, :2])
        if scale <= 1e-8:
            mask[frame] = False
            continue
        out[frame, mask[frame]] = (points[frame, mask[frame]] - points[frame, origin]) / scale
    return out, mask
