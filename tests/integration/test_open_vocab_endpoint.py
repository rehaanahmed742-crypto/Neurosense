"""HTTP-level tests for the default open-vocabulary ISL endpoint (no network)."""

import base64
import os
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend" / "fastapi"))
sys.path.insert(0, str(ROOT / ".python_pkgs"))

os.environ.setdefault("GEMINI_API_KEY", "unit-test-credential-placeholder")
os.environ.setdefault("DATABASE_URL", "sqlite:///:memory:")

from fastapi.testclient import TestClient  # noqa: E402

from app.core.config import settings  # noqa: E402
from app.gemini_integration.service import service as open_vocab_service  # noqa: E402
from app.gemini_integration.provider import ProviderResult  # noqa: E402
from app.gemini_integration.prompts import PROMPT_VERSION  # noqa: E402
from app.main import app  # noqa: E402

client = TestClient(app)
HEADERS = {"X-User-Id": "test-user"}
FRAME = base64.b64encode(b"\xff\xd8\xfffake-jpeg").decode("ascii")
BODY = {
    "frames": [
        {"data": FRAME, "mime": "image/jpeg", "timestamp_ms": 0},
        {"data": FRAME, "mime": "image/jpeg", "timestamp_ms": 200},
    ],
    "previous_english": [],
}


class FakeProvider:
    def __init__(self, payload):
        self.payload = payload

    async def translate(self, images, context_lines=None):
        return ProviderResult(
            payload=self.payload,
            model="gemini-3.1-flash-lite",
            prompt_version=PROMPT_VERSION,
            latency_ms=1,
            usage={"input_tokens": 1, "output_tokens": 1},
        )


class OpenVocabEndpointTests(unittest.TestCase):
    def setUp(self):
        self._original = open_vocab_service._provider
        self._original_key = settings.gemini_api_key
        settings.gemini_api_key = "unit-test-credential-placeholder"

    def tearDown(self):
        open_vocab_service._provider = self._original
        settings.gemini_api_key = self._original_key

    def test_availability_reports_default_mode(self):
        response = client.get("/v1/isl/availability")
        self.assertEqual(response.status_code, 200)
        data = response.json()
        self.assertEqual(data["default_mode"], "open_vocab")
        self.assertTrue(data["open_vocab_ready"])
        self.assertEqual(data["min_confidence"], 0.70)

    def test_web_ui_is_served(self):
        response = client.get("/web")
        self.assertEqual(response.status_code, 200)
        self.assertIn("GestureMind Web", response.text)

    def test_web_upload_rejects_empty_video(self):
        response = client.post(
            "/web/translate", content=b"", headers={"Content-Type": "video/mp4"}
        )
        self.assertEqual(response.status_code, 422)

    def test_confident_signing_becomes_a_draft(self):
        open_vocab_service._provider = FakeProvider(
            {
                "is_signing": True,
                "glosses": ["WATER"],
                "english": "Need water",
                "confidence": 0.88,
            }
        )
        response = client.post("/v1/isl/translate", json=BODY, headers=HEADERS)
        self.assertEqual(response.status_code, 200)
        data = response.json()
        self.assertTrue(data["accepted"])
        self.assertEqual(data["status"], "draft")
        self.assertEqual(data["english"], "Need water")

    def test_no_signing_never_emits_a_draft(self):
        open_vocab_service._provider = FakeProvider(
            {
                "is_signing": False,
                "glosses": [],
                "english": "I am in dilemma what to do.",
                "confidence": 0.95,
            }
        )
        response = client.post("/v1/isl/translate", json=BODY, headers=HEADERS)
        self.assertEqual(response.status_code, 200)
        data = response.json()
        self.assertFalse(data["accepted"])
        self.assertEqual(data["status"], "idle")
        self.assertEqual(data["english"], "")


if __name__ == "__main__":
    unittest.main()
