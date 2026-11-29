"""Gemini vision client for SafePath scene description and document reading.

Uses the same configured Gemini Flash model/key as the ISL translator, with
strict JSON output and injectable transport for offline tests.
"""

from __future__ import annotations

import asyncio
import base64
import json
from typing import Any, Protocol

import httpx

from app.core.config import settings

DESCRIBE_SYSTEM = """You are a mobility assistant for a blind user.
Analyse the images of the user's surroundings and describe ONLY what is visibly
present. Be concrete and concise. Identify hazards such as stairs, steps,
drop-offs, curbs, glass panels, low obstacles, open doors, vehicles and people
in the path. Never claim distance in metres: the depth model is relative only.
Return strict JSON:
{"description": string, "hazards": string[], "is_safe": boolean}
If the image is too dark or unclear, set is_safe false and say so in description."""

READ_SYSTEM = """You are a document reader for a blind user.
Read ALL visible printed or handwritten text in the image, in reading order.
Do not summarise, translate or invent text. Preserve line breaks.
Return strict JSON: {"text": string}. If no text is visible, return empty text."""

DESCRIBE_SCHEMA: dict[str, Any] = {
    "type": "OBJECT",
    "properties": {
        "description": {"type": "STRING"},
        "hazards": {"type": "ARRAY", "items": {"type": "STRING"}},
        "is_safe": {"type": "BOOLEAN"},
    },
    "required": ["description", "hazards", "is_safe"],
}

READ_SCHEMA: dict[str, Any] = {
    "type": "OBJECT",
    "properties": {"text": {"type": "STRING"}},
    "required": ["text"],
}


class VisionError(Exception):
    def __init__(self, code: str) -> None:
        super().__init__(code)
        self.code = code


class AsyncPoster(Protocol):
    async def post(self, url: str, **kwargs: Any) -> Any: ...


class GeminiVisionClient:
    def __init__(self, client: AsyncPoster | None = None) -> None:
        self._client = client

    def _headers(self) -> dict[str, str]:
        if not settings.gemini_api_key:
            raise VisionError("missing_credentials")
        return {
            "x-goog-api-key": settings.gemini_api_key,
            "Content-Type": "application/json",
        }

    def _body(
        self,
        images: list[tuple[bytes, str]],
        system: str,
        schema: dict[str, Any],
        instruction: str,
    ) -> dict[str, Any]:
        parts: list[dict[str, Any]] = [{"text": instruction}]
        parts.extend(
            {"inline_data": {"mime_type": mime, "data": base64.b64encode(data).decode("ascii")}}
            for data, mime in images
        )
        return {
            "system_instruction": {"parts": [{"text": system}]},
            "contents": [{"role": "user", "parts": parts}],
            "generationConfig": {
                "responseMimeType": "application/json",
                "responseSchema": schema,
                "temperature": 0,
                "maxOutputTokens": 512,
            },
        }

    async def generate(
        self,
        images: list[tuple[bytes, str]],
        system: str,
        schema: dict[str, Any],
        instruction: str,
    ) -> dict[str, Any]:
        if not images:
            raise VisionError("empty_image")
        headers = self._headers()
        body = self._body(images, system, schema, instruction)
        url = (
            f"{settings.gemini_base_url.rstrip('/')}/models/"
            f"{settings.gemini_model}:generateContent"
        )
        for attempt in range(3):
            try:
                if self._client is not None:
                    response = await self._client.post(
                        url, headers=headers, json=body, timeout=settings.gemini_timeout_seconds
                    )
                else:
                    async with httpx.AsyncClient(timeout=settings.gemini_timeout_seconds) as http:
                        response = await http.post(url, headers=headers, json=body)
            except (httpx.TimeoutException, httpx.NetworkError):
                if attempt >= 2:
                    raise VisionError("network_failure")
                continue
            except Exception as exc:  # never leak key material
                raise VisionError("request_failure") from exc
            if getattr(response, "status_code", 0) == 503 and attempt < 2:
                await asyncio.sleep(0.4 * (attempt + 1))
                continue
            status = getattr(response, "status_code", 0)
            if status == 404:
                raise VisionError("model_not_found")
            if status in (401, 403):
                raise VisionError("invalid_credentials")
            if status == 429:
                raise VisionError("rate_limited")
            if not (200 <= status < 300):
                raise VisionError(f"provider_error_{status}")
            try:
                raw = response.json()
            except (TypeError, ValueError) as exc:
                raise VisionError("invalid_response") from exc
            text = "".join(
                part.get("text", "")
                for candidate in raw.get("candidates", [])
                for part in (candidate.get("content") or {}).get("parts", [])
                if isinstance(part, dict)
            )
            if not text:
                raise VisionError("empty_response")
            try:
                parsed = json.loads(text)
            except json.JSONDecodeError as exc:
                raise VisionError("invalid_response") from exc
            if not isinstance(parsed, dict) or set(parsed) != set(schema["properties"]):
                raise VisionError("invalid_response")
            return parsed
        raise VisionError("provider_unavailable")

    async def describe(self, images: list[tuple[bytes, str]], hint: str = "") -> dict[str, Any]:
        instruction = "Describe the visible surroundings for a blind user."
        if hint:
            instruction += f" User asked: {hint[:200]}"
        return await self.generate(images, DESCRIBE_SYSTEM, DESCRIBE_SCHEMA, instruction)

    async def read(self, images: list[tuple[bytes, str]]) -> dict[str, Any]:
        return await self.generate(
            images,
            READ_SYSTEM,
            READ_SCHEMA,
            "Read every visible word in this document, in reading order.",
        )


client = GeminiVisionClient()
