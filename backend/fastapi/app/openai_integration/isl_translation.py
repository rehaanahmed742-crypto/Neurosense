"""Session, frame, policy and usage management for cloud ISL interpretation.

All limits are app-enforced. The default daily budget is zero, so no paid
request can be dispatched until the owner explicitly configures a budget.
"""

from __future__ import annotations

import time
import uuid
from collections import deque
from dataclasses import dataclass, field
from threading import Lock
from typing import Any

from pydantic import ValidationError

from app.core.config import settings
from app.openai_integration.openai_client import (
    Interpretation,
    OpenAIServiceError,
    OpenAIVisionClient,
)
from app.schemas import CloudTranslationOut

ALLOWED_MIME = {"image/jpeg", "image/png", "image/webp"}


@dataclass
class Frame:
    data: bytes
    mime: str
    timestamp_ms: int
    sequence: int


@dataclass
class TranslationSession:
    id: str
    user: str
    created_at: float
    frames: list[Frame] = field(default_factory=list)
    sequence: int = 0
    cancelled: bool = False
    requests: int = 0
    confirmed_context: deque[str] = field(default_factory=lambda: deque(maxlen=6))
    last_activity: float = field(default_factory=time.monotonic)
    in_flight: bool = False
    lock: Any = field(default_factory=Lock, repr=False, compare=False)


class SessionManager:
    def __init__(self) -> None:
        self._sessions: dict[str, TranslationSession] = {}
        self._lock = Lock()

    @staticmethod
    def _check_active(session: TranslationSession) -> None:
        """Called with the session lock held."""
        if session.cancelled:
            raise OpenAIServiceError("session_cancelled")
        if time.monotonic() - session.created_at > settings.openai_session_duration_seconds:
            raise OpenAIServiceError("session_expired")

    def start(self, user: str) -> TranslationSession:
        session = TranslationSession(
            id=uuid.uuid4().hex, user=user, created_at=time.monotonic()
        )
        with self._lock:
            self._sessions[session.id] = session
        return session

    def get(self, session_id: str, user: str) -> TranslationSession:
        with self._lock:
            session = self._sessions.get(session_id)
            if session is None or session.user != user:
                raise OpenAIServiceError("session_not_found")
            with session.lock:
                self._check_active(session)
        return session

    def cancel(self, session_id: str, user: str) -> bool:
        with self._lock:
            session = self._sessions.get(session_id)
            if session is None or session.user != user:
                return False
            with session.lock:
                session.cancelled = True
                session.frames.clear()
                session.confirmed_context.clear()
        return True

    def stop(self, session_id: str, user: str) -> bool:
        with self._lock:
            session = self._sessions.get(session_id)
            if session is None or session.user != user:
                return False
            with session.lock:
                session.cancelled = True
                session.frames.clear()
                session.confirmed_context.clear()
                del self._sessions[session_id]
        return True

    def confirm(self, session_id: str, user: str, text: str) -> None:
        session = self.get(session_id, user)
        cleaned = text.strip()
        with session.lock:
            self._check_active(session)
            if cleaned:
                session.confirmed_context.append(cleaned[:300])


class FrameValidator:
    @staticmethod
    def validate(frames: list[dict[str, Any]]) -> list[Frame]:
        if not 1 <= len(frames) <= settings.openai_max_images_per_request:
            raise OpenAIServiceError("invalid_frame_count")
        result: list[Frame] = []
        previous = -1
        for index, item in enumerate(frames):
            mime = item.get("mime", "image/jpeg")
            if mime not in ALLOWED_MIME:
                raise OpenAIServiceError("unsupported_image_type")
            data = item.get("data")
            if not isinstance(data, str) or not data:
                raise OpenAIServiceError("invalid_image_data")
            import base64

            try:
                raw = base64.b64decode(data, validate=True)
            except Exception as exc:
                raise OpenAIServiceError("invalid_image_data") from exc
            if not raw or len(raw) > settings.openai_max_image_bytes:
                raise OpenAIServiceError("image_too_large")
            ts = item.get("timestamp_ms")
            if not isinstance(ts, int) or ts < 0:
                raise OpenAIServiceError("invalid_timestamp")
            if ts <= previous:
                raise OpenAIServiceError("out_of_order_frames")
            previous = ts
            result.append(Frame(data=raw, mime=mime, timestamp_ms=ts, sequence=index))
        return result


class BudgetController:
    def __init__(self) -> None:
        self._spent = 0.0
        self._day = time.strftime("%Y-%m-%d", time.gmtime())

    def _rollover(self) -> None:
        day = time.strftime("%Y-%m-%d", time.gmtime())
        if day != self._day:
            self._day = day
            self._spent = 0.0

    def reserve(self, estimated_cost: float) -> None:
        self._rollover()
        if not settings.budget_configured:
            raise OpenAIServiceError("budget_not_authorized")
        if self._spent + estimated_cost > settings.openai_daily_budget_usd:
            raise OpenAIServiceError("budget_exhausted")

    def charge(self, actual_cost: float) -> None:
        self._rollover()
        self._spent += max(0.0, actual_cost)

    @property
    def spent(self) -> float:
        self._rollover()
        return round(self._spent, 6)


