"""Crop reference data and FAO growth-stage projection."""
from __future__ import annotations

from datetime import date

from fastapi import APIRouter, Depends, HTTPException, Query

from app.data_loader import Store, get_store
from app.models import ActivityTemplate, Crop, CropCycle, Season
from app.services import calendar as cal

router = APIRouter(prefix="/crops", tags=["crops"])

# The province whose guides are lent to provinces with none of their own: it has
# the most transcribed guides, and the sowing dates still come from the asking
# province's own calendar.
FALLBACK_PROVINCE = "Punjab"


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


@router.get("/{crop_id}/activities", response_model=ActivityTemplate,
            summary="The crop's season steps for a province (404 when there is none)")
def crop_activities(
    crop_id: str,
    province: str = Query(..., min_length=1, description="Province name, e.g. Punjab."),
    water_regime: str = Query("irrigated", pattern="^(irrigated|rainfed)$"),
    fallback: bool = Query(False, description="With no guide for this province, lend the "
                                              f"{FALLBACK_PROVINCE} guide for the same crop, "
                                              "marked with `fallback_for`."),
    sowing_from: int | None = Query(None, ge=1, le=12,
                                    description="First month of the plan's sowing window."),
    sowing_to: int | None = Query(None, ge=1, le=12,
                                  description="Last month of the window (may wrap past December); "
                                              "defaults to sowing_from."),
    store: Store = Depends(get_store),
):
    """404 is an answer, not a failure: no guide transcribed yet for this crop and
    province, and the plan generator falls back to its generic schedule."""
    if crop_id not in store.crops:
        raise HTTPException(404, f"unknown crop '{crop_id}'")
    tpl = store.activity_template_for(crop_id, province, water_regime,
                                      fallback_province=FALLBACK_PROVINCE if fallback else None,
                                      sowing_months=_months(sowing_from, sowing_to))
    if tpl is None:
        raise HTTPException(404, f"no activity template for '{crop_id}' in {province} ({water_regime})")
    return tpl


def _months(first: int | None, last: int | None) -> set[int] | None:
    """The months from `first` to `last`, wrapping past December (11-1 is Nov, Dec, Jan)."""
    if first is None:
        return None
    last = first if last is None else last
    return {(first - 1 + i) % 12 + 1 for i in range((last - first) % 12 + 1)}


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
