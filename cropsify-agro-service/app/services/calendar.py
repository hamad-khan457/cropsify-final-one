"""Crop-calendar helpers: month-window maths and FAO stage projection."""
from __future__ import annotations

from datetime import date, timedelta

from app.data_loader import Store

STAGE_ORDER = ("initial", "development", "mid_season", "late_season")

STAGE_DESCRIPTIONS = {
    "initial": "Germination and early seedling growth; ground cover under ~10%.",
    "development": "Rapid canopy expansion up to effective full cover.",
    "mid_season": "Full cover through flowering and grain/fruit fill; peak water use.",
    "late_season": "Senescence, ripening and dry-down to harvest.",
}


def _point_index(month: int, fortnight: int) -> int:
    """Map (month, fortnight) onto 0..23 so windows can be compared as ranges."""
    return (month - 1) * 2 + (fortnight - 1)


def window_contains_month(window: dict, month: int) -> bool:
    """Does a sowing/harvest window overlap the given calendar month?

    Windows may wrap the year end (e.g. October -> February).
    """
    start = _point_index(window["start"]["month"], window["start"]["fortnight"])
    end = _point_index(window["end"]["month"], window["end"]["fortnight"])
    month_start, month_end = _point_index(month, 1), _point_index(month, 2)

    if start <= end:
        return not (month_end < start or month_start > end)
    # wrapped window: it covers [start, 23] and [0, end]
    return (month_end >= start) or (month_start <= end)


def sowing_gap_fortnights(window: dict, month: int) -> int:
    """0 when the window touches the month, else the fortnights strictly between them.

    Measured round the year, so December is one fortnight from a window opening mid-January.
    """
    if window_contains_month(window, month):
        return 0
    start = _point_index(window["start"]["month"], window["start"]["fortnight"])
    end = _point_index(window["end"]["month"], window["end"]["fortnight"])
    month_start, month_end = _point_index(month, 1), _point_index(month, 2)
    ahead = (start - month_end) % 24     # the window opens after the month
    behind = (month_start - end) % 24    # the window closed before the month
    return min(ahead, behind) - 1


def fortnight_of(day: date) -> int:
    return _point_index(day.month, 1 if day.day <= 15 else 2)


def _span(start: int, end: int) -> set[int]:
    """Fortnight indices from start to end inclusive, wrapping the year end."""
    return {(start + i) % 24 for i in range((end - start) % 24 + 1)}


def window_open_within(window: dict, start: date, days: int) -> bool:
    """Is the window open at some point between `start` and `days` days later?"""
    if days >= 365:
        return True
    upcoming = _span(fortnight_of(start), fortnight_of(start + timedelta(days=days)))
    open_ = _span(_point_index(window["start"]["month"], window["start"]["fortnight"]),
                  _point_index(window["end"]["month"], window["end"]["fortnight"]))
    return bool(upcoming & open_)


def months_in_window(window: dict) -> list[int]:
    start_m, end_m = window["start"]["month"], window["end"]["month"]
    if start_m <= end_m:
        return list(range(start_m, end_m + 1))
    return list(range(start_m, 13)) + list(range(1, end_m + 1))


def entries_for_month(store: Store, month: int, *, province: str | None = None,
                      phase: str = "sowing") -> list[dict]:
    """Calendar entries whose sowing (or harvest) window covers `month`."""
    if phase not in ("sowing", "harvest"):
        raise ValueError("phase must be 'sowing' or 'harvest'")
    out = []
    for entry in store.calendar:
        if province and entry["province"] != province:
            continue
        if window_contains_month(entry[phase], month):
            out.append(entry)
    return out


def project_cycle(crop: dict, sowing_date: date) -> dict:
    """Lay the crop's FAO stage lengths onto real dates from a sowing date."""
    stages = []
    cursor = sowing_date
    kc = crop["kc"]
    kc_by_stage = {
        "initial": kc["initial"],
        "development": None,          # Kc rises linearly across development
        "mid_season": kc["mid"],
        "late_season": None,          # Kc falls linearly to kc_end
    }

    total = 0
    for name in STAGE_ORDER:
        days = crop["stage_days"][name]["typical"]
        total += days
        end = cursor + timedelta(days=days - 1)
        stages.append({
            "stage": name,
            "start_date": cursor.isoformat(),
            "end_date": end.isoformat(),
            "days": days,
            "kc": kc_by_stage[name],
            "description": STAGE_DESCRIPTIONS[name],
        })
        cursor = end + timedelta(days=1)

    return {
        "crop_id": crop["id"],
        "crop_name": crop["name_en"],
        "sowing_date": sowing_date.isoformat(),
        "harvest_date": (sowing_date + timedelta(days=total - 1)).isoformat(),
        "total_days": total,
        "stages": stages,
        "water_requirement_mm": crop["water_requirement_mm"],
    }


def harvest_year_for(entry: dict | None, today: date, sowing_month: int | None = None) -> int:
    """The year the next crop sown from this calendar row is harvested.

    Sowing is the planned month if given, else now when the window is open, else
    the window's next opening. A harvest month before the sowing month falls in the
    following year: wheat sown in November 2026 is the 2027 harvest.
    """
    if entry is None:
        return today.year
    window = entry["sowing"]
    if sowing_month is None and window_contains_month(window, today.month):
        sowing_month = today.month
    month = sowing_month or window["start"]["month"]
    sown = today.year if month >= today.month else today.year + 1
    return sown + (1 if entry["harvest"]["start"]["month"] < month else 0)


def best_calendar_entry(store: Store, crop_id: str, province: str | None,
                        season: str | None = None) -> dict | None:
    """Pick the calendar row that best matches a province/season, if any."""
    matches = store.calendar_for(crop_id, province=province, season=season)
    if not matches and province:
        matches = store.calendar_for(crop_id, season=season)
    if not matches:
        matches = store.calendar_for(crop_id)
    if not matches:
        return None
    matches.sort(key=lambda e: (e["confidence"] != "high", e.get("variant") is not None))
    return matches[0]
