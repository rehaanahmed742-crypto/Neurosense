"""WAV → fixed-length MFCC features, and ESC-50 → JSONL conversion.

Only the Python standard library and numpy are used. `src_file` from ESC-50
becomes `signer_id` so that fragments from the same source recording cannot
cross a training/evaluation split.
"""

from __future__ import annotations

import csv
import io
import json
import math
import wave
import zipfile
from pathlib import Path
from typing import Iterable

import numpy as np


def _hz_to_mel(hz: float) -> float:
    return 2595.0 * math.log10(1.0 + hz / 700.0)


def _mel_to_hz(mel: float) -> float:
    return 700.0 * (10 ** (mel / 2595.0) - 1.0)


def _mel_filterbank(rate: int, n_fft: int, n_mels: int) -> np.ndarray:
    n_freqs = 1 + n_fft // 2
    points = np.linspace(0.0, _hz_to_mel(rate / 2.0), n_mels + 2)
    bins = [int(math.floor(_mel_to_hz(float(m)) * n_fft / rate)) for m in points]
    bank = np.zeros((n_mels, n_freqs), dtype=np.float64)
    for m in range(n_mels):
        # Low sample rates can collapse several mel bands onto one FFT bin;
        # clamp to adjacent bins so the filterbank stays well-formed.
        left = min(bins[m], n_freqs - 2)
        center = min(max(bins[m + 1], left + 1), n_freqs - 1)
        right = min(max(bins[m + 2], center + 1), n_freqs)
        for k in range(max(0, left), min(n_freqs, center)):
            bank[m, k] = (k - left) / (center - left)
        for k in range(max(0, center), min(n_freqs, right)):
            bank[m, k] = (right - k) / (right - center)
    return bank


def wav_bytes_to_features(data: bytes, n_mels: int = 40, n_mfcc: int = 14) -> list[float]:
    """Return 26 features: mean and standard deviation of 13 MFCC coefficients."""
    with wave.open(io.BytesIO(data), "rb") as wav:
        if wav.getnchannels() != 1:
            raise ValueError("only mono WAV files are supported")
        if wav.getsampwidth() != 2:
            raise ValueError("only 16-bit WAV files are supported")
        rate = wav.getframerate()
        samples = np.frombuffer(wav.readframes(wav.getnframes()), dtype="<i2").astype(np.float64)
    if samples.size < 256:
        raise ValueError("audio is too short")

    samples /= 32768.0
    frame_size = int(rate * 0.025)
    hop = max(1, int(rate * 0.010))
    if samples.size <= frame_size:
        raise ValueError("audio is too short for MFCC framing")
    # Power-of-two FFT length so a plain Dart radix-2 FFT can match exactly.
    n_fft = 1 << (frame_size - 1).bit_length()

    bank = _mel_filterbank(rate, n_fft, n_mels)
    window = np.hamming(frame_size)
    dct = np.array(
        [[math.cos(math.pi * j * (i + 0.5) / n_mels) for j in range(n_mels)] for i in range(n_mfcc)],
        dtype=np.float64,
    )

    cepstra: list[np.ndarray] = []
    for start in range(0, samples.size - frame_size, hop):
        frame = samples[start : start + frame_size] * window
        spectrum = np.abs(np.fft.rfft(frame, n=n_fft)) ** 2
        energy = np.log(np.maximum(spectrum @ bank.T, 1e-10))
        cepstra.append(dct @ energy)
    matrix = np.asarray(cepstra)
    if matrix.shape[0] < 2:
        raise ValueError("not enough frames for statistics")
    coefficients = matrix[:, 1 : 1 + 13]
    features = np.concatenate([coefficients.mean(axis=0), coefficients.std(axis=0)])
    result = [float(value) for value in features]
    if len(result) != 26 or not all(math.isfinite(value) for value in result):
        raise ValueError("invalid feature vector")
    return result


def write_esc50_jsonl(
    archive: str | Path,
    output: str | Path,
    categories: Iterable[str] = (
        "dog", "rooster", "pig", "cow", "frog", "cat", "hen", "insects", "sheep", "crow",
    ),
) -> dict[str, int]:
    """Stream selected ESC-50 clips from the official ZIP into our JSONL format."""
    wanted = set(categories)
    stats = {"entries": 0, "written": 0, "skipped": 0}
    with zipfile.ZipFile(archive) as zipped, Path(output).open("w", encoding="utf-8") as out:
        meta_names = [name for name in zipped.namelist() if name.endswith("meta/esc50.csv")]
        if not meta_names:
            raise ValueError("ESC-50 metadata CSV not found in archive")
        rows = list(csv.DictReader(io.StringIO(zipped.read(meta_names[0]).decode("utf-8"))))
        for row in rows:
            stats["entries"] += 1
            if row["category"] not in wanted:
                continue
            audio_name = f"ESC-50-master/audio/{row['filename']}"
            try:
                features = wav_bytes_to_features(zipped.read(audio_name))
            except KeyError:
                stats["skipped"] += 1
                continue
            out.write(
                json.dumps(
                    {
                        "signer_id": row["src_file"],
                        "label": row["category"],
                        "landmarks": features,
                    },
                    separators=(",", ":"),
                )
                + "\n"
            )
            stats["written"] += 1
    return stats
