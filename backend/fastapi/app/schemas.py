"""Pydantic request/response schemas at the API boundary."""

from __future__ import annotations

from datetime import datetime

from pydantic import BaseModel, ConfigDict, Field


class ORMModel(BaseModel):
    model_config = ConfigDict(from_attributes=True)


class PreferenceIn(BaseModel):
    key: str = Field(min_length=1, max_length=80)
    value: str = Field(max_length=10000)


class PreferenceOut(ORMModel):
    key: str
    value: str
    updated_at: datetime


class GestureEventIn(BaseModel):
    label: str = Field(min_length=1, max_length=80)
    confidence: float = Field(ge=0.0, le=1.0)
    corrected_label: str | None = Field(default=None, max_length=80)
    source: str = Field(default="gesturemind", max_length=40)


class GestureEventOut(ORMModel):
    id: int
    label: str
    confidence: float
    corrected_label: str | None
    created_at: datetime


class VisualMemoryIn(BaseModel):
    object_name: str = Field(min_length=1, max_length=120)
    relative_position: str | None = Field(default=None, max_length=120)
    confidence: float = Field(ge=0.0, le=1.0)
    note: str | None = Field(default=None, max_length=2000)


class VisualMemoryOut(ORMModel):
    id: int
    object_name: str
    relative_position: str | None
    confidence: float
    note: str | None
    created_at: datetime


class SessionIn(BaseModel):
    title: str = Field(default="Conversation", max_length=160)


class MessageIn(BaseModel):
    sender: str = Field(pattern="^(blind_user|non_speaking_user)$")
    channel: str = Field(pattern="^(speech|gesture|text)$")
    text: str = Field(min_length=1, max_length=5000)
    confidence: float | None = Field(default=None, ge=0.0, le=1.0)
    confirmed: bool = False


class MessageOut(ORMModel):
    id: int
    sender: str
    channel: str
    text: str
    confidence: float | None
    confirmed: bool
    created_at: datetime


class SessionOut(ORMModel):
    id: int
    title: str
    created_at: datetime
    messages: list[MessageOut]


class ExperimentOut(ORMModel):
    id: int
    name: str
    config_path: str
    status: str
    accuracy: float | None
    macro_f1: float | None
    created_at: datetime


class HealthOut(BaseModel):
    status: str
    environment: str
    version: str
