"""Swappable multimodal vision provider for open-vocabulary ISL translation.

Gemini Flash is the default. The ``VisionProvider`` protocol is the only
contract the API layer knows about, so a different endpoint/model can be used
by passing a different provider into :func:`build_provider`.
"""

from __future__ import annotations

import asyncio
import base64
import json
import time
from dataclasses import dataclass
from typing import Any, Protocol

import httpx

from app.core.config import settings
from app.gemini_integration.prompts import PROMPT_VERSION, RESULT_KEYS, RESULT_SCHEMA, SYSTEM_PROMPT


class VisionServiceError(Exception):
    """Typed failure; `code` is safe to surface to clients."""

    def __init__(self, code: str, detail: str = "") -> None:
        super().__init__(code)
        self.code = code
        self.detail = detail


class AsyncPoster(Protocol):
    async def post(self, url: str, **kwargs: Any) -> Any: ...


@dataclass(frozen=True)
class ProviderResult:
    payload: dict[str, Any]
    model: str
    prompt_version: str
    latency_ms: int
    usage: dict[str, int]


class VisionProvider(Protocol):
    async def translate(
        self, images: list[tuple[bytes, str]], context_lines: list[str] | None = None
    ) -> ProviderResult: ...


class GeminiVisionProvider:
    """Gemini ``generateContent`` client using plain httpx (no SDK dependency)."""

    provider_name = "gemini"

    def __init__(
        self,
        *,
        api_key: str | None = None,
        model: str | None = None,
        base_url: str | None = None,
        client: AsyncPoster | None = None,
        timeout: float | None = None,
        max_retries: int | None = None,
    ) -> None:
        self._api_key = api_key if api_key is not None else settings.gemini_api_key
        self._model = model or settings.gemini_model
        self._base_url = (base_url or settings.gemini_base_url).rstrip("/")
        self._timeout = timeout if timeout is not None else settings.gemini_timeout_seconds
        self._max_retries = max_retries if max_retries is not None else 2
        self._client = client

    def _headers(self) -> dict[str, str]:
        if not self._api_key:
            raise VisionServiceError("missing_credentials")
        return {"x-goog-api-key": self._api_key, "Content-Type": "application/json"}

    @staticmethod
    def encode_image(data: bytes, mime: str) -> str:
        if mime not in {"image/jpeg", "image/png", "image/webp"}:
            raise VisionServiceError("unsupported_image_type")
        if len(data) > settings.gemini_max_image_bytes:
            raise VisionServiceError("image_too_large")
        return base64.b64encode(data).decode("ascii")

    def build_body(
        self,
        images: list[tuple[bytes, str]],
        context_lines: list[str] | None = None,
    ) -> dict[str, Any]:
        parts: list[dict[str, Any]] = [
            {
                "text": (
                    "Chronologically ordered ISL signing keyframes follow. "
                    "Translate the complete utterance visible in them. "
                    "Recent confirmed sentences (context only, never proof of "
                    "current meaning): "
                    + (" | ".join(context_lines or [])[:600] or "none")
                )
            }
        ]
        parts.extend(
            {"inline_data": {"mime_type": mime, "data": self.encode_image(data, mime)}}
            for data, mime in images
        )
        return {
            "system_instruction": {"parts": [{"text": SYSTEM_PROMPT}]},
            "contents": [{"role": "user", "parts": parts}],
            "generationConfig": {
                "responseMimeType": "application/json",
                "responseSchema": RESULT_SCHEMA,
                "temperature": 0.0,
                "maxOutputTokens": 256,
            },
        }

    async def translate(
        self, images: list[tuple[bytes, str]], context_lines: list[str] | None = None
    ) -> ProviderResult:
        if not images:
            raise VisionServiceError("empty_sequence")
        body = self.build_body(images, context_lines)
        if len(json.dumps(body).encode("utf-8")) > settings.gemini_max_payload_bytes:
            raise VisionServiceError("payload_too_large")
        headers = self._headers()  # outside try: a config error is never a network error

        started = time.monotonic()
        response: Any | None = None
        url = f"{self._base_url}/models/{self._model}:generateContent"
        for attempt in range(self._max_retries + 1):
            try:
                if self._client is not None:
                    response = await self._client.post(
                        url, headers=headers, json=body, timeout=self._timeout
                    )
                else:
                    async with httpx.AsyncClient(timeout=self._timeout) as http:
                        response = await http.post(url, headers=headers, json=body)
            except (httpx.TimeoutException, httpx.NetworkError):
                if attempt >= self._max_retries:
                    raise VisionServiceError("network_failure")
                await asyncio.sleep(0.5 * (attempt + 1))
                continue
            except Exception as exc:  # never leak headers or key material
                raise VisionServiceError("request_failure", type(exc).__name__)

            status_code = getattr(response, "status_code", 0)
            if status_code == 503 and attempt < self._max_retries:
                # Gemini Flash occasionally returns 503 under load; retry briefly.
                await asyncio.sleep(0.5 * (attempt + 1))
                continue
            break

        assert response is not None
        status_code = getattr(response, "status_code", 0)
        if status_code in (401, 403):
            raise VisionServiceError("invalid_credentials")
        if status_code == 404:
            # Gemini retires old Flash IDs; the client needs an actionable code.
            raise VisionServiceError("model_not_found")
        if status_code == 429:
            raise VisionServiceError("rate_limited")
        if status_code >= 500:
            raise VisionServiceError("provider_error")
        if status_code >= 400:
            raise VisionServiceError("bad_request")

        try:
            raw = response.json()
        except (TypeError, ValueError) as exc:
            raise VisionServiceError("invalid_structured_response") from exc
        text = self._extract_text(raw)
        if not text:
            raise VisionServiceError("empty_response")
        try:
            parsed = json.loads(text)
        except json.JSONDecodeError as exc:
            raise VisionServiceError("invalid_structured_response") from exc
        if not self._valid_shape(parsed):
            raise VisionServiceError("invalid_structured_response")
        self._enforce_abstention(parsed)
        usage = raw.get("usageMetadata") or {}
        return ProviderResult(
            payload=parsed,
            model=self._model,
            prompt_version=PROMPT_VERSION,
            latency_ms=int((time.monotonic() - started) * 1000),
            usage={
                "input_tokens": int(usage.get("promptTokenCount", 0) or 0),
                "output_tokens": int(usage.get("candidatesTokenCount", 0) or 0),
            },
        )

    @staticmethod
    def _extract_text(raw: Any) -> str:
        if not isinstance(raw, dict):
            return ""
        parts: list[str] = []
        for candidate in raw.get("candidates") or []:
            if not isinstance(candidate, dict):
                continue
            for part in (candidate.get("content") or {}).get("parts") or []:
                if isinstance(part, dict) and part.get("text"):
                    parts.append(part["text"])
        return "".join(parts)

    @staticmethod
    def _valid_shape(payload: Any) -> bool:
        if not isinstance(payload, dict) or set(payload) != RESULT_KEYS:
            return False
        if not isinstance(payload["is_signing"], bool):
            return False
        if not isinstance(payload["english"], str) or len(payload["english"]) > 500:
            return False
        confidence = payload["confidence"]
        if isinstance(confidence, bool) or not isinstance(confidence, (int, float)):
            return False
        if not 0.0 <= float(confidence) <= 1.0:
            return False
        glosses = payload["glosses"]
        return (
            isinstance(glosses, list)
            and len(glosses) <= 32
            and all(isinstance(item, str) and len(item) <= 60 for item in glosses)
        )

    @staticmethod
    def _enforce_abstention(payload: dict[str, Any]) -> None:
        """Server-side safety net: the model must not emit text without evidence."""
        if not payload["is_signing"] or not payload["english"].strip():
            payload["is_signing"] = False
            payload["english"] = ""
            payload["confidence"] = 0.0
            payload["glosses"] = []


def build_provider(name: str = "gemini", **kwargs: Any) -> VisionProvider:
    """Factory hook for swapping the multimodal provider/model/endpoint."""
    if name == "gemini":
        return GeminiVisionProvider(**kwargs)
    raise VisionServiceError(f"unknown_provider:{name}")
