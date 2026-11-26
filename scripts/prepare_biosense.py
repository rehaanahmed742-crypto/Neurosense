"""Prepare the ESC-50 animal subset as documented JSONL for BioSense.

Reads the official ZIP directly; no intermediate extraction to disk.

Usage:
  PYTHONPATH=engines/python python3 scripts/prepare_biosense.py --archive /path/ESC-50-master.zip
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_bio.features import write_esc50_jsonl  # noqa: E402

CATEGORIES = (
    "dog", "rooster", "pig", "cow", "frog", "cat", "hen", "insects", "sheep", "crow",
)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", required=True, type=Path)
    parser.add_argument("--output", default=str(ROOT / "datasets/processed/biosense_esc50.jsonl"))
    args = parser.parse_args()
    stats = write_esc50_jsonl(args.archive, args.output, CATEGORIES)
    print(json.dumps(stats, indent=2))
    return 0 if stats["written"] > 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
