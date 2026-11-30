"""Reproducible continuous ISL recognition & translation research pipeline.

Supports:
- Dataset JSONL validation for paired continuous ISL-English records
  (ISLTranslate, iSign, ISL-CSLTR schemas).
- Strict signer/recording-independent split verification (zero leakage).
- Gloss-level WER with insertion / deletion / substitution breakdown.
- Translation metrics: corpus BLEU-4 (brevity penalty + smoothing) and chrF,
  plus negation and numeric token preservation checks.
- Boundary segmentation precision / recall / F1 evaluation.
- Clean `no_dataset` handling when external datasets have not been approved
  and downloaded yet (never fabricates model weights or metrics).
"""

from __future__ import annotations

import json
import math
import re
from collections import Counter
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterable, Sequence

from neurosense_isl.multimodal_features import MULTIMODAL_FEATURE_DIM

NEGATION_WORDS = frozenset({"no", "not", "never", "don't", "do not", "cannot", "can't", "none"})
_NUMBER_RE = re.compile(r"\b\d+(?:\.\d+)?\b")


@dataclass(frozen=True)
class ContinuousSignRecord:
    """Single paired continuous ISL sequence record for training/evaluation."""

    record_id: str
    signer_id: str
    split: str
    english: str
    glosses: tuple[str, ...]
    frames: tuple[tuple[float, ...], ...]
    timestamps_ms: tuple[int, ...]
    boundaries_ms: tuple[tuple[int, int], ...] = ()
    source_dataset: str = "unknown"
    recording_id: str = ""
    signer_id_verified: bool = False
    signer_provenance: str = ""
    glosses_verified: bool = False
    gloss_provenance: str = ""


@dataclass(frozen=True)
class WerBreakdown:
    """Detailed word/gloss error rate breakdown."""

    wer: float
    substitutions: int
    deletions: int
    insertions: int
    reference_length: int


def wer_breakdown(
    reference: Sequence[str] | str,
    hypothesis: Sequence[str] | str,
) -> WerBreakdown:
    """Compute Levenshtein alignment with S/D/I counts and WER."""
    ref = reference.strip().split() if isinstance(reference, str) else [str(t) for t in reference]
    hyp = hypothesis.strip().split() if isinstance(hypothesis, str) else [str(t) for t in hypothesis]
    if not ref:
        return WerBreakdown(
            wer=0.0 if not hyp else 1.0,
            substitutions=0,
            deletions=0,
            insertions=len(hyp),
            reference_length=0,
        )

    rows, cols = len(ref) + 1, len(hyp) + 1
    dp = [[0] * cols for _ in range(rows)]
    ops = [[""] * cols for _ in range(rows)]
    for i in range(1, rows):
        dp[i][0] = i
        ops[i][0] = "D"
    for j in range(1, cols):
        dp[0][j] = j
        ops[0][j] = "I"

    for i in range(1, rows):
        for j in range(1, cols):
            if ref[i - 1] == hyp[j - 1]:
                dp[i][j] = dp[i - 1][j - 1]
                ops[i][j] = "M"
            else:
                sub = dp[i - 1][j - 1] + 1
                dele = dp[i - 1][j] + 1
                ins = dp[i][j - 1] + 1
                best = min(sub, dele, ins)
                dp[i][j] = best
                if best == sub:
                    ops[i][j] = "S"
                elif best == dele:
                    ops[i][j] = "D"
                else:
                    ops[i][j] = "I"

    s = d = ins = 0
    i, j = len(ref), len(hyp)
    while i > 0 or j > 0:
        op = ops[i][j]
        if op == "M":
            i -= 1
            j -= 1
        elif op == "S":
            s += 1
            i -= 1
            j -= 1
        elif op == "D":
            d += 1
            i -= 1
        else:
            ins += 1
            j -= 1

    return WerBreakdown(
        wer=(s + d + ins) / len(ref),
        substitutions=s,
        deletions=d,
        insertions=ins,
        reference_length=len(ref),
    )


def _word_tokens(text: str) -> list[str]:
    return re.findall(r"[a-z0-9']+", text.lower())


