"""Stage 1 of the crop recommender: parcel in, scored shortlist of feasible crops out.

Pipeline
--------
1. resolve the parcel to a district and its zones (district name, boundary polygon,
   lat/lon, or an explicit zone_id)
2. choose ONE zone to score in: the Punjab sub-zone when the district has one, otherwise
   its national AEZ; of several zones in that layer, the one nearest the parcel
3. hard filters, each recorded in `excluded` with its reason: season, cycle length, a
   rotation rule blocking the crop, sowing_within_days, and finally min_score
4. soft adjustments, each with its reason: sowing month outside the window, soil texture,
   pH, salinity, water (measured, or estimated from the irrigation source), rotation
5. rank and return, each hit carrying its calendar row and its reasoning

NPK is deliberately not an input here. A nutrient deficit is a reason to budget
fertiliser, not to reject a crop, so it belongs to the costing stage.
"""
from __future__ import annotations

from datetime import date

from app import config
from app.data_loader import Store
from app.services import calendar as cal
from app.services import rotation as rotation_svc
from app.services import soil as soil_svc
from app.services import suitability as suitability_svc
from app.services import zones as zone_svc

SEASON_MATCHES = {
    "rabi": {"rabi", "both", "annual"},
    "kharif": {"kharif", "both", "annual"},
    "annual": {"annual"},
    "both": {"rabi", "kharif", "both", "annual"},
}

# Sowing month outside the calendar window: a penalty, not an exclusion.
SOWING_NEAR_FORTNIGHTS = 2   # up to a month outside the window
SOWING_NEAR_PENALTY = 0.10
SOWING_FAR_PENALTY = 0.25

SHARED_IRRIGATION = {"tubewell", "drip", "sprinkler"}


def _water_supply(req, need_min: float, climate: dict) -> tuple[float | None, str | None]:
    """(water the crop can count on, how it was estimated); (None, None) = nothing to check."""
    if req.available_water_mm is not None:
        return req.available_water_mm, None
    source = req.irrigation.value if req.irrigation else None
    rainfall = climate.get("rainfall")
    if source not in SHARED_IRRIGATION | {"rainfed"} or rainfall is None:
        return None, None   # no source given, canal (assured) or 'other'
    if source == "rainfed":
        return rainfall, f"zone rainfall of {rainfall:.0f} mm only"
    share = config.TUBEWELL_WATER_SHARE
    return (rainfall + share * need_min,
            f"zone rainfall of {rainfall:.0f} mm + {share:.0%} of the crop's need from {source}")


def water_basis(req) -> str | None:
    """How the water check was done, for the response."""
    if req.available_water_mm is not None:
        return "measured - available_water_mm was supplied"
    if req.irrigation is None:
        return None
    source = req.irrigation.value
    if source == "canal":
        return "derived from irrigation source (canal): treated as assured, no water limit applied"
    if source == "rainfed":
        return ("derived from irrigation source (rainfed): zone annual rainfall only - "
                "an estimate, not a measurement")
    if source in SHARED_IRRIGATION:
        return (f"derived from irrigation source ({source}): zone annual rainfall + "
                f"{config.TUBEWELL_WATER_SHARE:.0%} of each crop's minimum need - "
                "an estimate, not a measurement")
    return f"irrigation source '{source}' gives no estimate; no water limit applied"


def _apply_parcel_adjustments(crop: dict, score: float, req,
                              climate: dict) -> tuple[float, list[str]]:
    penalties: list[str] = []

    if req.soil_texture:
        penalty, note = soil_svc.mismatch_penalty(
            req.soil_texture, crop.get("soil_texture_preferred", []))
        if penalty:
            score -= penalty
            penalties.append(note)

    if req.soil_ph is not None:
        lo, hi = crop["soil_ph"]["min"], crop["soil_ph"]["max"]
        if req.soil_ph < lo or req.soil_ph > hi:
            off = min(abs(req.soil_ph - lo), abs(req.soil_ph - hi))
            score -= 0.10 if off <= 0.5 else 0.20
            penalties.append(
                f"parcel pH {req.soil_ph} is outside the crop's range {lo}-{hi}")

    if req.soil_ec_ds_m is not None:
        threshold = crop.get("salinity_threshold_ec_ds_m")
        if threshold is not None and req.soil_ec_ds_m > threshold:
            over = req.soil_ec_ds_m - threshold
            score -= 0.15 if over <= 1.0 else 0.30
            penalties.append(
                f"parcel salinity {req.soil_ec_ds_m} dS/m exceeds this crop's "
                f"threshold of {threshold} dS/m - expect yield loss"
            )

    need_min = crop["water_requirement_mm"]["min"]
    available, estimate = _water_supply(req, need_min, climate)
    if available is not None and available < need_min:
        shortfall = (need_min - available) / need_min
        score -= 0.35 if shortfall > 0.3 else 0.15
        if estimate is None:
            penalties.append(
                f"available water {available:.0f} mm is below the "
                f"crop's minimum requirement of {need_min:.0f} mm")
        else:
            penalties.append(
                f"estimated water {available:.0f} mm ({estimate}) is below the crop's "
                f"minimum requirement of {need_min:.0f} mm - derived from the irrigation "
                "source, not measured")

    return score, penalties


def _rating(score: float) -> str:
    if score >= 0.85:
        return "primary"
    if score >= 0.60:
        return "suitable"
    if score >= 0.40:
        return "marginal"
    return "not_recommended"


