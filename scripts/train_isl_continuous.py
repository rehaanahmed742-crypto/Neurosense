"""Reproducible continuous ISL training entrypoint (dataset-gated).

Validates an approved paired continuous ISL-English JSONL dataset (such as
ISLTranslate, iSign, or ISL-CSLTR preprocessed into `isl-multimodal-holistic-v1`
records) and checks signer-independent splits before training.

Exits cleanly with `[no_dataset]` when no approved dataset file is present;
never generates fake weights or hardcoded demonstration translations.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_isl.continuous_pipeline import (  # noqa: E402
    load_continuous_jsonl,
    verify_signer_independent_splits,
)

DEFAULT_DATASET = ROOT / "datasets" / "processed" / "isl_continuous_sentences.jsonl"


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate & prepare continuous ISL training.")
    parser.add_argument("--dataset", type=Path, default=DEFAULT_DATASET)
    args = parser.parse_args()

    if not args.dataset.is_file():
        print(
            f"[no_dataset] Continuous ISL dataset missing at {args.dataset}. "
            "Approve and download ISLTranslate / iSign / ISL-CSLTR first; "
            "no fake weights generated.",
            file=sys.stderr,
        )
        return 2

    records = load_continuous_jsonl(args.dataset)
    split_report = verify_signer_independent_splits(records)
    if not split_report["leak_free"]:
        print(
            f"[split_leakage] Signer/record overlap detected: {split_report}",
            file=sys.stderr,
        )
        return 3

    print(
        f"[validated] {len(records)} continuous ISL records "
        f"(train={split_report['counts']['train']}, "
        f"val={split_report['counts']['val']}, "
        f"test={split_report['counts']['test']}). "
        "Ready for PyTorch/TFLite CTC+Seq2Seq training once DL runtime is approved."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
