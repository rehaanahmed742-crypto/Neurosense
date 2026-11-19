"""Evaluation metrics. Values are computed, never hardcoded."""

from __future__ import annotations

from typing import Any, Sequence


def confusion_matrix(
    y_true: Sequence[int], y_pred: Sequence[int], classes: int
) -> list[list[int]]:
    matrix = [[0 for _ in range(classes)] for _ in range(classes)]
    for actual, predicted in zip(y_true, y_pred):
        matrix[actual][predicted] += 1
    return matrix


def precision_recall_f1(
    matrix: Sequence[Sequence[int]],
) -> tuple[list[float], list[float], list[float]]:
    classes = len(matrix)
    precision: list[float] = []
    recall: list[float] = []
    f1: list[float] = []
    for i in range(classes):
        tp = matrix[i][i]
        fp = sum(matrix[r][i] for r in range(classes) if r != i)
        fn = sum(matrix[i][c] for c in range(classes) if c != i)
        p = tp / (tp + fp) if tp + fp else 0.0
        r = tp / (tp + fn) if tp + fn else 0.0
        f = 2 * p * r / (p + r) if p + r else 0.0
        precision.append(p)
        recall.append(r)
        f1.append(f)
    return precision, recall, f1


def classification_report(
    y_true: Sequence[int], y_pred: Sequence[int], labels: Sequence[str] | None = None
) -> dict[str, Any]:
    if len(y_true) != len(y_pred):
        raise ValueError("y_true and y_pred must have the same length")
    classes = max([*y_true, *y_pred, 0]) + 1
    matrix = confusion_matrix(y_true, y_pred, classes)
    precision, recall, f1 = precision_recall_f1(matrix)
    correct = sum(1 for actual, predicted in zip(y_true, y_pred) if actual == predicted)
    report: dict[str, Any] = {
        "samples": len(y_true),
        "accuracy": correct / len(y_true) if y_true else 0.0,
        "macro_f1": sum(f1) / classes if classes else 0.0,
        "precision": precision,
        "recall": recall,
        "f1": f1,
        "confusion_matrix": matrix,
    }
    if labels:
        report["labels"] = list(labels)
    return report
