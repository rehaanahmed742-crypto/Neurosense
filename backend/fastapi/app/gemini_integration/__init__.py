"""Open-vocabulary multimodal ISL translation (new default mode).

The provider is intentionally isolated behind a small protocol so Gemini Flash
can be swapped for another multimodal endpoint without touching the API layer.
"""

from app.gemini_integration.service import service

__all__ = ["service"]
