"""Liveness and the language model's status.

GET /health and GET /api/v1/health take no token (Docker's healthcheck and the Node
API's integrations page poll them) and cost nothing: they read the passage count and
report which model would answer, without calling it. POST /api/v1/llm/check makes one
real, one-token call, so it needs the token.
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import JSONResponse
from sqlalchemy import func, select

from app import config
from app import tables as t
from app.auth import require_service_token
from app.db import get_engine
from app.services import kb_embed, kb_rerank, llm

router = APIRouter(tags=["meta"])


def _health() -> dict:
    try:
        with get_engine().connect() as conn:
            passages = conn.scalar(select(func.count()).select_from(t.kb_chunks))
        status = "ok"
    except Exception as exc:  # noqa: BLE001 - reported, not raised
        passages, status = None, f"unhealthy: database ({type(exc).__name__})"
    return {"status": status, "service": config.SERVICE_NAME, "version": config.SERVICE_VERSION,
            "passages": passages, "embeddings": kb_embed.status(), "rerank": kb_rerank.status(),
            "llm": llm.status()}


def _respond() -> JSONResponse:
    # 503 while the database is unreachable, so Docker's healthcheck - and the backend
    # waiting on it - see the service as not ready. A model that is not configured is
    # not unhealthy: classification and search still work.
    body = _health()
    return JSONResponse(body, status_code=200 if body["status"] == "ok" else 503)


@router.get("/health", include_in_schema=False)
def health_root():
    return _respond()


@router.get(f"{config.API_PREFIX}/health")
def health():
    return _respond()


@router.post(f"{config.API_PREFIX}/llm/check", dependencies=[Depends(require_service_token)],
             summary="One real one-token call to the language model (admin integrations check)")
def llm_check():
    try:
        return {"detail": llm.check(), **llm.status()}
    except llm.LlmError as err:
        raise HTTPException(err.status, {"message": str(err), "code": err.code}) from err