def _excluded(crop: dict, reason: str) -> dict:
    return {"crop_id": crop["id"], "crop_name": crop["name_en"], "reason": reason}


def _calendar_candidates(store: Store, crop_id: str, province: str | None,
                         season: str | None) -> list[dict]:
    """The crop's calendar rows for the province (any province if it has none), in season."""
    entries = store.calendar_for(crop_id, province=province) or store.calendar_for(crop_id)
    if season:
        entries = [e for e in entries if e["season"] in SEASON_MATCHES[season]]
    return entries


def _preference(entry: dict) -> tuple:
    return entry["confidence"] != "high", entry.get("variant") is not None


def run(store: Store, req) -> dict:
    warnings: list[str] = []
    resolution = None
    province = None
    if req.zone_id:
        zone = store.zone(req.zone_id)
        if zone is None:
            raise LookupError(f"unknown zone '{req.zone_id}'")
        selection = {"zone_id": req.zone_id, "zone_name": zone["name"],
                     "zone_layer": store.zone_layer(req.zone_id), "distance_km": None,
                     "reason": "zone requested explicitly", "alternatives": []}
    else:
        resolution = zone_svc.resolve(
            store, district=req.district, lat=req.lat, lon=req.lon,
            boundary=[p.model_dump() for p in req.boundary] if req.boundary else None)
        selection = zone_svc.select_zone(store, resolution)
        province = resolution["province"]
        if selection["alternatives"]:
            passed_over = ", ".join(a["zone_id"] for a in selection["alternatives"])
            warnings.append(
                f"{resolution['district']} is listed in more than one zone; its crops were "
                f"scored in the nearest, {selection['zone_id']} (passed over: {passed_over})")

    zone = store.zone(selection["zone_id"])
    climate = suitability_svc.zone_climate(zone, selection["zone_layer"])

    previous, unknown = rotation_svc.resolve_previous(store, req.previous_crops)
    if unknown:
        warnings.append("previous crop(s) not recognised, so rotation was not checked for "
                        f"them: {', '.join(unknown)}")

    season = req.season.value if req.season else None
    today = req.reference_date or date.today()
    hits: list[dict] = []
    excluded: list[dict] = []

    for row in store.suitability_for_zone(selection["zone_id"]):
        crop = store.crops[row["crop_id"]]
        crop_id = crop["id"]

        if season and crop["season"] not in SEASON_MATCHES[season]:
            excluded.append(_excluded(crop, f"{crop['season']} crop; you asked for {season}"))
            continue

        days = crop["total_growing_period_days"]["typical"]
        if req.max_duration_days is not None and days > req.max_duration_days:
            excluded.append(_excluded(crop, f"needs {days} days; only "
                                            f"{req.max_duration_days} available"))
            continue

        history = rotation_svc.assess(store, previous, crop_id)
        if history["blocked"]:
            excluded.append(_excluded(crop, history["blocked"]))
            continue

        entry = cal.best_calendar_entry(store, crop_id, province, season=season)
        candidates = _calendar_candidates(store, crop_id, province, season)
        if req.sowing_within_days is not None:
            candidates = [e for e in candidates
                          if cal.window_open_within(e["sowing"], today, req.sowing_within_days)]
            if not candidates:
                excluded.append(_excluded(crop, "no sowing window opens in the next "
                                                f"{req.sowing_within_days} days"))
                continue
            entry = min(candidates, key=_preference)

        score = row["score"]
        penalties: list[str] = []
        if req.sowing_month is not None:
            if not candidates:
                in_season = f"{season} " if season else ""
                excluded.append(_excluded(crop, f"no {in_season}sowing window in the crop calendar"))
                continue
            gap, entry = min(((cal.sowing_gap_fortnights(e["sowing"], req.sowing_month), e)
                              for e in candidates),
                             key=lambda pair: (pair[0], *_preference(pair[1])))
            if gap:
                score -= SOWING_NEAR_PENALTY if gap <= SOWING_NEAR_FORTNIGHTS else SOWING_FAR_PENALTY
                penalties.append(f"sowing outside the recommended window "
                                 f"({entry['sowing']['label']}); expect yield penalty")

        score, parcel_penalties = _apply_parcel_adjustments(crop, score, req, climate)
        score = max(0.0, min(1.0, round(score + history["delta"], 3)))
        penalties += parcel_penalties + history["penalties"]
        if score < req.min_score:
            excluded.append(_excluded(crop, f"suitability {score} is below the minimum of "
                                            f"{req.min_score}"))
            continue

        hits.append({
            "crop_id": crop_id,
            "crop_name": crop["name_en"],
            "name_ur": crop.get("name_ur"),
            "season": crop["season"],
            "zone_id": row["zone_id"],
            "zone_name": row["zone_name"],
            "zone_layer": row["zone_layer"],
            "score": score,
            "rating": _rating(score),
            "total_growing_period_days": days,
            "water_requirement_mm": crop["water_requirement_mm"],
            "calendar": entry,
            "reasons": row["reasons"] + history["reasons"],
            "penalties": penalties,
        })

    hits.sort(key=lambda h: (-h["score"], h["crop_name"]))
    hits = hits[: req.limit]
    excluded.sort(key=lambda e: e["crop_name"])

    return {
        "resolution": resolution,
        "applied_filters": req.model_dump(exclude_none=True),
        "count": len(hits),
        "results": hits,
        "excluded": excluded,
        "zone_selection": selection,
        "water_basis": water_basis(req),
        "warnings": warnings,
    }
