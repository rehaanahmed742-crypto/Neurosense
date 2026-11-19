"""Convert HaGRIDv2 landmark annotations into the documented JSONL format.

Reads JSON members directly from the official ZIP archive — the archive is
never extracted to disk. Only the official `train` annotations are used; the
published validation/test annotations are deliberately ignored so our own
signer-grouped split remains uncontaminated.
"""

from __future__ import annotations

import json
import math
import zipfile
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterable


@dataclass
class PreparationStats:
    entries_seen: int = 0
    valid: int = 0
    written: int = 0
    excluded: dict[str, int] = field(default_factory=dict)
    per_class_counts: dict[str, int] = field(default_factory=dict)
    signers: set[str] = field(default_factory=set)
    split_files_read: int = 0

    def exclude(self, reason: str) -> None:
        self.excluded[reason] = self.excluded.get(reason, 0) + 1

    def as_dict(self) -> dict:
        return {
            "entries_seen": self.entries_seen,
            "valid": self.valid,
            "written": self.written,
            "excluded": dict(sorted(self.excluded.items())),
            "per_class_counts": dict(sorted(self.per_class_counts.items())),
            "signers": len(self.signers),
            "split_files_read": self.split_files_read,
        }


def _flatten(points: list, points_per_hand: int) -> list[float] | str:
    """Return 2*N finite floats, or an exclusion reason string."""
    if not isinstance(points, list):
        return "malformed_landmarks"
    if len(points) == 0:
        return "empty_landmarks"
    if len(points) != points_per_hand:
        return "bad_landmark_count"
    features: list[float] = []
    for point in points:
        if not isinstance(point, (list, tuple)) or len(point) < 2:
            return "malformed_landmarks"
        try:
            x, y = float(point[0]), float(point[1])
        except (TypeError, ValueError):
            return "malformed_landmarks"
        if not (math.isfinite(x) and math.isfinite(y)):
            return "non_finite"
        features.extend((x, y))
    return features


def prepare_hagrid_jsonl(
    zip_path: str | Path,
    output_path: str | Path,
    classes: Iterable[str],
    two_handed_classes: frozenset[str] = frozenset(),
    split: str = "train",
    max_per_class: int | None = None,
    max_per_signer_per_class: int | None = None,
    points_per_hand: int = 21,
) -> PreparationStats:
    """Stream selected single-hand classes from the ZIP into a JSONL file."""
    stats = PreparationStats()
    wanted = sorted(set(classes))
    per_class: dict[str, int] = defaultdict(int)
    per_signer_class: dict[tuple[str, str], int] = defaultdict(int)
    destination = Path(output_path)
    destination.parent.mkdir(parents=True, exist_ok=True)

    with zipfile.ZipFile(zip_path) as archive, destination.open("w", encoding="utf-8") as out:
        for label in wanted:
            if label in two_handed_classes:
                stats.exclude("two_handed_class")
                continue
            member = f"annotations/{split}/{label}.json"
            if member not in archive.namelist():
                stats.exclude("missing_annotation_file")
                continue
            stats.split_files_read += 1
            data = json.loads(archive.read(member))
            for _image_id, item in sorted(data.items()):
                stats.entries_seen += 1
                if not isinstance(item, dict):
                    stats.exclude("malformed_entry")
                    continue
                labels = item.get("labels")
                hands = item.get("hand_landmarks")
                if not isinstance(labels, list) or not isinstance(hands, list):
                    stats.exclude("malformed_entry")
                    continue
                if len(hands) == 0:
                    stats.exclude("empty_landmarks")
                    continue
                matches = [index for index, value in enumerate(labels) if value == label]
                if not matches:
                    stats.exclude("no_matching_hand")
                    continue
                if len(matches) != 1:
                    stats.exclude("ambiguous_hand")
                    continue
                if matches[0] >= len(hands):
                    stats.exclude("malformed_entry")
                    continue
                features = _flatten(hands[matches[0]], points_per_hand)
                if isinstance(features, str):
                    stats.exclude(features)
                    continue
                signer = str(item.get("user_id") or "").strip()
                if not signer:
                    stats.exclude("missing_signer")
                    continue
                if max_per_signer_per_class is not None and per_signer_class[(signer, label)] >= max_per_signer_per_class:
                    stats.exclude("signer_cap")
                    continue
                if max_per_class is not None and per_class[label] >= max_per_class:
                    stats.exclude("class_cap")
                    continue
                out.write(
                    json.dumps(
                        {"signer_id": signer, "label": label, "landmarks": features},
                        separators=(",", ":"),
                    )
                    + "\n"
                )
                stats.valid += 1
                stats.written += 1
                stats.per_class_counts[label] = stats.per_class_counts.get(label, 0) + 1
                per_class[label] += 1
                per_signer_class[(signer, label)] += 1
                stats.signers.add(signer)
    return stats
