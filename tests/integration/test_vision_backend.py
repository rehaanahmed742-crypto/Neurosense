"""SafePath vision endpoints: strict parsing, no network requests."""

import base64
import json
import os
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend" / "fastapi"))
sys.path.insert(0, str(ROOT / ".python_pkgs"))
os.environ.setdefault("DATABASE_URL", "sqlite:///:memory:")

from fastapi.testclient import TestClient  # noqa: E402

from app.core.config import settings  # noqa: E402
from app.main import app  # noqa: E402
from app.vision_integration.client import client as vision_client  # noqa: E402

client = TestClient(app)
HEADERS = {"X-User-Id": "test-user"}
IMAGE = base64.b64encode(b"\xff\xd8\xfffake-jpeg").decode("ascii")


class FakeResponse:
    status_code = 200

    def __init__(self, payload):
        self._payload = payload

    def json(self):
        return self._payload


class FakePoster:
    def __init__(self, payload):
        self.payload = payload

    async def post(self, url, **kwargs):
        return FakeResponse(
            {"candidates": [{"content": {"parts": [{"text": json.dumps(self.payload)}]}}]}
        )


class VisionEndpointTests(unittest.TestCase):
    def setUp(self):
        self._original = vision_client._client
        self._key = settings.gemini_api_key
        settings.gemini_api_key = "unit-test-credential-placeholder"

    def tearDown(self):
        vision_client._client = self._original
        settings.gemini_api_key = self._key

    def test_describe_returns_hazards(self):
        vision_client._client = FakePoster(
            {
                "description": "A staircase is directly ahead.",
                "hazards": ["stairs", "low step"],
                "is_safe": False,
            }
        )
        response = client.post(
            "/v1/vision/describe",
            json={"frames": [{"data": IMAGE, "mime": "image/jpeg"}], "hint": "what is ahead"},
            headers=HEADERS,
        )
        self.assertEqual(response.status_code, 200)
        data = response.json()
        self.assertFalse(data["is_safe"])
        self.assertIn("stairs", data["hazards"])

    def test_read_returns_all_text(self):
        vision_client._client = FakePoster(
            {"text": "Chapter 1\nThe door opened quietly."}
        )
        response = client.post(
            "/v1/vision/read",
            json={"image": {"data": IMAGE, "mime": "image/jpeg"}},
            headers=HEADERS,
        )
        self.assertEqual(response.status_code, 200)
        self.assertIn("Chapter 1", response.json()["text"])

    def test_invalid_payload_is_rejected(self):
        vision_client._client = FakePoster({"description": "x", "hazards": [], "is_safe": True})
        response = client.post(
            "/v1/vision/describe",
            json={"frames": [{"data": "!!!", "mime": "image/jpeg"}]},
            headers=HEADERS,
        )
        self.assertEqual(response.status_code, 422)


if __name__ == "__main__":
    unittest.main()
