"""FastAPI application factory for NeuroSense X."""

from __future__ import annotations

import logging

from fastapi import FastAPI
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from starlette.exceptions import HTTPException as StarletteHTTPException

from app.api.v1.router import router as v1_router
from app.web_isl import router as web_router
from app.core.config import settings
from app.core.errors import http_exception_handler, validation_exception_handler
from app.core.logging import configure_logging
from app.db.base import engine
from app.db.models import Base

configure_logging()
logger = logging.getLogger(__name__)


def create_app() -> FastAPI:
    Base.metadata.create_all(bind=engine)
    application = FastAPI(
        title="NeuroSense X API",
        version="0.1.0",
        description=(
            "Optional backend for NeuroSense X. The core application works "
            "offline; this API stores user-approved history and metadata only. "
            "It never fabricates model predictions."
        ),
        debug=settings.app_debug,
    )
    application.add_middleware(
        CORSMiddleware,
        allow_origins=settings.origin_list,
        allow_credentials=True,
        allow_methods=["*"],
        allow_headers=["*"],
    )
    application.add_exception_handler(StarletteHTTPException, http_exception_handler)
    application.add_exception_handler(RequestValidationError, validation_exception_handler)
    application.include_router(v1_router)
    application.include_router(web_router)
    logger.info("application started", extra={"environment": settings.app_env})
    return application


app = create_app()
