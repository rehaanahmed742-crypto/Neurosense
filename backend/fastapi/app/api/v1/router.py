"""Version 1 API routes.

Note on identity: `X-User-Id` is a development placeholder for scoping data.
It is NOT authentication. Production deployments must replace it with a real
auth provider before handling sensitive data.
"""

from __future__ import annotations

import base64
import binascii
import time
from typing import Any
from collections import defaultdict, deque

from fastapi import APIRouter, Depends, Header, HTTPException, Query, status
from sqlalchemy.orm import Session

from app import services
from app.core.config import settings
from app.db.base import get_db
from app.schemas import (
    ExperimentOut,
    GestureEventIn,
    GestureEventOut,
    HealthOut,
    MessageIn,
    MessageOut,
    PreferenceIn,
    PreferenceOut,
    SessionIn,
    SessionOut,
    VisualMemoryIn,
    VisualMemoryOut,
)

router = APIRouter(prefix="/v1")

_hits: dict[str, deque[float]] = defaultdict(deque)


def current_user(x_user_id: str = Header(min_length=1, max_length=64)) -> str:
    return x_user_id


def rate_limited(user: str = Depends(current_user)) -> str:
    now = time.monotonic()
    window = _hits[user]
    while window and now - window[0] > 60.0:
        window.popleft()
    if len(window) >= settings.rate_limit_per_minute:
        raise HTTPException(status_code=429, detail="rate limit exceeded")
    window.append(now)
    return user


@router.get("/health", response_model=HealthOut, tags=["system"])
def health() -> HealthOut:
    return HealthOut(status="ok", environment=settings.app_env, version="0.1.0")


@router.get("/preferences", response_model=list[PreferenceOut], tags=["preferences"])
def get_preferences(
    user: str = Depends(rate_limited), db: Session = Depends(get_db)
) -> list[PreferenceOut]:
    return services.list_preferences(db, user)


@router.put("/preferences", response_model=PreferenceOut, tags=["preferences"])
def put_preference(
    data: PreferenceIn, user: str = Depends(rate_limited), db: Session = Depends(get_db)
) -> PreferenceOut:
    return services.upsert_preference(db, user, data)


@router.delete("/preferences/{key}", status_code=status.HTTP_204_NO_CONTENT, tags=["preferences"])
def remove_preference(
    key: str, user: str = Depends(rate_limited), db: Session = Depends(get_db)
) -> None:
    if not services.delete_preference(db, user, key):
        raise HTTPException(status_code=404, detail="preference not found")


@router.post(
    "/gestures/events", response_model=GestureEventOut, status_code=status.HTTP_201_CREATED,
    tags=["gesturemind"],
)
def post_gesture_event(
    data: GestureEventIn, user: str = Depends(rate_limited), db: Session = Depends(get_db)
) -> GestureEventOut:
    return services.add_gesture_event(db, user, data)


@router.get("/gestures/events", response_model=list[GestureEventOut], tags=["gesturemind"])
def get_gesture_events(
    limit: int = Query(default=100, ge=1, le=500),
    user: str = Depends(rate_limited),
    db: Session = Depends(get_db),
) -> list[GestureEventOut]:
    return services.list_gesture_events(db, user, limit)


@router.post(
    "/gestures/recognize", tags=["gesturemind"],
    description="Reserved for real inference. Never returns a fabricated prediction.",
)
def recognize_gesture() -> None:
    raise HTTPException(
        status_code=501,
        detail=(
            "No inference model is configured on this server. "
            "Recognition must be performed by a real exported model; "
            "the API will not invent predictions."
        ),
    )


@router.post(
    "/memory/observations", response_model=VisualMemoryOut,
    status_code=status.HTTP_201_CREATED, tags=["visualmemory"],
)
def post_memory(
    data: VisualMemoryIn, user: str = Depends(rate_limited), db: Session = Depends(get_db)
) -> VisualMemoryOut:
    return services.add_memory(db, user, data)


