"""The filter endpoint: parcel in, ranked shortlist of feasible crops out."""
from __future__ import annotations

from datetime import date

from fastapi import APIRouter, Depends, HTTPException, Query

from app.data_loader import Store, get_store
from app.models import FilterRequest, FilterResponse, IrrigationSource, Season
from app.services import filters

router = APIRouter(tags=["filter"])


def has_location(req: FilterRequest) -> bool:
    return bool(req.district or req.zone_id or req.boundary
                or (req.lat is not None and req.lon is not None))


@router.post("/filter", response_model=FilterResponse,
             summary="Filter crops for a parcel (full request body)")
def filter_crops(req: FilterRequest, store: Store = Depends(get_store)):
    if not has_location(req):
        raise HTTPException(422, "supply one of: district, zone_id, boundary, or lat+lon")
    try:
        return filters.run(store, req)
    except LookupError as exc:
        raise HTTPException(404, str(exc)) from exc


@router.get("/filter", response_model=FilterResponse,
            summary="Filter crops for a parcel (query-string form; no boundary)")
def filter_crops_get(
    district: str | None = Query(None),
    lat: float | None = Query(None, ge=23.0, le=37.5),
    lon: float | None = Query(None, ge=60.0, le=78.0),
    zone_id: str | None = Query(None),
    season: Season | None = Query(None),
    sowing_month: int | None = Query(None, ge=1, le=12),
    sowing_within_days: int | None = Query(None, ge=1, le=365),
    reference_date: date | None = Query(None),
    max_duration_days: int | None = Query(None, ge=1),
    min_score: float = Query(0.4, ge=0.0, le=1.0),
    soil_texture: str | None = Query(None),
    soil_ph: float | None = Query(None, ge=0.0, le=14.0),
    soil_ec_ds_m: float | None = Query(None, ge=0.0),
    available_water_mm: float | None = Query(None, ge=0.0),
    irrigation: IrrigationSource | None = Query(None),
    previous_crops: list[str] = Query([]),
    limit: int = Query(15, ge=1, le=100),
    store: Store = Depends(get_store),
):
    req = FilterRequest(
        district=district, lat=lat, lon=lon, zone_id=zone_id, season=season,
        sowing_month=sowing_month, sowing_within_days=sowing_within_days,
        reference_date=reference_date, max_duration_days=max_duration_days,
        min_score=min_score, soil_texture=soil_texture, soil_ph=soil_ph,
        soil_ec_ds_m=soil_ec_ds_m, available_water_mm=available_water_mm,
        irrigation=irrigation, previous_crops=previous_crops, limit=limit,
    )
    return filter_crops(req, store)
