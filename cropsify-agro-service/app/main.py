"""Cropsify agro-zone & crop-cycle service.

A reference API that answers, for any parcel in Pakistan:
  - which agro-ecological zone(s) it sits in (national AEZ + Punjab sub-zone)
  - which crops are feasible there, and why
  - when each of those crops is sown, grown and harvested in that province
  - how long each crop's FAO growth stages run, projected onto real dates

It is stage 1 of the Cropsify crop planner: the feasibility screen that hands a
short list to the yield/revenue ranking step.

The reference data lives in PostgreSQL. The /admin endpoints - protected by a
service token and called only by the Node gateway - edit it with an audit trail.
"""
from __future__ import annotations

import logging
import threading
from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import RedirectResponse

from app.config import API_PREFIX, CORS_ORIGINS, KB_EMBED_WARMUP, SERVICE_NAME, SERVICE_VERSION
from app.data_loader import DataIntegrityError, get_store
from app.models import HealthResponse
from app.routers import (admin, admin_training, calendar, crops, filter as filter_router, kb,
                         nlp, prices, recommend, zones)
from app.services import kb_embed, wheat_model

logging.basicConfig(level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")
log = logging.getLogger(SERVICE_NAME)


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Fail fast: load and cross-validate every dataset before serving traffic.
    store = get_store()
    # Read the Pakistani backtest's verdict now, so a missing file warns at boot.
    decision = wheat_model.load_decision()
    if decision:
        cal = decision["calibration"]
        log.info("wheat: enable_model=%s, trend calibration %s", decision["enable_model"],
                 f"from {cal['years_used'][0]}-{cal['years_used'][-1]}" if cal else "absent")
    log.info("%s %s ready - %s", SERVICE_NAME, SERVICE_VERSION, store.counts())
    # Load the embedding model now, off the request path, not on the first question
    # (a search arriving meanwhile waits for it).
    if KB_EMBED_WARMUP:
        threading.Thread(target=_warm_embeddings, name="kb-embed-warmup", daemon=True).start()
    yield


def _warm_embeddings() -> None:
    try:
        kb_embed.encoder()
    except kb_embed.EmbeddingsUnavailable:
        pass  # logged by kb_embed; search stays full-text


app = FastAPI(
    title="Cropsify Agro-Zone & Crop-Cycle Service",
    description=__doc__,
    version=SERVICE_VERSION,
    lifespan=lifespan,
    docs_url="/docs",
    redoc_url="/redoc",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=CORS_ORIGINS,
    allow_credentials=False,
    allow_methods=["GET", "POST"],
    allow_headers=["*"],
)

app.include_router(zones.router, prefix=API_PREFIX)
app.include_router(crops.router, prefix=API_PREFIX)
app.include_router(calendar.router, prefix=API_PREFIX)
app.include_router(filter_router.router, prefix=API_PREFIX)
app.include_router(recommend.router, prefix=API_PREFIX)
app.include_router(prices.router, prefix=API_PREFIX)
app.include_router(kb.router, prefix=API_PREFIX)
app.include_router(nlp.router, prefix=API_PREFIX)
app.include_router(admin.router, prefix=API_PREFIX)
app.include_router(admin_training.router, prefix=API_PREFIX)


@app.get("/", include_in_schema=False)
def root():
    return RedirectResponse("/docs")


@app.get(f"{API_PREFIX}/health", response_model=HealthResponse, tags=["meta"])
def health():
    try:
        store = get_store()
    except DataIntegrityError as exc:
        return HealthResponse(status=f"unhealthy: {exc}", service=SERVICE_NAME,
                              version=SERVICE_VERSION, datasets={})
    # A wheat model that will not load degrades wheat to the 4-year average; it is
    # reported here, not fatal - every other crop is unaffected.
    return HealthResponse(status="ok", service=SERVICE_NAME,
                          version=SERVICE_VERSION, datasets=store.counts(),
                          wheat_model=wheat_model.status())


@app.get(f"{API_PREFIX}/sources", tags=["meta"],
         summary="Where every dataset in this service came from")
def sources():
    store = get_store()
    return store.meta
