"""Sowing / growth / harvest windows from the PMD provincial crop calendars."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Query

from app.data_loader import Store, get_store
from app.models import CalendarEntryEnriched, Season

router = APIRouter(prefix="/calendar", tags=["calendar"])


def _enrich(store: Store, entry: dict) -> dict:
    crop = store.crops[entry["crop_id"]]
    return {
        **entry,
        "crop_name": crop["name_en"],
        "total_growing_period_days": crop["total_growing_period_days"]["typical"],
    }


@router.get("", response_model=list[CalendarEntryEnriched],
            summary="Crop calendar entries")
def list_calendar(
    province: str | None = Query(None, description="Punjab, Sindh, Khyber Pakhtunkhwa, Balochistan."),
    crop_id: str | None = Query(None),
    season: Season | None = Query(None),
    store: Store = Depends(get_store),
):
    out = store.calendar
    if province:
        out = [e for e in out if e["province"].casefold() == province.casefold()]
    if crop_id:
        if crop_id not in store.crops:
            raise HTTPException(404, f"unknown crop '{crop_id}'")
        out = [e for e in out if e["crop_id"] == crop_id]
    if season:
        out = [e for e in out if e["season"] == season.value]
    return [_enrich(store, e) for e in out]


@router.get("/month/{month}", response_model=list[CalendarEntryEnriched],
            summary="What can be sown (or harvested) this month")
def calendar_for_month(
    month: int,
    province: str | None = Query(None),
    phase: str = Query("sowing", pattern="^(sowing|harvest)$"),
    store: Store = Depends(get_store),
):
    if not 1 <= month <= 12:
        raise HTTPException(422, "month must be 1-12")
    from app.services import calendar as cal
    entries = cal.entries_for_month(store, month, province=province, phase=phase)
    return [_enrich(store, e) for e in entries]
