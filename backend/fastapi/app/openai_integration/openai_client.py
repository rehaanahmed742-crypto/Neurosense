"""Minimal OpenAI Responses API client for ordered ISL image sequences.

Uses httpx directly (no SDK dependency), strict JSON-schema structured output,
and an injectable async client so automated tests never make paid requests.
"""

from __future__ import annotations

import base64
import json
import time
from dataclasses import dataclass
from typing import Any, Protocol

import httpx

from app.core.config import settings
from app.openai_integration.isl_prompt import ALLOWED_STATUSES, PROMPT_VERSION, RESULT_SCHEMA, SYSTEM_PROMPT


class OpenAIServiceError(Exception):
    """Typed failure; `code` is safe to surface, `detail` is redacted."""

    def __init__(self, code: str, detail: str = "") -> None:
        super().__init__(code)
        self.code = code
        self.detail = detail


class AsyncPoster(Protocol):
    async def post(self, url: str, **kwargs: Any) -> Any: ...


@dataclass(frozen=True)
class Interpretation:
    payload: dict[str, Any]
    input_tokens: int
    output_tokens: int
    latency_ms: int
    model: str
    prompt_version: str


class OpenAIVisionClient:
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
        self._api_key = api_key if api_key is not None else settings.openai_api_key
        self._model = model or settings.openai_model
        self._base_url = (base_url or settings.openai_base_url).rstrip("/")
        self._timeout = timeout if timeout is not None else settings.openai_timeout_seconds
        self._max_retries = (
            max_retries if max_retries is not None else settings.openai_max_retries
        )
        self._client = client

    def _authorization(self) -> str:
        if not self._api_key:
            raise OpenAIServiceError("missing_credentials")
        return f"Bearer {self._api_key}"

    @staticmethod
    def encode_image(data: bytes, mime: str = "image/jpeg") -> str:
        if mime not in {"image/jpeg", "image/png", "image/webp"}:
            raise OpenAIServiceError("unsupported_image_type")
        return f"data:{mime};base64,{base64.b64encode(data).decode('ascii')}"

    def build_body(
        self,
        images: list[tuple[bytes, str]],
        context_lines: list[str] | None = None,
    ) -> dict[str, Any]:
        content: list[dict[str, Any]] = [
            {
                "type": "input_text",
                "text": (
                    "Chronologically ordered signing frames follow. Interpret the "
                    "complete sequence. Recent confirmed context (never proof of "
                    "current meaning): "
                    + (" | ".join(context_lines or [])[:600] or "none")
                ),
            }
        ]
        content.extend(
            {"type": "input_image", "image_url": self.encode_image(data, mime), "detail": "high"}
            for data, mime in images
        )
        return {
            "model": self._model,
            "input": [
                {"role": "system", "content": SYSTEM_PROMPT},
                {"role": "user", "content": content},
            ],
            "text": {
                "format": {
                    "type": "json_schema",
                    "name": "isl_interpretation",
                    "strict": True,
                    "schema": RESULT_SCHEMA,
                }
            },
            "max_output_tokens": settings.openai_max_output_tokens,
            "store": False,
        }

    async def interpret(
        self, images: list[tuple[bytes, str]], context_lines: list[str] | None = None
    ) -> Interpretation:
        if not images:
            raise OpenAIServiceError("empty_sequence")
        body = self.build_body(images, context_lines)
        payload_bytes = len(json.dumps(body).encode("utf-8"))
        if payload_bytes > settings.openai_max_payload_bytes:
            raise OpenAIServiceError("payload_too_large")

        started = time.monotonic()
        response: Any | None = None
        for attempt in range(self._max_retries + 1):
            try:
                if self._client is not None:
                    response = await self._client.post(
                        f"{self._base_url}/responses",
                        headers={
                            "Authorization": self._authorization(),
                            "Content-Type": "application/json",
                        },
                        json=body,
                        timeout=self._timeout,
                    )
                else:
                    async with httpx.AsyncClient(timeout=self._timeout) as http:
                        response = await http.post(
                            f"{self._base_url}/responses",
                            headers={
                                "Authorization": self._authorization(),
                                "Content-Type": "application/json",
                            },
                            json=body,
                        )
                break
            except (httpx.TimeoutException, httpx.NetworkError):
                if attempt >= self._max_retries:
                    raise OpenAIServiceError("network_failure")
            except Exception as exc:  # never leak headers or key material
                raise OpenAIServiceError("request_failure", type(exc).__name__)

        assert response is not None
        status_code = getattr(response, "status_code", 0)
        if status_code == 401 or status_code == 403:
            raise OpenAIServiceError("invalid_credentials")
        if status_code == 429:
            raise OpenAIServiceError("rate_limited")
        if status_code == 402:
            raise OpenAIServiceError("billing_failure")
        if status_code >= 500:
            raise OpenAIServiceError("provider_error")
        if status_code >= 400:
            raise OpenAIServiceError("bad_request")

        try:
            raw = response.json()
        except (TypeError, ValueError) as exc:
            raise OpenAIServiceError("invalid_structured_response") from exc
        if not isinstance(raw, dict):
            raise OpenAIServiceError("invalid_structured_response")
        if raw.get("status") not in (None, "completed"):
            raise OpenAIServiceError("incomplete_response")
        text = self._extract_text(raw)
        if not text:
            raise OpenAIServiceError("empty_response")
        try:
            parsed = json.loads(text)
        except json.JSONDecodeError as exc:
            raise OpenAIServiceError("invalid_structured_response") from exc
        if not self._valid_shape(parsed):
            raise OpenAIServiceError("invalid_structured_response")
        usage = raw.get("usage") or {}
        return Interpretation(
            payload=parsed,
            input_tokens=int(usage.get("input_tokens", 0) or 0),
            output_tokens=int(usage.get("output_tokens", 0) or 0),
            latency_ms=int((time.monotonic() - started) * 1000),
            model=self._model,
            prompt_version=PROMPT_VERSION,
        )

    @staticmethod
    def _extract_text(raw: dict[str, Any]) -> str:
        output = raw.get("output") or []
        parts: list[str] = []
        for item in output:
            if item.get("type") not in (None, "message"):
                continue
            for part in item.get("content") or []:
                if part.get("type") in (None, "output_text") and part.get("text"):
                    parts.append(part["text"])
        if parts:
            return "".join(parts)
        return raw.get("output_text") or ""

    @staticmethod
    def _valid_shape(payload: Any) -> bool:
        if not isinstance(payload, dict):
            return False
        allowed = set(RESULT_SCHEMA["properties"].keys())  # type: ignore[attr-defined]
        if set(payload) != allowed:
            return False
        if not isinstance(payload["status"], str) or payload["status"] not in ALLOWED_STATUSES:
            return False
        if not isinstance(payload["needs_more_context"], bool):
            return False
        if not all(
            isinstance(payload[key], str) and len(payload[key]) <= limit
            for key, limit in (("english_translation", 500), ("clarification_message", 200))
        ):
            return False
        return all(
            isinstance(payload[key], list)
            and len(payload[key]) <= max_items
            and all(isinstance(value, str) and len(value) <= max_length for value in payload[key])
            for key, max_items, max_length in (
                ("recognized_signs", 32, 60),
                ("uncertain_segments", 16, 200),
            )
        )