@router.get("/memory/observations", response_model=list[VisualMemoryOut], tags=["visualmemory"])
def search_memory(
    query: str | None = Query(default=None, max_length=120),
    limit: int = Query(default=100, ge=1, le=500),
    user: str = Depends(rate_limited),
    db: Session = Depends(get_db),
) -> list[VisualMemoryOut]:
    return services.search_memories(db, user, query, limit)


@router.delete(
    "/memory/observations/{memory_id}", status_code=status.HTTP_204_NO_CONTENT,
    tags=["visualmemory"],
)
def delete_memory(
    memory_id: int, user: str = Depends(rate_limited), db: Session = Depends(get_db)
) -> None:
    if not services.delete_memory(db, user, memory_id):
        raise HTTPException(status_code=404, detail="observation not found")


@router.delete(
    "/memory/observations", status_code=status.HTTP_200_OK, tags=["visualmemory"]
)
def clear_memory(
    user: str = Depends(rate_limited), db: Session = Depends(get_db)
) -> dict[str, int]:
    return {"deleted": services.clear_memories(db, user)}


@router.post(
    "/conversations", response_model=SessionOut, status_code=status.HTTP_201_CREATED,
    tags=["sharedcontext"],
)
def post_session(
    data: SessionIn, user: str = Depends(rate_limited), db: Session = Depends(get_db)
) -> SessionOut:
    return services.create_session(db, user, data)


@router.get("/conversations", response_model=list[SessionOut], tags=["sharedcontext"])
def get_sessions(
    user: str = Depends(rate_limited), db: Session = Depends(get_db)
) -> list[SessionOut]:
    return services.list_sessions(db, user)


@router.get("/conversations/{session_id}", response_model=SessionOut, tags=["sharedcontext"])
def get_session(
    session_id: int, user: str = Depends(rate_limited), db: Session = Depends(get_db)
) -> SessionOut:
    session = services.get_session(db, user, session_id)
    if session is None:
        raise HTTPException(status_code=404, detail="conversation not found")
    return session


@router.post(
    "/conversations/{session_id}/messages", response_model=MessageOut,
    status_code=status.HTTP_201_CREATED, tags=["sharedcontext"],
)
def post_message(
    session_id: int, data: MessageIn,
    user: str = Depends(rate_limited), db: Session = Depends(get_db),
) -> MessageOut:
    message = services.add_message(db, user, session_id, data)
    if message is None:
        raise HTTPException(status_code=404, detail="conversation not found")
    return message


@router.get("/experiments", response_model=list[ExperimentOut], tags=["research"])
def get_experiments(
    _user: str = Depends(rate_limited), db: Session = Depends(get_db)
) -> list[ExperimentOut]:
    """Experiment records are created only by real training runs."""
    return services.list_experiments(db)


# ---- Experimental cloud ISL interpretation (Phase 4) ----

from fastapi import Header  # noqa: E402
from app.gemini_integration.service import service as open_vocab_service  # noqa: E402
from app.gemini_integration.provider import VisionServiceError  # noqa: E402
from app.openai_integration import isl_translation as cloud  # noqa: E402
from app.openai_integration.openai_client import OpenAIServiceError  # noqa: E402
from app.vision_integration.client import (  # noqa: E402
    VisionError,
    client as vision_client,
)
from app.schemas import (  # noqa: E402
    CloudAvailabilityOut,
    CloudFrameIn,
    CloudSessionOut,
    CloudTranslateIn,
    CloudTranslationOut,
    CloudUsageOut,
    OpenVocabAvailabilityOut,
    OpenVocabTranslateIn,
    OpenVocabTranslationOut,
    VisionDescribeIn,
    VisionDescribeOut,
    VisionReadIn,
    VisionReadOut,
)


def cloud_user(
    x_user_id: str = Header(min_length=1, max_length=64),
    x_neurosense_token: str = Header(default="", max_length=200),
) -> str:
    """Cloud endpoints require a shared token so anonymous users cannot spend credits."""
    if (
        not settings.neurosense_api_token
        or x_neurosense_token != settings.neurosense_api_token
    ):
        raise HTTPException(status_code=401, detail="cloud_access_denied")
    return x_user_id


