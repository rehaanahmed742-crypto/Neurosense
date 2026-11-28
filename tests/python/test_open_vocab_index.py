"""Hermetic unit tests for MobileCLIP-S2 open-vocabulary index builder & schema."""

from __future__ import annotations

import base64
import json
import struct
import sys
import unittest
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

from build_open_vocab_index import (  # noqa: E402
    CONTEXT_LENGTH,
    EMBEDDING_DIM,
    END_OF_TEXT,
    INPUT_IMAGE_SIZE,
    PROMPT_TEMPLATES,
    START_OF_TEXT,
    ClipBpeTokenizer,
    build_curated_labels,
    build_vocab_embeddings,
    bytes_to_unicode,
    decode_float16_b64,
    encode_float16_b64,
    l2_normalize,
)

VOCAB_INDEX_PATH = (
    ROOT / "apps" / "flutter_app" / "assets" / "models" / "mindpicture_vocab_index_v1.json"
)


def _make_synthetic_tokenizer() -> ClipBpeTokenizer:
    byte_enc = bytes_to_unicode()
    vocab: dict[str, int] = {}
    idx = 0
    for b in range(256):
        vocab[byte_enc[b]] = idx
        idx += 1
    for b in range(256):
        vocab[byte_enc[b] + "</w>"] = idx
        idx += 1
    merges = ["k e", "ke y", "key s</w>", "o f</w>"]
    vocab["ke"] = idx
    vocab["key"] = idx + 1
    vocab["keys</w>"] = idx + 2
    vocab["of</w>"] = idx + 3
    vocab[START_OF_TEXT] = 49406
    vocab[END_OF_TEXT] = 49407
    return ClipBpeTokenizer(vocab=vocab, merges=merges)


class OpenVocabIndexTest(unittest.TestCase):
    def test_clip_bpe_tokenizer_framing_and_padding(self) -> None:
        tok = _make_synthetic_tokenizer()
        tokens = tok.tokenize("a photo of keys", context_length=CONTEXT_LENGTH)
        self.assertEqual(tokens.shape, (CONTEXT_LENGTH,))
        self.assertEqual(tokens.dtype, np.int64)
        self.assertEqual(int(tokens[0]), 49406)

        eot_positions = np.where(tokens == 49407)[0]
        self.assertEqual(len(eot_positions), 1)
        eot_idx = int(eot_positions[0])
        self.assertGreater(eot_idx, 1)
        self.assertTrue(np.all(tokens[eot_idx + 1 :] == 0))
        self.assertIn(tok.encoder["keys</w>"], tokens.tolist())
        self.assertIn(tok.encoder["of</w>"], tokens.tolist())

        # Truncation keeps SOT first and EOT last within short context_length.
        short = tok.tokenize("a photo of keys and wallet", context_length=6)
        self.assertEqual(short.shape, (6,))
        self.assertEqual(int(short[0]), 49406)
        self.assertEqual(int(short[-1]), 49407)

    def test_l2_norm_and_little_endian_float16_roundtrip(self) -> None:
        rng = np.random.default_rng(42)
        raw = rng.normal(0.0, 2.5, size=(10, EMBEDDING_DIM)).astype(np.float32)
        unit = l2_normalize(raw)
        norms = np.linalg.norm(unit, axis=1)
        np.testing.assert_allclose(norms, np.ones(10, dtype=np.float32), atol=1e-5)

        b64 = encode_float16_b64(unit)
        raw_bytes = base64.b64decode(b64)
        self.assertEqual(len(raw_bytes), 10 * EMBEDDING_DIM * 2)

        # Verify exact little-endian IEEE-754 half-precision layout expected by Dart.
        first_bits_le = raw_bytes[0] | (raw_bytes[1] << 8)
        expected_bits = struct.unpack("<H", np.asarray(unit[0, 0], dtype="<f2").tobytes())[0]
        self.assertEqual(first_bits_le, expected_bits)

        decoded = decode_float16_b64(b64, 10, EMBEDDING_DIM)
        self.assertEqual(decoded.shape, (10, EMBEDDING_DIM))
        np.testing.assert_allclose(decoded, unit, atol=2e-3)

    def test_curated_catalog_uniqueness_and_required_labels(self) -> None:
        labels, categories = build_curated_labels()
        self.assertEqual(len(labels), len(categories))
        self.assertGreaterEqual(len(labels), 900)
        lowered = [lbl.lower() for lbl in labels]
        self.assertEqual(len(lowered), len(set(lowered)))

        for required in (
            "keys",
            "goggles",
            "eyeglasses",
            "wallet",
            "smartphone",
            "water bottle",
            "door",
            "white cane",
            "medicine bottle",
            "chair",
        ):
            self.assertIn(required, lowered)

    def test_template_ensemble_normalization(self) -> None:
        tok = _make_synthetic_tokenizer()

        def _fake_encoder(token_row: np.ndarray) -> np.ndarray:
            seed = int(np.sum(token_row * np.arange(1, len(token_row) + 1)))
            rng = np.random.default_rng(seed)
            return rng.normal(0.0, 5.0, size=(EMBEDDING_DIM,)).astype(np.float32)

        embs = build_vocab_embeddings(
            labels=("keys", "goggles"),
            tokenizer=tok,
            text_encoder=_fake_encoder,
            templates=PROMPT_TEMPLATES,
            progress_every=0,
        )
        self.assertEqual(embs.shape, (2, EMBEDDING_DIM))
        np.testing.assert_allclose(np.linalg.norm(embs, axis=1), np.ones(2), atol=1e-5)

    def test_generated_vocab_index_schema_integrity(self) -> None:
        self.assertTrue(
            VOCAB_INDEX_PATH.is_file(),
            f"Expected generated index at {VOCAB_INDEX_PATH}",
        )
        data = json.loads(VOCAB_INDEX_PATH.read_text(encoding="utf-8"))
        self.assertEqual(data["format_version"], 1)
        self.assertEqual(data["schema"], "mindpicture-open-vocab-v1")
        self.assertEqual(data["model"], "mobileclip-s2")
        self.assertEqual(data["embedding_dim"], EMBEDDING_DIM)
        self.assertEqual(data["input_size"], INPUT_IMAGE_SIZE)
        self.assertEqual(data["input_layout"], "NCHW")
        self.assertEqual(data["input_range"], [0.0, 1.0])
        self.assertEqual(data["dtype"], "float16")
        self.assertEqual(data["endianness"], "little")
        self.assertEqual(data["prompt_templates"], list(PROMPT_TEMPLATES))

        count = data["vocab_count"]
        labels = data["labels"]
        categories = data["categories"]
        self.assertGreaterEqual(count, 900)
        self.assertEqual(len(labels), count)
        self.assertEqual(len(categories), count)
        self.assertEqual(len({lbl.lower() for lbl in labels}), count)
        for required in ("keys", "goggles", "eyeglasses", "wallet"):
            self.assertIn(required, [lbl.lower() for lbl in labels])

        decoded = decode_float16_b64(data["embeddings_f16_b64"], count, EMBEDDING_DIM)
        self.assertEqual(decoded.shape, (count, EMBEDDING_DIM))
        self.assertTrue(np.all(np.isfinite(decoded)))
        norms = np.linalg.norm(decoded, axis=1)
        np.testing.assert_allclose(norms, np.ones(count, dtype=np.float32), atol=5e-3)


if __name__ == "__main__":
    unittest.main()