def compute_bleu(
    references: Sequence[str],
    hypotheses: Sequence[str],
    max_n: int = 4,
) -> float:
    """Compute smoothed corpus BLEU-4 score in [0.0, 1.0]."""
    if len(references) != len(hypotheses) or not references:
        raise ValueError("references and hypotheses must be non-empty and equal length")

    ref_len_total = 0
    hyp_len_total = 0
    clipped_counts = [0] * max_n
    total_counts = [0] * max_n

    for ref, hyp in zip(references, hypotheses):
        ref_toks = _word_tokens(ref)
        hyp_toks = _word_tokens(hyp)
        ref_len_total += len(ref_toks)
        hyp_len_total += len(hyp_toks)

        for n in range(1, max_n + 1):
            hyp_ngrams = Counter(
                tuple(hyp_toks[i : i + n]) for i in range(max(0, len(hyp_toks) - n + 1))
            )
            ref_ngrams = Counter(
                tuple(ref_toks[i : i + n]) for i in range(max(0, len(ref_toks) - n + 1))
            )
            total_counts[n - 1] += sum(hyp_ngrams.values())
            for ng, cnt in hyp_ngrams.items():
                clipped_counts[n - 1] += min(cnt, ref_ngrams.get(ng, 0))

    if hyp_len_total == 0:
        return 0.0

    bp = 1.0 if hyp_len_total > ref_len_total else math.exp(1.0 - (ref_len_total / hyp_len_total))
    log_precisions = 0.0
    for n in range(max_n):
        # Chen & Cherry add-1 smoothing for short/low-resource evaluations.
        num = clipped_counts[n] + (0.0 if n == 0 else 1.0)
        den = total_counts[n] + (0.0 if n == 0 else 1.0)
        if num <= 0 or den <= 0:
            return 0.0
        log_precisions += math.log(num / den) / max_n
    return bp * math.exp(log_precisions)


def compute_chrf(
    references: Sequence[str],
    hypotheses: Sequence[str],
    max_order: int = 6,
    beta: float = 2.0,
) -> float:
    """Compute corpus character n-gram F-score (chrF) in [0.0, 1.0]."""
    if len(references) != len(hypotheses) or not references:
        raise ValueError("references and hypotheses must be non-empty and equal length")

    order_scores: list[float] = []
    beta_sq = beta * beta
    for n in range(1, max_order + 1):
        matches = 0
        total_hyp = 0
        total_ref = 0
        for ref, hyp in zip(references, hypotheses):
            ref_c = ref.strip()
            hyp_c = hyp.strip()
            r_ng = Counter(ref_c[i : i + n] for i in range(max(0, len(ref_c) - n + 1)))
            h_ng = Counter(hyp_c[i : i + n] for i in range(max(0, len(hyp_c) - n + 1)))
            total_ref += sum(r_ng.values())
            total_hyp += sum(h_ng.values())
            for ng, cnt in h_ng.items():
                matches += min(cnt, r_ng.get(ng, 0))
        if matches == 0 or total_hyp == 0 or total_ref == 0:
            order_scores.append(0.0)
            continue
        prec = matches / total_hyp
        rec = matches / total_ref
        order_scores.append((1 + beta_sq) * prec * rec / (beta_sq * prec + rec))
    return sum(order_scores) / len(order_scores)


