"""Mocked backend tests for the experimental OpenAI cloud ISL path.

No paid API call is made. Every HTTP interaction is served by a fake poster.
"""

from __future__ import annotations

import base64
import json
import os
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend" / "fastapi"))
sys.path.insert(0, str(ROOT / ".python_pkgs"))

os.environ.setdefault("NEUROSENSE_API_TOKEN", "test-local-token")
os.environ.setdefault("OPENAI_API_KEY", "unit-test-credential-placeholder")
os.environ.setdefault("OPENAI_ENABLED", "true")
os.environ.setdefault("DATABASE_URL", "sqlite:///:memory:")

from fastapi.testclient import TestClient  # noqa: E402

from app.core.config import settings  # noqa: E402
from app.main import app  # noqa: E402
from app.openai_integration import isl_translation as cloud  # noqa: E402
from app.openai_integration.openai_client import OpenAIVisionClient  # noqa: E402

client = TestClient(app)
HEADERS = {"X-User-Id": "test-user", "X-Neurosense-Token": "test-local-token"}
IMAGE = base64.b64encode(b"\xff\xd8\xfffake-jpeg").decode("ascii")


class FakeResponse:
    status_code = 200

    def __init__(self, payload: dict) -> None:
        self._payload = payload

    def json(self) -> dict:
        return self._payload


class FakePoster:
    def __init__(self, payload: dict) -> None:
        self.payload = payload
        self.calls: list[dict] = []

    async def post(self, url: str, **kwargs: object) -> FakeResponse:
        self.calls.append({"url": url, "kwargs": kwargs})
        return FakeResponse(self.payload)


def good_payload() -> dict:
    return {
        "status": "completed",
        "output": [
            {
                "type": "message",
                "content": [
                    {
                        "type": "output_text",
                        "text": json.dumps(
                            {
                                "status": "partial",
                                "english_translation": "Need water",
                                "recognized_signs": ["WATER"],
                                "uncertain_segments": [],
                                "needs_more_context": True,
                                "clarification_message": "Continue signing.",
                            }
                        ),
                    }
                ],
            }
        ],
        "usage": {"input_tokens": 1200, "output_tokens": 40},
    }


def frame(ts: int) -> dict:
    return {"data": IMAGE, "mime": "image/jpeg", "timestamp_ms": ts}


