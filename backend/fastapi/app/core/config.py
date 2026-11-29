"""Configuration read only from environment variables / .env.

Secrets are never committed. `OPENAI_API_KEY` is loaded from the process
environment, which the start script populates from the 0600 credential file.
"""

from __future__ import annotations

import math

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    app_env: str = "local"
    app_debug: bool = False
    secret_key: str = "dev-only-change-me"
    database_url: str = "sqlite:///./neurosense_local.db"
    cors_origins: str = "http://localhost:3000,http://localhost:8080"
    rate_limit_per_minute: int = 60

    # Paid cloud integration — disabled and zero-budget by default.
    openai_api_key: str = ""
    openai_model: str = "gpt-6.2-astra"
    openai_prompt_version: str = "isl-visual-interpretation-v1"
    openai_base_url: str = "https://api.openai.com/v1"
    openai_timeout_seconds: float = 30.0
    openai_max_retries: int = 1
    openai_enabled: bool = False
    openai_daily_budget_usd: float = 0.0
    openai_input_usd_per_1m: float = 0.0
    openai_output_usd_per_1m: float = 0.0
    openai_session_request_limit: int = 20
    openai_requests_per_minute: int = 6
    openai_max_images_per_request: int = 8
    openai_max_image_bytes: int = 1_500_000
    openai_max_payload_bytes: int = 12_000_000
    openai_max_output_tokens: int = 300
    openai_session_duration_seconds: int = 900

    # Open-vocabulary multimodal ISL translation (new default mode).
    # Gemini Flash is used through a swappable provider abstraction; no SDK is
    # required, so the model and endpoint can be replaced via configuration.
    gemini_api_key: str = ""
    gemini_model: str = "gemini-3.1-flash-lite"
    gemini_base_url: str = "https://generativelanguage.googleapis.com/v1beta"
    gemini_enabled: bool = True
    gemini_timeout_seconds: float = 15.0
    gemini_max_frames: int = 6
    gemini_max_image_bytes: int = 1_500_000
    gemini_max_payload_bytes: int = 12_000_000
    gemini_min_confidence: float = 0.70
    open_vocab_default: bool = True

    # Shared token required for cloud endpoints; empty means disabled.
    neurosense_api_token: str = ""

    model_config = SettingsConfigDict(
        env_file=".env", env_file_encoding="utf-8", extra="ignore"
    )

    @property
    def origin_list(self) -> list[str]:
        return [origin.strip() for origin in self.cors_origins.split(",") if origin.strip()]

    @property
    def pricing_configured(self) -> bool:
        return all(
            math.isfinite(price) and price > 0
            for price in (self.openai_input_usd_per_1m, self.openai_output_usd_per_1m)
        )

    @property
    def budget_configured(self) -> bool:
        return math.isfinite(self.openai_daily_budget_usd) and self.openai_daily_budget_usd > 0

    @property
    def cloud_ready(self) -> bool:
        return bool(
            self.openai_enabled and self.openai_api_key and self.neurosense_api_token
            and self.budget_configured and self.pricing_configured
        )

    @property
    def open_vocab_ready(self) -> bool:
        return bool(self.gemini_enabled and self.gemini_api_key)


settings = Settings()