def _cloud_error(exc: OpenAIServiceError) -> HTTPException:
    status = {
        "session_not_found": 404,
        "session_cancelled": 409,
        "session_busy": 409,
        "session_expired": 410,
        "budget_not_authorized": 403,
        "budget_exhausted": 403,
        "cloud_disabled": 403,
        "cloud_access_denied": 401,
        "missing_credentials": 503,
        "pricing_not_configured": 503,
        "rate_limited": 429,
        "invalid_credentials": 401,
        "consent_required": 403,
    }.get(exc.code, 422)
    return HTTPException(status_code=status, detail=exc.code)


@router.get("/cloud/health", tags=["gesturemind-cloud"])
def cloud_health() -> dict[str, str]:
    """Public liveness only; never reveals credentials or usage."""
    return {"status": "ok", "engine": "cloud", "experimental": "true"}


@router.get(
    "/cloud/availability", response_model=CloudAvailabilityOut, tags=["gesturemind-cloud"]
)
def cloud_availability(_user: str = Depends(cloud_user)) -> CloudAvailabilityOut:
    data = cloud.service.availability()
    return CloudAvailabilityOut(**data)


@router.post(
    "/cloud/sessions", response_model=CloudSessionOut,
    status_code=status.HTTP_201_CREATED, tags=["gesturemind-cloud"],
)
def start_cloud_session(user: str = Depends(cloud_user)) -> CloudSessionOut:
    session = cloud.service.sessions.start(user)
    return CloudSessionOut(
        session_id=session.id, user=session.user, created_at=session.created_at, sequence=0
    )


@router.post(
    "/cloud/translate", response_model=CloudTranslationOut, tags=["gesturemind-cloud"],
    description="Experimental visual interpretation of an ordered signing sequence. Never a guaranteed translation.",
)
async def translate_cloud(
    data: CloudTranslateIn, user: str = Depends(cloud_user)
) -> CloudTranslationOut:
    if not data.consent:
        raise _cloud_error(OpenAIServiceError("consent_required"))
    try:
        payload = await cloud.service.translate(
            user,
            data.session_id,
            [frame.model_dump() for frame in data.frames],
            data.sequence,
            data.expected_sequence,
        )
    except OpenAIServiceError as exc:
        cloud.service.usage.reject(exc.code)
        raise _cloud_error(exc)
    return CloudTranslationOut(**payload)


@router.post("/cloud/sessions/{session_id}/cancel", tags=["gesturemind-cloud"])
def cancel_cloud_session(session_id: str, user: str = Depends(cloud_user)) -> dict[str, bool]:
    return {"cancelled": cloud.service.sessions.cancel(session_id, user)}


@router.post("/cloud/sessions/{session_id}/confirm", tags=["gesturemind-cloud"])
def confirm_cloud_session(
    session_id: str, text: str, user: str = Depends(cloud_user)
) -> dict[str, bool]:
    try:
        cloud.service.sessions.confirm(session_id, user, text)
    except OpenAIServiceError as exc:
        raise _cloud_error(exc)
    return {"confirmed": True}


@router.delete("/cloud/sessions/{session_id}", tags=["gesturemind-cloud"])
def stop_cloud_session(session_id: str, user: str = Depends(cloud_user)) -> dict[str, bool]:
    return {"stopped": cloud.service.sessions.stop(session_id, user)}


@router.get("/cloud/usage", response_model=CloudUsageOut, tags=["gesturemind-cloud"])
def cloud_usage(user: str = Depends(cloud_user)) -> CloudUsageOut:
    return CloudUsageOut(**cloud.service.usage.snapshot())


# ---- Open-vocabulary multimodal ISL translation (new default mode) ----


