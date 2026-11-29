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


# ---- Experimental OpenAI cloud ISL interpretation ----

class CloudSessionOut(BaseModel):
    session_id: str
    user: str
    created_at: float
    sequence: int


class CloudFrameIn(BaseModel):
    data: str = Field(min_length=1, max_length=2_500_000)
    mime: str = Field(default="image/jpeg", pattern="^image/(jpeg|png|webp)$")
    timestamp_ms: int = Field(ge=0)


class CloudTranslateIn(BaseModel):
    session_id: str = Field(min_length=1, max_length=64)
    sequence: int = Field(ge=0)
    expected_sequence: int = Field(ge=0)
    frames: list[CloudFrameIn] = Field(min_length=1, max_length=8)
    consent: bool = False


class CloudTranslationOut(BaseModel):
    status: str
    english_translation: str
    recognized_signs: list[str]
    uncertain_segments: list[str]
    needs_more_context: bool
    clarification_message: str
    session_id: str
    request_id: str
    sequence: int
    source_timestamps_ms: list[int]
    model: str
    prompt_version: str
    latency_ms: int
    usage: dict[str, float | int]


class CloudAvailabilityOut(BaseModel):
    enabled: bool
    configured: bool
    authenticated: bool
    ready: bool
    model: str
    prompt_version: str
    daily_budget_usd: float
    estimated_pricing_configured: bool


class CloudUsageOut(BaseModel):
    requests: int
    input_tokens: int
    output_tokens: int
    estimated_cost_usd: float
    daily_budget_usd: float
    rejections: dict[str, int]


# ---- Open-vocabulary multimodal ISL translation (new default mode) ----

class OpenVocabTranslateIn(BaseModel):
    """Keyframes from one signing window, plus up to two confirmed sentences."""

    frames: list[CloudFrameIn] = Field(min_length=1, max_length=6)
    previous_english: list[str] = Field(default_factory=list, max_length=2)


class OpenVocabTranslationOut(BaseModel):
    is_signing: bool
    glosses: list[str]
    english: str
    confidence: float
    accepted: bool
    status: str
    reason: str
    model: str
    prompt_version: str
    latency_ms: int


class OpenVocabAvailabilityOut(BaseModel):
    default_mode: str
    open_vocab_ready: bool
    model: str
    prompt_version: str
    min_confidence: float
    offline_model: str


# ---- SafePath multimodal vision (scene description / document reading) ----

class VisionImageIn(BaseModel):
    data: str = Field(min_length=1, max_length=2_500_000)
    mime: str = Field(default="image/jpeg", pattern="^image/(jpeg|png|webp)$")


class VisionDescribeIn(BaseModel):
    frames: list[VisionImageIn] = Field(min_length=1, max_length=4)
    hint: str = Field(default="", max_length=200)


class VisionDescribeOut(BaseModel):
    description: str
    hazards: list[str]
    is_safe: bool


class VisionReadIn(BaseModel):
    image: VisionImageIn


class VisionReadOut(BaseModel):
    text: str
