"""Minimal matrix operations used by the reference neural network.

Plain nested lists are used on purpose: they make the maths easy to mirror in
C++ and JavaScript and keep the engine dependency-free.
"""

from __future__ import annotations

from typing import Callable, Sequence

Matrix = list[list[float]]


def zeros(rows: int, cols: int) -> Matrix:
    return [[0.0 for _ in range(cols)] for _ in range(rows)]


def shape(matrix: Sequence[Sequence[float]]) -> tuple[int, int]:
    if not matrix:
        return 0, 0
    return len(matrix), len(matrix[0])


def matmul(a: Sequence[Sequence[float]], b: Sequence[Sequence[float]]) -> Matrix:
    a_rows, a_cols = shape(a)
    b_rows, b_cols = shape(b)
    if a_cols != b_rows:
        raise ValueError(f"matmul shape mismatch: {a_cols} != {b_rows}")
    result = zeros(a_rows, b_cols)
    for i in range(a_rows):
        ai = a[i]
        ri = result[i]
        for k in range(a_cols):
            aik = ai[k]
            bk = b[k]
            for j in range(b_cols):
                ri[j] += aik * bk[j]
    return result


def transpose(a: Sequence[Sequence[float]]) -> Matrix:
    rows, cols = shape(a)
    return [[a[i][j] for i in range(rows)] for j in range(cols)]


def add(a: Sequence[Sequence[float]], b: Sequence[Sequence[float]]) -> Matrix:
    rows, cols = shape(a)
    if shape(b) != (rows, cols):
        raise ValueError("add shape mismatch")
    return [[a[i][j] + b[i][j] for j in range(cols)] for i in range(rows)]


def subtract(a: Sequence[Sequence[float]], b: Sequence[Sequence[float]]) -> Matrix:
    rows, cols = shape(a)
    if shape(b) != (rows, cols):
        raise ValueError("subtract shape mismatch")
    return [[a[i][j] - b[i][j] for j in range(cols)] for i in range(rows)]


def elementwise_mul(
    a: Sequence[Sequence[float]], b: Sequence[Sequence[float]]
) -> Matrix:
    rows, cols = shape(a)
    if shape(b) != (rows, cols):
        raise ValueError("elementwise_mul shape mismatch")
    return [[a[i][j] * b[i][j] for j in range(cols)] for i in range(rows)]


def map_matrix(fn: Callable[[float], float], m: Sequence[Sequence[float]]) -> Matrix:
    return [[fn(value) for value in row] for row in m]


def column_sum(m: Sequence[Sequence[float]]) -> list[float]:
    if not m:
        return []
    return [sum(row[j] for row in m) for j in range(len(m[0]))]


def add_bias_row(biases: Sequence[float], rows: int) -> Matrix:
    return [list(biases) for _ in range(rows)]
