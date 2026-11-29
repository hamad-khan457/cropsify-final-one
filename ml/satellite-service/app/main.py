"""cropsify-satellite-service — the satellite ML microservice.

Single responsibility: turn a parcel's Sentinel-2 pixels into stressed zones.
Stateless and database-free: everything it needs arrives in the request, and the
Node API stores whatever it returns. Called only by the Node API, with a shared
X-Service-Token, over the private network.

    GET  /health            liveness (open)
    POST /api/v1/analyse    strategy steps 3-6 for one parcel: fetch the passes, then analyse
    POST /api/v1/cluster    DBSCAN alone, over one pass's weak pixels (not called by Node)
"""
from __future__ import annotations

import logging

from fastapi import FastAPI

from app import config
from app.request_id import RequestIdMiddleware, configure_logging
from app.routers import analyse, cluster, health

configure_logging()   # every line carries the request's X-Request-ID

app = FastAPI(title=config.SERVICE_NAME, version=config.SERVICE_VERSION,
              description="Satellite stress-zone analysis for Cropsify.")
app.add_middleware(RequestIdMiddleware)

app.include_router(health.router)
app.include_router(analyse.router, prefix=config.API_PREFIX)
app.include_router(cluster.router, prefix=config.API_PREFIX)
