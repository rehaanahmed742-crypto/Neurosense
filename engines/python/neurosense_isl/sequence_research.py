"""Experimental Step 11 continuous ISL sequence utilities (Research Only).

Provides CTC greedy gloss decoding, gloss-level Word Error Rate (WER), and a
non-manual grammatical markers schema dataclass for future continuous pose-CTC
experiments (e.g., ISL-CSLTR). Not intended for clinical or production claims.
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Any, Sequence


@dataclass(frozen=True)
class NonManualMarkers:
    """Experimental schema for ISL non-manual grammatical markers (head/face/torso)."""

    timestamp_ms: int = 0
    eyebrow_raise: float = 0.0
    eyebrow_furrow: float = 0.0
    head_nod: float = 0.0
    head_shake: float = 0.0
    head_tilt_deg: float = 0.0
    eye_gaze_x: float = 0.0
    eye_gaze_y: float = 0.0
    mouth_open: float = 0.0
    torso_lean_deg: float = 0.0
    valid: bool = False
    experimental: bool = True

    def to_dict(self) -> dict[str, Any]:
        return {
            "timestamp_ms": self.timestamp_ms,
            "eyebrow_raise": self.eyebrow_raise,
            "eyebrow_furrow": self.eyebrow_furrow,
            "head_nod": self.head_nod,
            "head_shake": self.head_shake,
            "head_tilt_deg": self.head_tilt_deg,
            "eye_gaze_x": self.eye_gaze_x,
            "eye_gaze_y": self.eye_gaze_y,
            "mouth_open": self.mouth_open,
            "torso_lean_deg": self.torso_lean_deg,
            "valid": self.valid,
            "experimental": self.experimental,
        }


def ctc_greedy_decode(
    probs_seq: Sequence[Sequence[float]],
    labels: Sequence[str],
    blank_index: int = 0,
) -> list[str]:
    """Decode a sequence of per-step probability/logit vectors via greedy CTC.

    Collapses consecutive identical indices and drops ``blank_index``. Repeated
    glosses separated by at least one blank token are preserved.
    """
    if not probs_seq:
        return []
    width = len(probs_seq[0])
    if width == 0:
        raise ValueError("probability vectors must be non-empty")
    if blank_index < 0 or blank_index >= width:
        raise ValueError(f"blank_index {blank_index} out of range [0, {width})")

    if len(labels) == width:
        def label_for(idx: int) -> str:
            return labels[idx]
    elif len(labels) + 1 == width and blank_index == len(labels):
        def label_for(idx: int) -> str:
            return labels[idx]
    else:
        raise ValueError(
            f"labels length ({len(labels)}) incompatible with probability width ({width})"
        )

    decoded: list[str] = []
    previous_index: int | None = None
    for step, probs in enumerate(probs_seq):
        if len(probs) != width:
            raise ValueError(f"step {step}: expected width {width}, got {len(probs)}")
        for value in probs:
            if not math.isfinite(float(value)):
                raise ValueError(f"step {step}: non-finite probability/logit")
        best_index = max(range(width), key=lambda idx: float(probs[idx]))
        if best_index != blank_index and best_index != previous_index:
            decoded.append(label_for(best_index))
        previous_index = best_index
    return decoded


def _tokenize_glosses(value: Sequence[str] | str) -> list[str]:
    if isinstance(value, str):
        return value.strip().split()
    return [str(token) for token in value]


def word_error_rate(
    reference: Sequence[str] | str,
    hypothesis: Sequence[str] | str,
) -> float:
    """Compute gloss-level Word Error Rate: Levenshtein edit distance / len(reference).

    When ``reference`` is empty, returns ``0.0`` if ``hypothesis`` is also empty,
    otherwise ``1.0``.
    """
    ref = _tokenize_glosses(reference)
    hyp = _tokenize_glosses(hypothesis)
    if not ref:
        return 0.0 if not hyp else 1.0

    rows = len(ref) + 1
    cols = len(hyp) + 1
    dp = [[0] * cols for _ in range(rows)]
    for i in range(rows):
        dp[i][0] = i
    for j in range(cols):
        dp[0][j] = j

    for i in range(1, rows):
        for j in range(1, cols):
            cost = 0 if ref[i - 1] == hyp[j - 1] else 1
            dp[i][j] = min(
                dp[i - 1][j] + 1,      # deletion
                dp[i][j - 1] + 1,      # insertion
                dp[i - 1][j - 1] + cost,  # substitution
            )
    return dp[-1][-1] / len(ref)
