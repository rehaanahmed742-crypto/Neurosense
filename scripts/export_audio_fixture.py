"""Export a synthetic WAV + expected features for Dart/Python parity tests.

Synthetic test data only — not research data.
"""

from __future__ import annotations

import json
import math
import struct
import sys
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engines" / "python"))

from neurosense_bio.features import wav_bytes_to_features  # noqa: E402

FIXTURES = ROOT / "apps" / "flutter_app" / "test" / "fixtures"


def main() -> None:
    FIXTURES.mkdir(parents=True, exist_ok=True)
    rate = 8000
    buffer = __import__("io").BytesIO()
    with wave.open(buffer, "wb") as stream:
        stream.setnchannels(1)
        stream.setsampwidth(2)
        stream.setframerate(rate)
        frames = bytearray()
        for i in range(int(0.4 * rate)):
            value = int(12000 * math.sin(2 * math.pi * 440 * i / rate))
            frames.extend(struct.pack("<h", value))
        stream.writeframes(bytes(frames))
    data = buffer.getvalue()
    (FIXTURES / "test_audio.wav").write_bytes(data)
    features = wav_bytes_to_features(data)
    (FIXTURES / "audio_features.json").write_text(
        json.dumps({"features": features}, indent=2) + "\n", encoding="utf-8"
    )
    print(f"wrote {len(features)} expected features")


if __name__ == "__main__":
    main()
