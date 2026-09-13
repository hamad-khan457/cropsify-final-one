"""Agro-ecological zones, districts, and parcel -> zone resolution."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Query

from app.data_loader import Store, get_store
from app.models import (District, NationalZone, PunjabZone, SuitabilityRow,
                        ZoneLayer, ZoneResolution)
from app.services import zones as zone_svc

router = APIRouter(prefix="/zones", tags=["zones"])


@router.get("", summary="List zones (both layers)")
def list_zones(
    layer: ZoneLayer | None = Query(None, description="Restrict to one layer."),
    province: str | None = Query(None, description="Only zones covering this province."),
    store: Store = Depends(get_store),
):
    out: dict[str, list] = {"national": [], "punjab": []}
    if layer in (None, ZoneLayer.national):
        national = list(store.national_zones.values())
        if province:
            national = [z for z in national
                        if province.casefold() in (p.casefold() for p in z["provinces"])]
        out["national"] = national
    if layer in (None, ZoneLayer.punjab):
        if province and province.casefold() != "punjab":
            out["punjab"] = []
        else:
            out["punjab"] = list(store.punjab_zones.values())
    return out


@router.get("/resolve", response_model=ZoneResolution,
            summary="Resolve a parcel to its zones")
def resolve_zone(
    district: str | None = Query(None, description="District name, e.g. 'Okara'."),
    lat: float | None = Query(None, ge=23.0, le=37.5),
    lon: float | None = Query(None, ge=60.0, le=78.0),
    store: Store = Depends(get_store),
):
    try:
        return zone_svc.resolve(store, district=district, lat=lat, lon=lon)
    except LookupError as exc:
        raise HTTPException(404 if district else 400, str(exc)) from exc


@router.get("/districts", response_model=list[District], summary="List districts")
def list_districts(
    province: str | None = Query(None),
    store: Store = Depends(get_store),
):
    out = list(store.districts.values())
    if province:
        out = [d for d in out if d["province"].casefold() == province.casefold()]
    return sorted(out, key=lambda d: d["name"])


@router.get("/{zone_id}", summary="Get one zone")
def get_zone(zone_id: str, store: Store = Depends(get_store)):
    zone = store.zone(zone_id)
    if zone is None:
        raise HTTPException(404, f"unknown zone '{zone_id}'")
    layer = store.zone_layer(zone_id)
    model = NationalZone if layer == "national" else PunjabZone
    payload = model.model_validate(zone).model_dump()
    payload["layer"] = layer
    if layer == "national":
        payload["punjab_subzones"] = [
            {"id": z["id"], "name": z["name"]}
            for z in store.punjab_zones.values()
            if z["parent_national_zone"] == zone_id
        ]
    return payload


@router.get("/{zone_id}/crops", response_model=list[SuitabilityRow],
            summary="Crops screened for one zone")
def zone_crops(
    zone_id: str,
    min_score: float = Query(0.0, ge=0.0, le=1.0),
    store: Store = Depends(get_store),
):
    if store.zone(zone_id) is None:
        raise HTTPException(404, f"unknown zone '{zone_id}'")
    rows = [r for r in store.suitability_for_zone(zone_id) if r["score"] >= min_score]
    return sorted(rows, key=lambda r: -r["score"])
