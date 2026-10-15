"""Liveness. Open, so Docker's HEALTHCHECK and the Node API can probe it without a token."""
from __future__ import annotations

from fastapi import APIRouter

from app import config
from app.imagery import providers
from app.pipeline import dbscan
from app.schemas import HealthResponse

router = APIRouter(tags=["health"])


@router.get("/health", response_model=HealthResponse)
def health() -> HealthResponse:
    choice = providers.choose()
    return HealthResponse(status="ok", service=config.SERVICE_NAME,
                          version=config.SERVICE_VERSION, model_version=dbscan.MODEL_VERSION,
                          imagery_provider=choice.name, imagery_configured=choice.configured,
                          imagery_reason=choice.reason)