class TestOpenAICloudBackend(unittest.TestCase):
    def setUp(self) -> None:
        self.original_client = cloud.service.client
        self.original_token = settings.neurosense_api_token
        self.original_key = settings.openai_api_key
        self.original_enabled = settings.openai_enabled
        settings.neurosense_api_token = HEADERS["X-Neurosense-Token"]
        settings.openai_api_key = "unit-test-credential-placeholder"
        settings.openai_enabled = True
        self.original_budget = settings.openai_daily_budget_usd
        self.original_input_price = settings.openai_input_usd_per_1m
        self.original_output_price = settings.openai_output_usd_per_1m
        settings.openai_daily_budget_usd = 1.0
        settings.openai_input_usd_per_1m = 1.0
        settings.openai_output_usd_per_1m = 2.0
        cloud.service.budget._spent = 0.0
        cloud.service.rate_limiter._hits.clear()
        cloud.service.usage.requests = 0
        cloud.service.usage.total_cost = 0.0

    def tearDown(self) -> None:
        cloud.service.client = self.original_client
        settings.neurosense_api_token = self.original_token
        settings.openai_api_key = self.original_key
        settings.openai_enabled = self.original_enabled
        settings.openai_daily_budget_usd = self.original_budget
        settings.openai_input_usd_per_1m = self.original_input_price
        settings.openai_output_usd_per_1m = self.original_output_price

    def _install(self, payload: dict) -> FakePoster:
        poster = FakePoster(payload)
        cloud.service.client = OpenAIVisionClient(
            api_key="unit-test-credential-placeholder", client=poster
        )
        return poster

    def _session(self) -> str:
        response = client.post("/v1/cloud/sessions", headers=HEADERS)
        self.assertEqual(response.status_code, 201, response.text)
        return response.json()["session_id"]

    def _translate(self, session_id: str):
        return client.post(
            "/v1/cloud/translate",
            headers=HEADERS,
            json={
                "session_id": session_id,
                "sequence": 0,
                "expected_sequence": 0,
                "frames": [frame(100)],
                "consent": True,
            },
        )

    def test_health_is_public_and_does_not_reveal_configuration(self) -> None:
        response = client.get("/v1/cloud/health")
        self.assertEqual(response.status_code, 200)
        self.assertNotIn("key", json.dumps(response.json()).lower())

    def test_cloud_endpoints_require_token(self) -> None:
        response = client.get("/v1/cloud/availability", headers={"X-User-Id": "u"})
        self.assertEqual(response.status_code, 401)
        self.assertEqual(response.json()["error"]["message"], "cloud_access_denied")

    def test_availability_reports_experimental_state(self) -> None:
        response = client.get("/v1/cloud/availability", headers=HEADERS)
        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual(body["model"], settings.openai_model)
        self.assertTrue(body["prompt_version"].startswith("isl-"))

    def test_consent_is_required_and_no_request_is_sent(self) -> None:
        poster = self._install(good_payload())
        sid = self._session()
        response = client.post(
            "/v1/cloud/translate",
            headers=HEADERS,
            json={
                "session_id": sid,
                "sequence": 0,
                "expected_sequence": 0,
                "frames": [frame(100)],
                "consent": False,
            },
        )
        self.assertEqual(response.status_code, 403)
        self.assertEqual(response.json()["error"]["message"], "consent_required")
        self.assertEqual(poster.calls, [])

    def test_translation_uses_trusted_metadata_and_mocked_response(self) -> None:
        poster = self._install(good_payload())
        sid = self._session()
        response = client.post(
            "/v1/cloud/translate",
            headers=HEADERS,
            json={
                "session_id": sid,
                "sequence": 0,
                "expected_sequence": 0,
                "frames": [frame(100), frame(140)],
                "consent": True,
            },
        )
        self.assertEqual(response.status_code, 200, response.text)
        body = response.json()
        self.assertEqual(body["status"], "partial")
        self.assertEqual(body["english_translation"], "Need water")
        self.assertEqual(body["session_id"], sid)
        self.assertEqual(body["request_id"] is not None, True)
        self.assertEqual(body["source_timestamps_ms"], [100, 140])
        self.assertEqual(len(poster.calls), 1)
        sent = poster.calls[0]["kwargs"]["json"]
        self.assertEqual(sent["model"], settings.openai_model)
        self.assertEqual(sent["text"]["format"]["strict"], True)
        self.assertIn("data:image/jpeg;base64,", json.dumps(sent["input"]))
        self.assertEqual(sent["store"], False)

    def test_out_of_order_frames_rejected(self) -> None:
        self._install(good_payload())
        sid = self._session()
        response = client.post(
            "/v1/cloud/translate",
            headers=HEADERS,
            json={
                "session_id": sid,
                "sequence": 0,
                "expected_sequence": 0,
                "frames": [frame(200), frame(100)],
                "consent": True,
            },
        )
        self.assertEqual(response.status_code, 422)
        self.assertEqual(response.json()["error"]["message"], "out_of_order_frames")

    def test_stale_sequence_rejected(self) -> None:
        self._install(good_payload())
        sid = self._session()
        response = client.post(
            "/v1/cloud/translate",
            headers=HEADERS,
            json={
                "session_id": sid,
                "sequence": 5,
                "expected_sequence": 0,
                "frames": [frame(100)],
                "consent": True,
            },
        )
        self.assertEqual(response.status_code, 422)
        self.assertEqual(response.json()["error"]["message"], "stale_sequence")

    def test_zero_budget_blocks_all_paid_requests(self) -> None:
        poster = self._install(good_payload())
        settings.openai_daily_budget_usd = 0.0
        sid = self._session()
        response = client.post(
            "/v1/cloud/translate",
            headers=HEADERS,
            json={
                "session_id": sid,
                "sequence": 0,
                "expected_sequence": 0,
                "frames": [frame(100)],
                "consent": True,
            },
        )
        self.assertEqual(response.status_code, 403)
        self.assertEqual(response.json()["error"]["message"], "budget_not_authorized")
        self.assertEqual(poster.calls, [])

    def test_disabled_cloud_blocks_dispatch_and_reports_not_ready(self) -> None:
        poster = self._install(good_payload())
        sid = self._session()
        settings.openai_enabled = False
        availability = client.get("/v1/cloud/availability", headers=HEADERS)
        self.assertFalse(availability.json()["ready"])
        response = self._translate(sid)
        self.assertEqual(response.status_code, 403)
        self.assertEqual(response.json()["error"]["message"], "cloud_disabled")
        self.assertEqual(poster.calls, [])
        self.assertEqual(cloud.service.sessions.get(sid, "test-user").frames, [])

    def test_missing_or_invalid_prices_block_dispatch(self) -> None:
        poster = self._install(good_payload())
        sid = self._session()
        for field in ("openai_input_usd_per_1m", "openai_output_usd_per_1m"):
            for value in (0.0, -1.0, float("nan"), float("inf")):
                with self.subTest(field=field, value=value):
                    previous = getattr(settings, field)
                    setattr(settings, field, value)
                    availability = client.get("/v1/cloud/availability", headers=HEADERS)
                    self.assertFalse(availability.json()["ready"])
                    self.assertFalse(availability.json()["estimated_pricing_configured"])
                    response = self._translate(sid)
                    self.assertEqual(response.status_code, 503)
                    self.assertEqual(response.json()["error"]["message"], "pricing_not_configured")
                    self.assertEqual(poster.calls, [])
                    setattr(settings, field, previous)
        self.assertEqual(cloud.service.sessions.get(sid, "test-user").frames, [])

    def test_availability_tracks_budget_and_credentials(self) -> None:
        self.assertTrue(client.get("/v1/cloud/availability", headers=HEADERS).json()["ready"])
        settings.openai_daily_budget_usd = 0.0
        self.assertFalse(client.get("/v1/cloud/availability", headers=HEADERS).json()["ready"])
        settings.openai_daily_budget_usd = 1.0
        cloud.service.budget._spent = 1.0
        self.assertFalse(client.get("/v1/cloud/availability", headers=HEADERS).json()["ready"])
        cloud.service.budget._spent = 0.0
        settings.openai_api_key = ""
        self.assertFalse(client.get("/v1/cloud/availability", headers=HEADERS).json()["ready"])
        poster = self._install(good_payload())
        response = self._translate(self._session())
        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.json()["error"]["message"], "missing_credentials")
        self.assertEqual(poster.calls, [])

    def test_invalid_structured_response_rejected(self) -> None:
        bad = good_payload()
        bad["output"][0]["content"][0]["text"] = '{"status":"translation_draft"}'
        self._install(bad)
        sid = self._session()
        response = client.post(
            "/v1/cloud/translate",
            headers=HEADERS,
            json={
                "session_id": sid,
                "sequence": 0,
                "expected_sequence": 0,
                "frames": [frame(100)],
                "consent": True,
            },
        )
        self.assertEqual(response.status_code, 422)
        self.assertEqual(response.json()["error"]["message"], "invalid_structured_response")

    def test_usage_tracking_reports_mocked_cost(self) -> None:
        self._install(good_payload())
        sid = self._session()
        client.post(
            "/v1/cloud/translate",
            headers=HEADERS,
            json={
                "session_id": sid,
                "sequence": 0,
                "expected_sequence": 0,
                "frames": [frame(100)],
                "consent": True,
            },
        )
        response = client.get("/v1/cloud/usage", headers=HEADERS)
        self.assertEqual(response.status_code, 200)
        body = response.json()
        self.assertEqual(body["requests"], 1)
        self.assertGreater(body["estimated_cost_usd"], 0)
        self.assertTrue(client.post(f"/v1/cloud/sessions/{sid}/cancel", headers=HEADERS).json()["cancelled"])


if __name__ == "__main__":
    unittest.main()