class UsageTracker:
    def __init__(self) -> None:
        self.requests = 0
        self.input_tokens = 0
        self.output_tokens = 0
        self.rejections: dict[str, int] = {}

    def record(self, result: Interpretation, cost: float) -> None:
        self.requests += 1
        self.input_tokens += result.input_tokens
        self.output_tokens += result.output_tokens
        self.total_cost += cost

    def reject(self, code: str) -> None:
        self.rejections[code] = self.rejections.get(code, 0) + 1

    total_cost: float = 0.0

    def snapshot(self) -> dict[str, Any]:
        return {
            "requests": self.requests,
            "input_tokens": self.input_tokens,
            "output_tokens": self.output_tokens,
            "estimated_cost_usd": round(self.total_cost, 6),
            "daily_budget_usd": settings.openai_daily_budget_usd,
            "rejections": dict(self.rejections),
        }


class RateLimiter:
    def __init__(self) -> None:
        self._hits: dict[str, deque[float]] = {}

    def check(self, user: str) -> None:
        now = time.monotonic()
        window = self._hits.setdefault(user, deque())
        while window and now - window[0] > 60.0:
            window.popleft()
        if len(window) >= settings.openai_requests_per_minute:
            raise OpenAIServiceError("rate_limited")
        window.append(now)


def estimate_cost(input_tokens: int, output_tokens: int) -> float:
    """Uses owner-configured prices; zero prices mean 'unknown', not 'free'."""
    return (
        input_tokens / 1_000_000 * settings.openai_input_usd_per_1m
        + output_tokens / 1_000_000 * settings.openai_output_usd_per_1m
    )


class TranslationService:
    def __init__(self, client: OpenAIVisionClient | None = None) -> None:
        self.sessions = SessionManager()
        self.validator = FrameValidator()
        self.budget = BudgetController()
        self.usage = UsageTracker()
        self.rate_limiter = RateLimiter()
        self.client = client or OpenAIVisionClient()

    def availability(self) -> dict[str, Any]:
        return {
            "enabled": settings.openai_enabled,
            "configured": bool(settings.openai_api_key),
            "authenticated": bool(settings.neurosense_api_token),
            "ready": settings.cloud_ready and self.budget.spent < settings.openai_daily_budget_usd,
            "model": settings.openai_model,
            "prompt_version": "isl-visual-interpretation-v1",
            "daily_budget_usd": settings.openai_daily_budget_usd,
            "estimated_pricing_configured": settings.pricing_configured,
        }

    async def translate(
        self,
        user: str,
        session_id: str,
        frames: list[dict[str, Any]],
        sequence: int,
        expected_sequence: int,
    ) -> dict[str, Any]:
        # Fail before accepting frames or making any provider request. A budget
        # cannot be meaningfully estimated without both configured prices.
        if not settings.openai_enabled:
            raise OpenAIServiceError("cloud_disabled")
        if not settings.openai_api_key:
            raise OpenAIServiceError("missing_credentials")
        if not settings.neurosense_api_token:
            raise OpenAIServiceError("cloud_access_denied")
        if not settings.budget_configured:
            raise OpenAIServiceError("budget_not_authorized")
        if not settings.pricing_configured:
            raise OpenAIServiceError("pricing_not_configured")

        session = self.sessions.get(session_id, user)
        with session.lock:
            # Cancellation or removal may have happened after get().
            self.sessions._check_active(session)
            if sequence != expected_sequence or sequence != session.sequence:
                raise OpenAIServiceError("stale_sequence")
            if session.in_flight:
                raise OpenAIServiceError("session_busy")
            if session.requests >= settings.openai_session_request_limit:
                raise OpenAIServiceError("session_request_limit")
            session.in_flight = True

        try:
            self.rate_limiter.check(user)
            validated = self.validator.validate(frames)
            with session.lock:
                self.sessions._check_active(session)
                if session.frames and validated[0].timestamp_ms <= session.frames[-1].timestamp_ms:
                    raise OpenAIServiceError("out_of_order_frames")
                # Work on an immutable snapshot; commit only after success.
                window = (session.frames + validated)[-settings.openai_max_images_per_request :]
                context = list(session.confirmed_context)

            estimated_input = len(window) * 1200 + 400
            estimated_cost = estimate_cost(estimated_input, settings.openai_max_output_tokens)
            self.budget.reserve(estimated_cost)

            result = await self.client.interpret(
                [(frame.data, frame.mime) for frame in window], context
            )
            actual_cost = estimate_cost(result.input_tokens, result.output_tokens)
            # A completed provider request can be billable even if the user
            # cancelled while it was running, so account for it before discarding.
            self.budget.charge(actual_cost)
            self.usage.record(result, actual_cost)

            with session.lock:
                self.sessions._check_active(session)
                if not isinstance(result.payload, dict):
                    raise OpenAIServiceError("invalid_structured_response")
                payload = dict(result.payload)
                # Trusted backend metadata — model-generated identifiers are ignored.
                payload.update(
                    {
                        "session_id": session.id,
                        "request_id": uuid.uuid4().hex,
                        "sequence": sequence,
                        "source_timestamps_ms": [frame.timestamp_ms for frame in window],
                        "model": result.model,
                        "prompt_version": result.prompt_version,
                        "latency_ms": result.latency_ms,
                        "usage": {
                            "input_tokens": result.input_tokens,
                            "output_tokens": result.output_tokens,
                            "estimated_cost_usd": round(actual_cost, 6),
                        },
                    }
                )
                try:
                    CloudTranslationOut(**payload)
                except ValidationError as exc:
                    raise OpenAIServiceError("invalid_structured_response") from exc
                # Only publish the candidate state once the response can pass
                # the same boundary schema used by the API route.
                session.frames = window
                session.requests += 1
                session.sequence += 1
                session.last_activity = time.monotonic()
                return payload
        finally:
            with session.lock:
                session.in_flight = False


service = TranslationService()
