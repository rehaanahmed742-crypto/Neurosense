"""Application service for open-vocabulary ISL translation.

This service owns the draft gate: only a visibly signed, sufficiently
confident, non-duplicate result is allowed to update ``Live Draft``.
"""

from __future__ import annotations

import base64
import binascii
import re
from typing import Any

from app.core.config import settings
from app.gemini_integration import prompts
from app.gemini_integration.provider import (
    VisionProvider,
    VisionServiceError,
    build_provider,
)


class OpenVocabIslService:
    def __init__(self, provider: VisionProvider | None = None) -> None:
        self._provider = provider or build_provider()

    def availability(self) -> dict[str, Any]:
        return {
            "default_mode": "open_vocab" if settings.open_vocab_default else "offline",
            "open_vocab_ready": settings.open_vocab_ready,
            "model": settings.gemini_model,
            "prompt_version": prompts.PROMPT_VERSION,
            "min_confidence": settings.gemini_min_confidence,
            "offline_model": "isl-continuous-translator-v6",
        }

    async def translate(
        self,
        frames: list[dict[str, Any]],
        previous_english: list[str] | None = None,
    ) -> dict[str, Any]:
        if not 1 <= len(frames) <= settings.gemini_max_frames:
            raise VisionServiceError("invalid_frame_count")
        images: list[tuple[bytes, str]] = []
        last_timestamp = -1
        for frame in frames:
            timestamp = int(frame.get("timestamp_ms", -1))
            if timestamp <= last_timestamp:
                raise VisionServiceError("invalid_timestamps")
            last_timestamp = timestamp
            mime = frame.get("mime") or "image/jpeg"
            try:
                data = base64.b64decode(frame.get("data") or "", validate=True)
            except (binascii.Error, TypeError, ValueError) as exc:
                raise VisionServiceError("invalid_frame_data") from exc
            if not data:
                raise VisionServiceError("invalid_frame_data")
            images.append((data, mime))

        context = [line.strip() for line in (previous_english or []) if line and line.strip()][:2]
        result = await self._provider.translate(images, context)
        payload = result.payload
        english = payload["english"].strip()
        confidence = float(payload["confidence"])

        status = "idle"
        reason = "no_active_signing"
        accepted = False
        if not payload["is_signing"]:
            english = ""
            confidence = 0.0
        elif confidence < settings.gemini_min_confidence or not english:
            status = "uncertain"
            reason = "low_confidence"
            confidence = 0.0 if not english else confidence
            english = "" if not english else english
        else:
            duplicate = any(
                _normalise(english) == _normalise(line) for line in context
            )
            if duplicate:
                status = "uncertain"
                reason = "duplicate_window"
            else:
                status = "draft"
                reason = "accepted"
                accepted = True

        return {
            "is_signing": bool(payload["is_signing"]),
            "glosses": payload["glosses"] if accepted else [],
            "english": english if accepted else "",
            "confidence": confidence,
            "accepted": accepted,
            "status": status,
            "reason": reason,
            "model": result.model,
            "prompt_version": result.prompt_version,
            "latency_ms": result.latency_ms,
        }


def _normalise(text: str) -> str:
    return re.sub(r"\s+", " ", text.strip().lower()).rstrip(".,?!'\" ")


service = OpenVocabIslService()
