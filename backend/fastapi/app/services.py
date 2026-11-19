"""Business logic. No inference is performed here — results are stored only
when a real engine produced them, so the API never invents predictions.
"""

from __future__ import annotations

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.db import models as m
from app.schemas import GestureEventIn, MessageIn, PreferenceIn, SessionIn, VisualMemoryIn


def ensure_user(db: Session, user_id: str) -> m.User:
    user = db.get(m.User, user_id)
    if user is None:
        user = m.User(id=user_id)
        db.add(user)
        db.commit()
    return user


def list_preferences(db: Session, user_id: str) -> list[m.Preference]:
    return list(
        db.scalars(
            select(m.Preference).where(m.Preference.user_id == user_id).order_by(m.Preference.key)
        )
    )


def upsert_preference(db: Session, user_id: str, data: PreferenceIn) -> m.Preference:
    ensure_user(db, user_id)
    pref = db.get(m.Preference, (user_id, data.key))
    if pref is None:
        pref = m.Preference(user_id=user_id, key=data.key, value=data.value)
        db.add(pref)
    else:
        pref.value = data.value
    db.commit()
    db.refresh(pref)
    return pref


def delete_preference(db: Session, user_id: str, key: str) -> bool:
    pref = db.get(m.Preference, (user_id, key))
    if pref is None:
        return False
    db.delete(pref)
    db.commit()
    return True


def add_gesture_event(db: Session, user_id: str, data: GestureEventIn) -> m.GestureEvent:
    ensure_user(db, user_id)
    event = m.GestureEvent(
        user_id=user_id,
        label=data.label,
        confidence=data.confidence,
        corrected_label=data.corrected_label,
        source=data.source,
    )
    db.add(event)
    db.commit()
    db.refresh(event)
    return event


def list_gesture_events(db: Session, user_id: str, limit: int = 100) -> list[m.GestureEvent]:
    return list(
        db.scalars(
            select(m.GestureEvent)
            .where(m.GestureEvent.user_id == user_id)
            .order_by(m.GestureEvent.created_at.desc())
            .limit(limit)
        )
    )


def add_memory(db: Session, user_id: str, data: VisualMemoryIn) -> m.VisualMemory:
    ensure_user(db, user_id)
    memory = m.VisualMemory(user_id=user_id, **data.model_dump())
    db.add(memory)
    db.commit()
    db.refresh(memory)
    return memory


def search_memories(
    db: Session, user_id: str, query: str | None = None, limit: int = 100
) -> list[m.VisualMemory]:
    statement = select(m.VisualMemory).where(m.VisualMemory.user_id == user_id)
    if query:
        statement = statement.where(m.VisualMemory.object_name.ilike(f"%{query}%"))
    return list(
        db.scalars(statement.order_by(m.VisualMemory.created_at.desc()).limit(limit))
    )


def delete_memory(db: Session, user_id: str, memory_id: int) -> bool:
    memory = db.get(m.VisualMemory, memory_id)
    if memory is None or memory.user_id != user_id:
        return False
    db.delete(memory)
    db.commit()
    return True


def clear_memories(db: Session, user_id: str) -> int:
    memories = search_memories(db, user_id, limit=100000)
    for memory in memories:
        db.delete(memory)
    db.commit()
    return len(memories)


def create_session(db: Session, user_id: str, data: SessionIn) -> m.ConversationSession:
    ensure_user(db, user_id)
    session = m.ConversationSession(user_id=user_id, title=data.title)
    db.add(session)
    db.commit()
    db.refresh(session)
    return session


def list_sessions(db: Session, user_id: str) -> list[m.ConversationSession]:
    return list(
        db.scalars(
            select(m.ConversationSession)
            .where(m.ConversationSession.user_id == user_id)
            .order_by(m.ConversationSession.created_at.desc())
        )
    )


def get_session(db: Session, user_id: str, session_id: int) -> m.ConversationSession | None:
    session = db.get(m.ConversationSession, session_id)
    if session is None or session.user_id != user_id:
        return None
    return session


def add_message(
    db: Session, user_id: str, session_id: int, data: MessageIn
) -> m.ConversationMessage | None:
    session = get_session(db, user_id, session_id)
    if session is None:
        return None
    message = m.ConversationMessage(session_id=session_id, **data.model_dump())
    db.add(message)
    db.commit()
    db.refresh(message)
    return message


def list_experiments(db: Session) -> list[m.Experiment]:
    return list(db.scalars(select(m.Experiment).order_by(m.Experiment.created_at.desc())))
