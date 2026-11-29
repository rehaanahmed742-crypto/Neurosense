"""Open-vocabulary Gemini pipeline: strict parsing and draft gating, no network."""

import base64
import json
import os
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend" / "fastapi"))
os.environ.setdefault("DATABASE_URL", "sqlite:///:memory:")

from app.gemini_integration.provider import (  # noqa: E402
    GeminiVisionProvider,
    ProviderResult,
    VisionServiceError,
)
from app.gemini_integration.prompts import PROMPT_VERSION  # noqa: E402
from app.gemini_integration.service import OpenVocabIslService  # noqa: E402


def payload(is_signing=True, english="Where is the station?", confidence=0.92, glosses=None):
    return {
        "is_signing": is_signing,
        "glosses": glosses if glosses is not None else ["STATION", "WHERE"],
        "english": english,
        "confidence": confidence,
    }


def frame(index=0, data=b"fake-jpeg"):
    return {
        "data": base64.b64encode(data).decode("ascii"),
        "mime": "image/jpeg",
        "timestamp_ms": index * 200,
    }


class FakeProvider:
    def __init__(self, result):
        self.result = result

    async def translate(self, images, context_lines=None):
        return ProviderResult(
            payload=self.result,
            model="gemini-3.1-flash-lite",
            prompt_version=PROMPT_VERSION,
            latency_ms=1,
            usage={"input_tokens": 1, "output_tokens": 1},
        )


class FakeResponse:
    def __init__(self, text, status_code=200):
        self._text = text
        self.status_code = status_code

    def json(self):
        return {"candidates": [{"content": {"parts": [{"text": self._text}]}}]}


class FakePoster:
    def __init__(self, text):
        self.text = text

    async def post(self, url, **kwargs):
        return FakeResponse(self.text)


class GeminiProviderTests(unittest.IsolatedAsyncioTestCase):
    def test_build_body_uses_inline_images_and_strict_schema(self):
        provider = GeminiVisionProvider(api_key="fake-test-key")
        body = provider.build_body([(b"abc", "image/jpeg")], ["Hello."])
        self.assertEqual(
            body["generationConfig"]["responseMimeType"], "application/json"
        )
        self.assertEqual(
            set(body["generationConfig"]["responseSchema"]["required"]),
            {"is_signing", "glosses", "english", "confidence"},
        )
        self.assertEqual(body["contents"][0]["parts"][1]["inline_data"]["mime_type"], "image/jpeg")
        self.assertIn("Hello.", body["contents"][0]["parts"][0]["text"])

    def test_valid_shape_rejects_bad_payloads(self):
        good = payload()
        self.assertTrue(GeminiVisionProvider._valid_shape(good))
        for change in (
            {"extra": 1},
            {"confidence": 1.5},
            {"is_signing": 1},
            {"glosses": [123]},
            {"english": "x" * 501},
        ):
            with self.subTest(change=change):
                payload_copy = {**good, **change}
                if "extra" in change:
                    payload_copy = {**good, "extra": 1}
                self.assertFalse(GeminiVisionProvider._valid_shape(payload_copy))

    async def test_provider_parses_json_and_abstains_without_evidence(self):
        provider = GeminiVisionProvider(
            api_key="fake-test-key", client=FakePoster(json.dumps(payload(is_signing=False, english="Hallucinated")))
        )
        result = await provider.translate([(b"fake-jpeg", "image/jpeg")])
        self.assertEqual(result.payload["english"], "")
        self.assertEqual(result.payload["confidence"], 0.0)

    async def test_missing_credentials_is_a_typed_error(self):
        provider = GeminiVisionProvider(api_key="")
        with self.assertRaises(VisionServiceError) as caught:
            await provider.translate([(b"fake-jpeg", "image/jpeg")])
        self.assertEqual(caught.exception.code, "missing_credentials")


class DraftGateTests(unittest.IsolatedAsyncioTestCase):
    async def _translate(self, model_payload, previous=None):
        service = OpenVocabIslService(provider=FakeProvider(model_payload))
        return await service.translate([frame(0), frame(1)], previous or [])

    async def test_confident_signing_is_accepted(self):
        result = await self._translate(payload())
        self.assertTrue(result["accepted"])
        self.assertEqual(result["status"], "draft")
        self.assertEqual(result["english"], "Where is the station?")

    async def test_low_confidence_is_held_as_uncertain(self):
        result = await self._translate(payload(confidence=0.42))
        self.assertFalse(result["accepted"])
        self.assertEqual(result["status"], "uncertain")
        self.assertEqual(result["english"], "")

    async def test_no_signing_is_idle_and_never_emits_draft(self):
        result = await self._translate(payload(is_signing=False))
        self.assertEqual(result["status"], "idle")
        self.assertEqual(result["english"], "")
        self.assertEqual(result["confidence"], 0.0)

    async def test_overlapping_window_is_deduplicated(self):
        result = await self._translate(payload(), ["where is the station"])
        self.assertFalse(result["accepted"])
        self.assertEqual(result["reason"], "duplicate_window")

    async def test_invalid_timestamps_are_rejected(self):
        service = OpenVocabIslService(provider=FakeProvider(payload()))
        with self.assertRaises(VisionServiceError) as caught:
            await service.translate([frame(1), frame(0)])
        self.assertEqual(caught.exception.code, "invalid_timestamps")


if __name__ == "__main__":
    unittest.main()
