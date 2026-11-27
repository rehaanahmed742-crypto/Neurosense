"""Step 15 experimental feature & class-balance helpers for BioSense.

These helpers are isolated from the committed 43.37% ESC-50 MFCC baseline so
future feature and weighting experiments remain reproducible without modifying
the production baseline pipeline or manifests.
"""

from __future__ import annotations

import math
from collections import Counter
from typing import Iterable

import numpy as np

from .features import _mel_filterbank


def extract_log_mel_statistics(
    samples: Iterable[float] | np.ndarray,
    sample_rate: int,
    n_mels: int = 40,
) -> list[float]:
    """Return 3 * n_mels log-mel statistics: mean, std, and mean abs delta energy.

    Args:
        samples: 1D mono audio samples (normalized floats or 16-bit integer PCM).
        sample_rate: Sampling rate in Hz.
        n_mels: Number of mel filterbank bands.

    Returns:
        A list of ``3 * n_mels`` finite floats concatenating per-band mean,
        standard deviation, and mean absolute first-order frame delta of
        log-mel energies.
    """
    if sample_rate <= 0:
        raise ValueError("sample_rate must be positive")
    if n_mels < 1:
        raise ValueError("n_mels must be at least 1")

    raw = np.asarray(samples)
    if raw.ndim != 1:
        raise ValueError("samples must be a 1D mono signal")
    if np.issubdtype(raw.dtype, np.integer):
        signal = raw.astype(np.float64) / 32768.0
    else:
        signal = raw.astype(np.float64)

    frame_size = int(sample_rate * 0.025)
    hop = max(1, int(sample_rate * 0.010))
    if frame_size < 2 or signal.size <= frame_size:
        raise ValueError("audio is too short for log-mel framing")

    n_fft = 1 << (frame_size - 1).bit_length()
    bank = _mel_filterbank(sample_rate, n_fft, n_mels)
    window = np.hamming(frame_size)

    energies: list[np.ndarray] = []
    for start in range(0, signal.size - frame_size, hop):
        frame = signal[start : start + frame_size] * window
        spectrum = np.abs(np.fft.rfft(frame, n=n_fft)) ** 2
        energies.append(np.log(np.maximum(spectrum @ bank.T, 1e-10)))

    log_mel = np.asarray(energies, dtype=np.float64)
    if log_mel.shape[0] < 2:
        raise ValueError("not enough frames for log-mel statistics")

    mean_energy = log_mel.mean(axis=0)
    std_energy = log_mel.std(axis=0)
    delta_energy = np.mean(np.abs(np.diff(log_mel, axis=0)), axis=0)
    combined = np.concatenate([mean_energy, std_energy, delta_energy])
    result = [float(value) for value in combined]
    if len(result) != 3 * n_mels or not all(math.isfinite(value) for value in result):
        raise ValueError("invalid log-mel feature vector")
    return result


def compute_inverse_freq_class_weights(labels: Iterable[str]) -> dict[str, float]:
    """Compute balanced inverse-frequency class weights ``N / (K * count_c)``."""
    counts = Counter(labels)
    if not counts:
        raise ValueError("labels must not be empty")
    total = sum(counts.values())
    num_classes = len(counts)
    return {
        label: float(total / (num_classes * counts[label]))
        for label in sorted(counts)
    }
