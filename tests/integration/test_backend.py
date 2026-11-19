"""Integration tests for the FastAPI backend against a real SQLite database."""

from __future__ import annotations

import os
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend" / "fastapi"))

_TEMP_DIR = tempfile.mkdtemp(prefix="neurosense-test-")
os.environ["DATABASE_URL"] = f"sqlite:///{_TEMP_DIR}/test.db"
os.environ["APP_ENV"] = "test"

from fastapi.testclient import TestClient  # noqa: E402

from app.db.base import engine  # noqa: E402
from app.main import create_app  # noqa: E402

HEADERS = {"X-User-Id": "user-a"}


class BackendIntegrationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.client = TestClient(create_app())

    @classmethod
    def tearDownClass(cls) -> None:
        engine.dispose()

    def test_health(self) -> None:
        response = self.client.get("/v1/health")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["status"], "ok")
        self.assertEqual(response.json()["environment"], "test")

    def test_preferences_round_trip(self) -> None:
        response = self.client.put(
            "/v1/preferences", headers=HEADERS, json={"key": "speech_rate", "value": "0.9"}
        )
        self.assertEqual(response.status_code, 200)
        listed = self.client.get("/v1/preferences", headers=HEADERS).json()
        self.assertEqual(len(listed), 1)
        self.assertEqual(listed[0]["key"], "speech_rate")
        deleted = self.client.delete("/v1/preferences/speech_rate", headers=HEADERS)
        self.assertEqual(deleted.status_code, 204)
        self.assertEqual(self.client.get("/v1/preferences", headers=HEADERS).json(), [])

    def test_validation_error_is_structured(self) -> None:
        response = self.client.post(
            "/v1/gestures/events",
            headers=HEADERS,
            json={"label": "hello", "confidence": 1.5},
        )
        self.assertEqual(response.status_code, 422)
        self.assertEqual(response.json()["error"]["code"], "validation_error")

    def test_missing_user_header_is_rejected(self) -> None:
        response = self.client.get("/v1/preferences")
        self.assertEqual(response.status_code, 422)

    def test_recognize_never_fabricates_a_prediction(self) -> None:
        response = self.client.post("/v1/gestures/recognize", headers=HEADERS)
        self.assertEqual(response.status_code, 501)
        self.assertIn("will not invent predictions", response.json()["error"]["message"])

    def test_visual_memory_crud_and_isolation(self) -> None:
        created = self.client.post(
            "/v1/memory/observations",
            headers=HEADERS,
            json={
                "object_name": "bottle",
                "relative_position": "on the table",
                "confidence": 0.82,
            },
        )
        self.assertEqual(created.status_code, 201)
        memory_id = created.json()["id"]
        found = self.client.get("/v1/memory/observations?query=bottle", headers=HEADERS).json()
        self.assertEqual(len(found), 1)
        other = self.client.get(
            "/v1/memory/observations", headers={"X-User-Id": "user-b"}
        ).json()
        self.assertEqual(other, [])
        self.assertEqual(
            self.client.delete(f"/v1/memory/observations/{memory_id}", headers=HEADERS).status_code,
            204,
        )
        self.assertEqual(self.client.delete("/v1/memory/observations", headers=HEADERS).json(), {"deleted": 0})

    def test_conversation_flow(self) -> None:
        session = self.client.post(
            "/v1/conversations", headers=HEADERS, json={"title": "Bridge test"}
        )
        self.assertEqual(session.status_code, 201)
        session_id = session.json()["id"]
        message = self.client.post(
            f"/v1/conversations/{session_id}/messages",
            headers=HEADERS,
            json={
                "sender": "blind_user",
                "channel": "speech",
                "text": "What is on the table?",
                "confirmed": True,
            },
        )
        self.assertEqual(message.status_code, 201)
        history = self.client.get(f"/v1/conversations/{session_id}", headers=HEADERS).json()
        self.assertEqual(len(history["messages"]), 1)
        self.assertEqual(history["messages"][0]["text"], "What is on the table?")
        blocked = self.client.get(
            f"/v1/conversations/{session_id}", headers={"X-User-Id": "user-b"}
        )
        self.assertEqual(blocked.status_code, 404)

    def test_experiments_empty_until_real_run(self) -> None:
        response = self.client.get("/v1/experiments", headers=HEADERS)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), [])


if __name__ == "__main__":
    unittest.main()
