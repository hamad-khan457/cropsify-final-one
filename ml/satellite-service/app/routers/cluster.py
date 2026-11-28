"""POST /api/v1/cluster — DBSCAN over one pass's weak pixels (strategy step 5)."""
from __future__ import annotations

import logging
import time

from fastapi import APIRouter, Depends

from app.auth import require_service_token
from app.pipeline import dbscan
from app.schemas import ClusterRequest, ClusterResponse

log = logging.getLogger("satellite.cluster")

router = APIRouter(tags=["cluster"], dependencies=[Depends(require_service_token)])


@router.post("/cluster", response_model=ClusterResponse,
             summary="Cluster a pass's weak pixels into stressed zones (DBSCAN)")
def cluster(req: ClusterRequest) -> ClusterResponse:
    started = time.perf_counter()
    out = dbscan.cluster(req.pixels, srid=req.srid, pixel_size=req.pixel_size_m,
                         eps_pixels=req.eps_pixels, min_points=req.min_points)
    log.info("cluster pixels=%d srid=%d clusters=%d noise=%d %.0fms",
             len(req.pixels), req.srid, len(out["clusters"]), out["noise"],
             (time.perf_counter() - started) * 1000)
    return ClusterResponse(**out)
