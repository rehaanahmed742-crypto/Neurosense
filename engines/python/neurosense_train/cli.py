"""Command-line entry point: python -m neurosense_train.cli run --config FILE"""

from __future__ import annotations

import argparse
from pathlib import Path

from .config import load_config
from .dataset import DatasetValidationError, load_dataset
from .pipeline import run_experiment


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="NeuroSense X training pipeline")
    subparsers = parser.add_subparsers(dest="command", required=True)

    run_parser = subparsers.add_parser("run", help="run a reproducible experiment")
    run_parser.add_argument("--config", required=True, type=Path)
    run_parser.add_argument("--root", default=".", type=Path)

    validate_parser = subparsers.add_parser("validate", help="validate a dataset only")
    validate_parser.add_argument("--config", required=True, type=Path)

    args = parser.parse_args(argv)

    if args.command == "validate":
        config = load_config(args.config)
        try:
            samples = load_dataset(config.dataset)
        except DatasetValidationError as error:
            print(f"INVALID: {error}")
            return 1
        signers = len({sample.signer_id for sample in samples})
        print(f"VALID: {len(samples)} samples, {signers} signers, source: {config.dataset['source']}")
        return 0

    result = run_experiment(load_config(args.config), args.root)
    print(f"[{result.status}] {result.message}")
    if result.model_path:
        print(f"model:  {result.model_path}")
    if result.report_path:
        print(f"report: {result.report_path}")
    return 0 if result.status == "ok" else 1


if __name__ == "__main__":
    raise SystemExit(main())
