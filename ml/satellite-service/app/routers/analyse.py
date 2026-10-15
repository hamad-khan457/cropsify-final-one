"""POST /api/v1/analyse — strategy steps 3-6 for one parcel.

With `window`, this service fetches the Sentinel-2 passes itself (step 3's
imagery) and then analyses them. With `passes`, the caller has the imagery
already — the Node API's tests feed synthetic passes this way.
"""
from __future__ import annotations

import logging
import time

from fastapi import APIRouter, Depends, HTTPException

from app.auth import require_service_token
from app.imagery import providers
from app.imagery.common import ProviderError, pixel_size_for
from app.pipeline import analyse, dbscan
from app.schemas import AnalyseRequest, AnalyseResponse

log = logging.getLogger("satellite.analyse")

router = APIRouter(tags=["analyse"], dependencies=[Depends(require_service_token)])


def imagery_provider():
    """The configured imagery source. One function, so the tests can stand in for
    the network. Raises 503 with the reason when no provider can run."""
    choice = providers.choose()
    if not choice.configured:
        raise HTTPException(503, f"Imagery provider not available: {choice.reason}")
    return providers.provider_for(choice)


@router.post("/analyse", response_model=AnalyseResponse,
             summary="Steps 3-6: fetch or take the passes, then weak pixels, DBSCAN zones, comparison")
def analyse_parcel(req: AnalyseRequest) -> AnalyseResponse:
    started = time.perf_counter()
    p = req.parcel
    # 10 m (Sentinel-2's native red and NIR) unless the parcel would exceed what
    # one Earth Engine response can carry; decided from the untrimmed area.
    pixel_size = req.pixel_size_m or pixel_size_for(p.full_area_m2 or p.area_m2)

    if req.window is not None:
        provider = imagery_provider()
        try:
            scenes = provider.fetch_scenes(ring=p.ring, srid=p.srid, pixel_size=pixel_size,
                                           since=req.window.since, until=req.window.until)
        except ProviderError as exc:
            log.warning("imagery failed srid=%d: %s", p.srid, exc)
            # 502: the service is fine, the imagery source behind it is not. The
            # Node API marks the parcel `retry` and stores this text as last_error.
            raise HTTPException(502, f"Imagery provider failed: {exc}") from exc
        passes = [{"acquired_on": s["acquired_on"], "acquired_at": s["acquired_at"].isoformat(),
                   "image_ids": s["image_ids"], "pixels": s["pixels"]} for s in scenes]
        source = provider.name
    else:
        passes = [x.model_dump() for x in req.passes]
        source = "supplied"
    fetched = time.perf_counter()

    results = analyse.analyse_parcel(
        passes, ring=p.ring, area_m2=p.area_m2, srid=p.srid, pixel_size=pixel_size,
        previous=req.previous.model_dump() if req.previous else None,
    )
    log.info("analyse source=%s passes=%d usable=%d zones=%d confirmed=%d srid=%d fetch=%.0fms analyse=%.0fms",
             source, len(results), sum(1 for r in results if r["step3"]["status"] == "usable"),
             sum(len(r["zones"]) for r in results),
             sum(1 for r in results for z in r["zones"] if z["confirmed"]),
             p.srid, (fetched - started) * 1000, (time.perf_counter() - fetched) * 1000)
    return AnalyseResponse(model_version=dbscan.MODEL_VERSION, provider=source, pixel_size_m=pixel_size,
                           passes=results)
