"""Version 1 API routes.

Note on identity: `X-User-Id` is a development placeholder for scoping data.
It is NOT authentication. Production deployments must replace it with a real
auth provider before handling sensitive data.
"""

from __future__ import annotations

import time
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
