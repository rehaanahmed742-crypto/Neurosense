"""Reproducible evaluation runner for continuous ISL recognition & translation."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_isl.continuous_pipeline import (  # noqa: E402
    compute_bleu,
    compute_chrf,
    evaluate_semantic_preservation,
    wer_breakdown,
)


def evaluate_predictions_jsonl(path: Path) -> dict[str, object]:
    if not path.is_file():
        raise FileNotFoundError(f"Predictions file not found: {path}")

    ref_sentences: list[str] = []
    hyp_sentences: list[str] = []
    total_edits = 0
    total_ref_tokens = 0
    total_sub = total_del = total_ins = 0

    with path.open("r", encoding="utf-8") as fh:
        for raw in fh:
            stripped = raw.strip()
            if not stripped:
                continue
            row = json.loads(stripped)
            ref_sentences.append(str(row["reference_english"]))
            hyp_sentences.append(str(row["hypothesis_english"]))
            wb = wer_breakdown(row.get("reference_glosses", []), row.get("hypothesis_glosses", []))
            total_edits += wb.substitutions + wb.deletions + wb.insertions
            total_ref_tokens += wb.reference_length
            total_sub += wb.substitutions
            total_del += wb.deletions
            total_ins += wb.insertions

    if not ref_sentences:
        raise ValueError("No evaluation rows found")

    return {
        "samples": len(ref_sentences),
        "gloss_wer": (total_edits / total_ref_tokens) if total_ref_tokens else 0.0,
        "substitutions": total_sub,
        "deletions": total_del,
        "insertions": total_ins,
        "bleu4": compute_bleu(ref_sentences, hyp_sentences),
        "chrf": compute_chrf(ref_sentences, hyp_sentences),
        "semantic_preservation": evaluate_semantic_preservation(ref_sentences, hyp_sentences),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Evaluate continuous ISL predictions JSONL.")
    parser.add_argument("--predictions", type=Path, required=True)
    args = parser.parse_args()
    if not args.predictions.is_file():
        print(f"[no_predictions] File not found: {args.predictions}", file=sys.stderr)
        return 2
    print(json.dumps(evaluate_predictions_jsonl(args.predictions), indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
