"""Validate untrusted model output without making network requests."""

import json
import os
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "backend" / "fastapi"))
os.environ.setdefault("DATABASE_URL", "sqlite:///:memory:")

from app.openai_integration.openai_client import OpenAIServiceError, OpenAIVisionClient


def valid_result():
    return {
        "status": "partial",
        "english_translation": "Hello",
        "recognized_signs": ["HELLO"],
        "uncertain_segments": [],
        "needs_more_context": True,
        "clarification_message": "Please continue.",
    }


class OutputShapeTests(unittest.TestCase):
    def test_valid_result_is_accepted(self):
        self.assertTrue(OpenAIVisionClient._valid_shape(valid_result()))

    def test_wrong_types_lengths_and_extra_properties_are_rejected(self):
        changes = (
            {"status": []},
            {"english_translation": "x" * 501},
            {"recognized_signs": [123]},
            {"recognized_signs": ["x" * 61]},
            {"uncertain_segments": ["x"] * 17},
            {"needs_more_context": 1},
            {"clarification_message": "x" * 201},
            {"unexpected": "content"},
        )
        for change in changes:
            with self.subTest(change=change):
                self.assertFalse(OpenAIVisionClient._valid_shape({**valid_result(), **change}))


class BadResponse:
    status_code = 200

    def json(self):
        raise json.JSONDecodeError("bad json", "", 0)


class FakePoster:
    async def post(self, url, **kwargs):
        return BadResponse()


class ProviderResponseTests(unittest.IsolatedAsyncioTestCase):
    async def test_invalid_provider_json_becomes_safe_error(self):
        client = OpenAIVisionClient(api_key="fake-test-key", client=FakePoster())
        with self.assertRaises(OpenAIServiceError) as caught:
            await client.interpret([(b"fake-image", "image/png")])
        self.assertEqual(caught.exception.code, "invalid_structured_response")


if __name__ == "__main__":
    unittest.main()
