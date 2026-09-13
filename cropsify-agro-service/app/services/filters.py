"""The filter engine - the piece the Cropsify crop planner calls.

Pipeline
--------
1. resolve the parcel to zones (district name, lat/lon, or an explicit zone_id)
2. pull the pre-computed zone x crop suitability rows for those zones
3. keep the finest zone layer available per crop (Punjab sub-zone beats national)
4. drop crops that fail the hard filters (season, sowing month, cycle length)
5. adjust the score with what the farmer told us about the parcel itself
   (soil texture, pH, salinity, water actually available)
6. rank and return, each hit carrying its calendar row and its reasoning
"""
from __future__ import annotations

from app.data_loader import Store
from app.services import calendar as cal
from app.services import soil as soil_svc
from app.services import zones as zone_svc

LAYER_RANK = {"punjab": 0, "national": 1}

SEASON_MATCHES = {
    "rabi": {"rabi", "both", "annual"},
    "kharif": {"kharif", "both", "annual"},
    "annual": {"annual"},
    "both": {"rabi", "kharif", "both", "annual"},
}


def _apply_parcel_adjustments(crop: dict, score: float, req) -> tuple[float, list[str]]:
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

    if req.available_water_mm is not None:
        need_min = crop["water_requirement_mm"]["min"]
        if req.available_water_mm < need_min:
            shortfall = (need_min - req.available_water_mm) / need_min
            score -= 0.35 if shortfall > 0.3 else 0.15
            penalties.append(
                f"available water {req.available_water_mm:.0f} mm is below the "
                f"crop's minimum requirement of {need_min:.0f} mm"
            )

    return max(0.0, round(score, 3)), penalties


def _rating(score: float) -> str:
    if score >= 0.85:
        return "primary"
    if score >= 0.60:
        return "suitable"
    if score >= 0.40:
        return "marginal"
    return "not_recommended"


def run(store: Store, req) -> dict:
    resolution = None
    if req.zone_id:
        zone = store.zone(req.zone_id)
        if zone is None:
            raise LookupError(f"unknown zone '{req.zone_id}'")
        zone_ids = [req.zone_id]
        province = None
    else:
        resolution = zone_svc.resolve(
            store, district=req.district, lat=req.lat, lon=req.lon)
        zone_ids = zone_svc.zone_ids_for(resolution)
        province = resolution["province"]

    # 2 + 3: collect rows, keeping the finest zone layer per crop.
    best_by_crop: dict[str, dict] = {}
    for zone_id in zone_ids:
        for row in store.suitability_for_zone(zone_id):
            current = best_by_crop.get(row["crop_id"])
            if current is None:
                best_by_crop[row["crop_id"]] = row
                continue
            better_layer = LAYER_RANK[row["zone_layer"]] < LAYER_RANK[current["zone_layer"]]
            same_layer_better_score = (
                row["zone_layer"] == current["zone_layer"] and row["score"] > current["score"])
            if better_layer or same_layer_better_score:
                best_by_crop[row["crop_id"]] = row

    hits = []
    for crop_id, row in best_by_crop.items():
        crop = store.crops[crop_id]

        if req.season and crop["season"] not in SEASON_MATCHES[req.season.value]:
            continue

        if (req.max_duration_days is not None
                and crop["total_growing_period_days"]["typical"] > req.max_duration_days):
            continue

        entry = cal.best_calendar_entry(
            store, crop_id, province,
            season=req.season.value if req.season else None)

        if req.sowing_month is not None:
            candidates = store.calendar_for(crop_id, province=province) or \
                store.calendar_for(crop_id)
            matching = [e for e in candidates
                        if cal.window_contains_month(e["sowing"], req.sowing_month)]
            if not matching:
                continue
            entry = matching[0]

        score, penalties = _apply_parcel_adjustments(crop, row["score"], req)
        if score < req.min_score:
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
            "total_growing_period_days": crop["total_growing_period_days"]["typical"],
            "water_requirement_mm": crop["water_requirement_mm"],
            "calendar": entry,
            "reasons": row["reasons"],
            "penalties": penalties,
        })

    hits.sort(key=lambda h: (-h["score"], h["crop_name"]))
    hits = hits[: req.limit]

    applied = {k: v for k, v in req.model_dump(exclude_none=True).items()}
    return {
        "resolution": resolution,
        "applied_filters": applied,
        "count": len(hits),
        "results": hits,
    }
