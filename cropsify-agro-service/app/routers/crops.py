"""Crop reference data and FAO growth-stage projection."""
from __future__ import annotations

from datetime import date

from fastapi import APIRouter, Depends, HTTPException, Query

from app.data_loader import Store, get_store
from app.models import Crop, CropCycle, Season
from app.services import calendar as cal

router = APIRouter(prefix="/crops", tags=["crops"])


@router.get("", response_model=list[Crop], summary="List crops")
def list_crops(
    season: Season | None = Query(None, description="Filter by season."),
    category: str | None = Query(None, description="cereal, pulse, oilseed, vegetable, fibre, cash, fodder."),
    max_duration_days: int | None = Query(None, ge=1, description="Typical cycle no longer than this."),
    store: Store = Depends(get_store),
):
    out = list(store.crops.values())
    if season:
        out = [c for c in out if c["season"] == season.value]
    if category:
        out = [c for c in out if c["category"] == category.casefold()]
    if max_duration_days is not None:
        out = [c for c in out
               if c["total_growing_period_days"]["typical"] <= max_duration_days]
    return sorted(out, key=lambda c: c["name_en"])


@router.get("/{crop_id}", response_model=Crop, summary="Get one crop")
def get_crop(crop_id: str, store: Store = Depends(get_store)):
    crop = store.crops.get(crop_id)
    if crop is None:
        raise HTTPException(404, f"unknown crop '{crop_id}'")
    return crop


@router.get("/{crop_id}/cycle", response_model=CropCycle,
            summary="Project the FAO growth stages onto real dates")
def crop_cycle(
    crop_id: str,
    sowing_date: date = Query(..., description="Actual or planned sowing date (YYYY-MM-DD)."),
    store: Store = Depends(get_store),
):
    crop = store.crops.get(crop_id)
    if crop is None:
        raise HTTPException(404, f"unknown crop '{crop_id}'")
    return cal.project_cycle(crop, sowing_date)
