"""Save and load the shared versioned JSON model format."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from .model import Sequential


def to_json(model: Sequential, path: str | Path, indent: int = 2) -> None:
    destination = Path(path)
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(json.dumps(model.to_dict(), indent=indent) + "\n", encoding="utf-8")


def from_json(path: str | Path) -> Sequential:
    data: dict[str, Any] = json.loads(Path(path).read_text(encoding="utf-8"))
    return Sequential.from_dict(data)


def to_dict(model: Sequential) -> dict[str, Any]:
    return model.to_dict()


def from_dict(data: dict[str, Any]) -> Sequential:
    return Sequential.from_dict(data)
