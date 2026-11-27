"""TDD: ESC-50 WAV → feature vector conversion for BioSense.

These tests use synthetic WAV bytes, not research data.
"""

from __future__ import annotations

import io
import math
import struct
import sys
import tempfile
import unittest
import wave
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "engines" / "python"))

import numpy as np

from neurosense_bio.experiments import (  # noqa: E402
    compute_inverse_freq_class_weights,
    extract_log_mel_statistics,
)
from neurosense_bio.features import (  # noqa: E402
    wav_bytes_to_features,
    write_esc50_jsonl,
)


def sine_wav(seconds: float = 0.4, rate: int = 8000, channels: int = 1) -> bytes:
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as wav:
        wav.setnchannels(channels)
        wav.setsampwidth(2)
        wav.setframerate(rate)
        frames = bytearray()
        for i in range(int(seconds * rate)):
            value = int(12000 * math.sin(2 * math.pi * 440 * i / rate))
            frames.extend(struct.pack("<h", value) * channels)
        wav.writeframes(bytes(frames))
    return buffer.getvalue()


class FeatureTest(unittest.TestCase):
    def test_feature_vector_has_26_finite_values(self) -> None:
        features = wav_bytes_to_features(sine_wav())
        self.assertEqual(len(features), 26)
        self.assertTrue(all(math.isfinite(value) for value in features))

    def test_rejects_stereo_audio(self) -> None:
        with self.assertRaises(ValueError):
            wav_bytes_to_features(sine_wav(channels=2))

    def test_different_signals_produce_different_features(self) -> None:
        a = wav_bytes_to_features(sine_wav())
        b = wav_bytes_to_features(sine_wav(seconds=0.45))
        self.assertNotEqual(a, b)


class JsonlTest(unittest.TestCase):
    def test_writes_grouped_rows_from_zip(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            archive = root / "esc.zip"
            with zipfile.ZipFile(archive, "w") as zipped:
                zipped.writestr(
                    "ESC-50-master/meta/esc50.csv",
                    "filename,fold,target,category,esc10,src_file,take\n"
                    "1-100-A-0.wav,1,0,dog,True,100,A\n"
                    "2-200-B-1.wav,2,1,cat,False,200,B\n"
                    "3-100-C-0.wav,3,0,dog,False,100,C\n",
                )
                zipped.writestr("ESC-50-master/audio/1-100-A-0.wav", sine_wav())
                zipped.writestr("ESC-50-master/audio/2-200-B-1.wav", sine_wav(seconds=0.5))
                zipped.writestr("ESC-50-master/audio/3-100-C-0.wav", sine_wav(seconds=0.35))
            output = root / "out.jsonl"
            stats = write_esc50_jsonl(
                archive,
                output,
                categories=("dog", "cat"),
            )
            lines = output.read_text().splitlines()
            self.assertEqual(len(lines), 3)
            import json

            rows = [json.loads(line) for line in lines]
            self.assertEqual(set(rows[0]), {"signer_id", "label", "landmarks"})
            self.assertEqual({row["signer_id"] for row in rows}, {"100", "200"})
            self.assertEqual(len(rows[0]["landmarks"]), 26)
            self.assertEqual(stats["written"], 3)


if __name__ == "__main__":
    unittest.main()