def _open_vocab_error(exc: VisionServiceError) -> HTTPException:
    code = {
        "missing_credentials": 503,
        "invalid_credentials": 401,
        "model_not_found": 503,
        "rate_limited": 429,
        "provider_error": 502,
        "network_failure": 504,
        "request_failure": 502,
        "invalid_structured_response": 502,
        "empty_response": 502,
        "unknown_provider": 503,
        "payload_too_large": 413,
        "image_too_large": 413,
    }.get(exc.code, 422)
    return HTTPException(status_code=code, detail=exc.code)


@router.get(
    "/isl/availability",
    response_model=OpenVocabAvailabilityOut,
    tags=["gesturemind-open-vocab"],
)
def isl_availability() -> OpenVocabAvailabilityOut:
    """Public capability info: never reveals credentials or usage."""
    return OpenVocabAvailabilityOut(**open_vocab_service.availability())


@router.post(
    "/isl/translate",
    response_model=OpenVocabTranslationOut,
    tags=["gesturemind-open-vocab"],
    description="Open-vocabulary ISL translation from keyframes. Draft only; never guaranteed.",
)
async def translate_open_vocab(
    data: OpenVocabTranslateIn, user: str = Depends(rate_limited)
) -> OpenVocabTranslationOut:
    # Open-vocab is the default mode, so it uses the standard per-user rate
    # limit instead of the opt-in cloud token. The provider key stays server-side.
    if not settings.open_vocab_ready:
        raise HTTPException(status_code=503, detail="open_vocab_not_configured")
    try:
        payload = await open_vocab_service.translate(
            [frame.model_dump() for frame in data.frames], data.previous_english
        )
    except VisionServiceError as exc:
        raise _open_vocab_error(exc)
    return OpenVocabTranslationOut(**payload)


# ---- SafePath vision: scene description and document reading ----


def _vision_error(exc: VisionError) -> HTTPException:
    code = {
        "missing_credentials": 503,
        "invalid_credentials": 401,
        "rate_limited": 429,
        "model_not_found": 503,
        "network_failure": 504,
        "empty_image": 422,
        "invalid_image": 422,
        "invalid_response": 502,
        "empty_response": 502,
    }.get(exc.code, 502)
    return HTTPException(status_code=code, detail=exc.code)


def _vision_images(frames: list[dict[str, Any]]) -> list[tuple[bytes, str]]:
    images: list[tuple[bytes, str]] = []
    for frame in frames:
        try:
            data = base64.b64decode(frame.get("data") or "", validate=True)
        except (binascii.Error, TypeError, ValueError) as exc:
            raise VisionError("invalid_image") from exc
        if not data:
            raise VisionError("empty_image")
        images.append((data, frame.get("mime") or "image/jpeg"))
    return images


@router.post(
    "/vision/describe",
    response_model=VisionDescribeOut,
    tags=["safepath-vision"],
    description="Describe visible surroundings and hazards for a blind user. Draft only.",
)
async def vision_describe(
    data: VisionDescribeIn, user: str = Depends(rate_limited)
) -> VisionDescribeOut:
    if not settings.open_vocab_ready:
        raise HTTPException(status_code=503, detail="open_vocab_not_configured")
    try:
        result = await vision_client.describe(
            _vision_images([frame.model_dump() for frame in data.frames]), data.hint
        )
    except VisionError as exc:
        raise _vision_error(exc)
    return VisionDescribeOut(**result)


@router.post(
    "/vision/read",
    response_model=VisionReadOut,
    tags=["safepath-vision"],
    description="Read every visible word from a document image. Draft only.",
)
async def vision_read(
    data: VisionReadIn, user: str = Depends(rate_limited)
) -> VisionReadOut:
    if not settings.open_vocab_ready:
        raise HTTPException(status_code=503, detail="open_vocab_not_configured")
    try:
        result = await vision_client.read(
            _vision_images([data.image.model_dump()])
        )
    except VisionError as exc:
        raise _vision_error(exc)
    return VisionReadOut(**result)