def evaluate_semantic_preservation(
    references: Sequence[str],
    hypotheses: Sequence[str],
) -> dict[str, float | None]:
    """Measure negation and number preservation across translated sentences."""
    if len(references) != len(hypotheses):
        raise ValueError("references and hypotheses must match length")

    neg_ref = 0
    neg_preserved = 0
    num_ref = 0
    num_preserved = 0

    for ref, hyp in zip(references, hypotheses):
        ref_l = ref.lower()
        hyp_l = hyp.lower()
        has_neg_ref = any(
            re.search(rf"\b{re.escape(w)}\b", ref_l) is not None for w in NEGATION_WORDS
        )
        if has_neg_ref:
            neg_ref += 1
            if any(re.search(rf"\b{re.escape(w)}\b", hyp_l) is not None for w in NEGATION_WORDS):
                neg_preserved += 1

        ref_nums = _NUMBER_RE.findall(ref_l)
        if ref_nums:
            num_ref += len(ref_nums)
            hyp_nums = Counter(_NUMBER_RE.findall(hyp_l))
            for n in ref_nums:
                if hyp_nums.get(n, 0) > 0:
                    num_preserved += 1
                    hyp_nums[n] -= 1

    return {
        "negation_cases": float(neg_ref),
        "negation_preservation_rate": (neg_preserved / neg_ref) if neg_ref else None,
        "number_tokens": float(num_ref),
        "number_preservation_rate": (num_preserved / num_ref) if num_ref else None,
    }


def evaluate_boundary_detection(
    gold_boundaries_ms: Sequence[tuple[int, int]],
    pred_boundaries_ms: Sequence[tuple[int, int]],
    tolerance_ms: int = 350,
) -> dict[str, float]:
    """Evaluate utterance/sign boundary midpoint matching precision, recall, F1."""
    if not gold_boundaries_ms and not pred_boundaries_ms:
        return {"precision": 1.0, "recall": 1.0, "f1": 1.0}
    if not gold_boundaries_ms or not pred_boundaries_ms:
        return {"precision": 0.0, "recall": 0.0, "f1": 0.0}

    gold_mids = [(a + b) / 2.0 for a, b in gold_boundaries_ms]
    pred_mids = [(a + b) / 2.0 for a, b in pred_boundaries_ms]
    matched_gold: set[int] = set()
    tp = 0
    for pm in pred_mids:
        best_idx = None
        best_dist = float("inf")
        for gi, gm in enumerate(gold_mids):
            if gi in matched_gold:
                continue
            dist = abs(pm - gm)
            if dist <= tolerance_ms and dist < best_dist:
                best_dist = dist
                best_idx = gi
        if best_idx is not None:
            matched_gold.add(best_idx)
            tp += 1

    prec = tp / len(pred_mids)
    rec = tp / len(gold_mids)
    f1 = (2 * prec * rec / (prec + rec)) if (prec + rec) > 0 else 0.0
    return {"precision": prec, "recall": rec, "f1": f1}


def load_continuous_jsonl(
    path: Path,
    expected_dim: int = MULTIMODAL_FEATURE_DIM,
) -> list[ContinuousSignRecord]:
    """Load and strictly validate a continuous ISL-English JSONL dataset."""
    if not path.is_file():
        raise FileNotFoundError(f"Continuous ISL dataset not found at {path}")

    records: list[ContinuousSignRecord] = []
    with path.open("r", encoding="utf-8") as fh:
        for line_no, raw_line in enumerate(fh, start=1):
            stripped = raw_line.strip()
            if not stripped:
                continue
            row = json.loads(stripped)
            record_id = str(row.get("record_id") or "")
            signer_id = str(row.get("signer_id") or "")
            split = str(row["split"])
            if split not in {"train", "val", "test"}:
                raise ValueError(f"line {line_no}: invalid split '{split}'")
            english = str(row["english"]).strip()
            if not english:
                raise ValueError(f"line {line_no}: empty english translation")
            glosses = tuple(str(g) for g in row.get("glosses", []))
            frames_raw = row["frames"]
            if not frames_raw:
                raise ValueError(f"line {line_no}: empty frames sequence")
            frames: list[tuple[float, ...]] = []
            for frame in frames_raw:
                if len(frame) != expected_dim:
                    raise ValueError(
                        f"line {line_no}: expected frame dim {expected_dim}, got {len(frame)}"
                    )
                vals = tuple(float(v) for v in frame)
                if not all(math.isfinite(v) for v in vals):
                    raise ValueError(f"line {line_no}: non-finite feature value")
                frames.append(vals)

            timestamps = tuple(int(t) for t in row["timestamps_ms"])
            if len(timestamps) != len(frames):
                raise ValueError(f"line {line_no}: timestamps_ms length mismatch")
            if any(timestamps[i] <= timestamps[i - 1] for i in range(1, len(timestamps))):
                raise ValueError(f"line {line_no}: timestamps_ms must strictly increase")

            boundaries = tuple(
                (int(b[0]), int(b[1])) for b in row.get("boundaries_ms", [])
            )
            records.append(
                ContinuousSignRecord(
                    record_id=record_id,
                    signer_id=signer_id,
                    split=split,
                    english=english,
                    glosses=glosses,
                    frames=tuple(frames),
                    timestamps_ms=timestamps,
                    boundaries_ms=boundaries,
                    source_dataset=str(row.get("source_dataset", "unknown")),
                    recording_id=str(row.get("recording_id") or "").strip(),
                    signer_id_verified=row.get("signer_id_verified") is True,
                    signer_provenance=str(row.get("signer_provenance") or "").strip(),
                    glosses_verified=row.get("glosses_verified") is True,
                    gloss_provenance=str(row.get("gloss_provenance") or "").strip(),
                )
            )
    return records


def verify_signer_independent_splits(records: Iterable[ContinuousSignRecord]) -> dict[str, Any]:
    """Check supplied provenance and split IDs; source claims require human audit."""
    signers_by_split: dict[str, set[str]] = {"train": set(), "val": set(), "test": set()}
    ids_by_split: dict[str, set[str]] = {"train": set(), "val": set(), "test": set()}
    recordings_by_split: dict[str, set[str]] = {"train": set(), "val": set(), "test": set()}
    counts = {"train": 0, "val": 0, "test": 0}
    seen_ids: set[str] = set()
    duplicate_ids: set[str] = set()
    unverified_signers: list[str] = []
    unverified_glosses: list[str] = []
    missing_recordings: list[str] = []

    for rec in records:
        counts[rec.split] += 1
        signers_by_split[rec.split].add(rec.signer_id)
        ids_by_split[rec.split].add(rec.record_id)
        recordings_by_split[rec.split].add(rec.recording_id)
        if not rec.record_id.strip() or rec.record_id in seen_ids:
            duplicate_ids.add(rec.record_id)
        seen_ids.add(rec.record_id)
        if not rec.signer_id.strip() or not rec.signer_id_verified or not rec.signer_provenance:
            unverified_signers.append(rec.record_id)
        if not rec.recording_id:
            missing_recordings.append(rec.record_id)
        if (not rec.glosses or any(not gloss.strip() for gloss in rec.glosses)
                or not rec.glosses_verified or not rec.gloss_provenance):
            unverified_glosses.append(rec.record_id)

    signer_overlap = {
        "train_val": sorted(signers_by_split["train"] & signers_by_split["val"]),
        "train_test": sorted(signers_by_split["train"] & signers_by_split["test"]),
        "val_test": sorted(signers_by_split["val"] & signers_by_split["test"]),
    }
    record_overlap = {
        "train_val": sorted(ids_by_split["train"] & ids_by_split["val"]),
        "train_test": sorted(ids_by_split["train"] & ids_by_split["test"]),
        "val_test": sorted(ids_by_split["val"] & ids_by_split["test"]),
    }
    recording_overlap = {
        "train_val": sorted((recordings_by_split["train"] & recordings_by_split["val"]) - {""}),
        "train_test": sorted((recordings_by_split["train"] & recordings_by_split["test"]) - {""}),
        "val_test": sorted((recordings_by_split["val"] & recordings_by_split["test"]) - {""}),
    }
    leak_free = (all(counts.values()) and not any(signer_overlap.values())
                 and not any(record_overlap.values()) and not any(recording_overlap.values())
                 and not duplicate_ids and not unverified_signers and not missing_recordings)
    return {
        "counts": counts,
        "signer_overlap": signer_overlap,
        "record_overlap": record_overlap,
        "recording_overlap": recording_overlap,
        "duplicate_record_ids": sorted(duplicate_ids),
        "unverified_signer_count": len(unverified_signers),
        "missing_recording_count": len(missing_recordings),
        "unverified_gloss_count": len(unverified_glosses),
        "leak_free": leak_free,
    }
