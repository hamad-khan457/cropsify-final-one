"""Zone x crop suitability screen, computed at request time.

Scoring is deliberately simple and inspectable - it is the stage-1 feasibility
screen, not a model:

  base        1.00 if the crop is a dominant crop of the zone, else 0.70
  soil        +0.10 if the zone's dominant soil matches the crop's preferred
              texture class; otherwise a penalty of 0.05 / 0.15 / 0.25 depending
              on how far apart the two sit on the USDA coarseness index
              (app/services/soil.py - the same code the filter endpoint uses)
  water       -0.20 if the crop's minimum water requirement exceeds the zone's
              rainfall and the zone has NO assured irrigation; -0.10 if the zone
              is only partly irrigated (karez, rod-kohi, tubewell, canal fringe)
  heat        -0.15 if the zone's summer maximum exceeds the crop's absolute max
              (kharif / annual / both crops only - rabi crops are off the field
              before the summer peak)
  cold        -0.15 if the zone's winter minimum falls below the crop's absolute
              min (rabi / annual / both crops only - kharif crops are not in the
              ground in winter)

Final score is clamped to [0, 1] and bucketed:
  >= 0.85 primary | >= 0.60 suitable | >= 0.40 marginal | else not_recommended

Nothing here is stored. Scores are derived from the crop and zone records each
time they are asked for, so an admin edit to a crop or a zone's crop list can
never leave a stale score behind.
"""
from __future__ import annotations

from collections.abc import Iterable

from app.services import soil as soil_svc

WATER_PENALTY = {"none": 0.20, "partial": 0.10, "full": 0.0}
RABI_LIKE = {"rabi", "annual", "both"}
KHARIF_LIKE = {"kharif", "annual", "both"}


def bucket(score: float) -> str:
    if score >= 0.85:
        return "primary"
    if score >= 0.60:
        return "suitable"
    if score >= 0.40:
        return "marginal"
    return "not_recommended"


def score_zone_crop(zone: dict, crop: dict, *, assured_irrigation: str, rainfall: float | None,
                    summer_max: float | None, winter_min: float | None) -> tuple[float, list[str]]:
    reasons: list[str] = []
    dominant = crop["id"] in zone.get("dominant_crops", [])
    score = 1.0 if dominant else 0.70
    reasons.append("listed as a dominant crop of the zone" if dominant
                   else "listed among the zone's suitable crops")

    soil = zone.get("dominant_soil") or (zone.get("dominant_soils") or [None])[0]
    preferred = crop.get("soil_texture_preferred", [])
    if soil and preferred:
        penalty, note = soil_svc.mismatch_penalty(soil, preferred)
        if penalty:
            score -= penalty
            reasons.append(note.replace("parcel soil", "zone soil"))
        elif soil_svc.normalize(soil) is not None:
            score += 0.10
            reasons.append(f"zone soil ({soil_svc.normalize(soil)}) is a preferred texture")

    need = crop.get("water_requirement_mm", {}).get("min")
    penalty = WATER_PENALTY.get(assured_irrigation, 0.0)
    if penalty and rainfall is not None and need is not None and need > rainfall:
        score -= penalty
        supply = ("no assured canal supply" if assured_irrigation == "none"
                  else "only partial irrigation (karez / rod-kohi / tubewell / canal fringe)")
        reasons.append(
            f"water requirement ({need:.0f} mm) exceeds zone rainfall ({rainfall:.0f} mm) "
            f"and the zone has {supply}"
        )

    season = crop.get("season")
    t = crop.get("temperature_c", {})
    if (season in KHARIF_LIKE and summer_max is not None
            and t.get("absolute_max") is not None and summer_max > t["absolute_max"]):
        score -= 0.15
        reasons.append(f"zone summer max ({summer_max:.0f} C) exceeds the crop's tolerance")
    if (season in RABI_LIKE and winter_min is not None
            and t.get("absolute_min") is not None and winter_min < t["absolute_min"]):
        score -= 0.15
        reasons.append(f"zone winter min ({winter_min:.0f} C) falls below the crop's tolerance")

    return max(0.0, min(1.0, round(score, 3))), reasons


def zone_climate(zone: dict, layer: str) -> dict:
    """The zone figures a score reads; the two layers publish them differently."""
    temperature = zone.get("temperature_c", {})
    if layer == "national":
        return {
            "assured_irrigation": zone.get("assured_irrigation", "partial"),
            "rainfall": zone.get("annual_rainfall_mm", {}).get("max"),
            "summer_max": temperature.get("summer_max"),
            "winter_min": temperature.get("winter_min"),
        }
    # Punjab sub-zones are scored as fully irrigated and carry one rainfall figure.
    return {
        "assured_irrigation": "full",
        "rainfall": zone.get("annual_rainfall_mm"),
        "summer_max": temperature.get("kharif_max"),
        "winter_min": temperature.get("rabi_min"),
    }


def rows_for_zone(zone: dict, layer: str, crops: dict[str, dict]) -> list[dict]:
    """One scored row per suitable crop of the zone, in the zone's list order.

    Crop ids missing from `crops` are skipped; the loader's integrity check is
    what reports them.
    """
    climate = zone_climate(zone, layer)
    rows = []
    for crop_id in zone["suitable_crops"]:
        crop = crops.get(crop_id)
        if crop is None:
            continue
        score, reasons = score_zone_crop(zone, crop, **climate)
        row = {"zone_layer": layer, "zone_id": zone["id"], "zone_name": zone["name"]}
        if layer == "punjab":
            row["parent_national_zone"] = zone["parent_national_zone"]
        row.update({
            "crop_id": crop_id,
            "crop_name": crop["name_en"],
            "season": crop["season"],
            "score": score,
            "rating": bucket(score),
            "reasons": reasons,
        })
        rows.append(row)
    return rows


def rows_for_zones(national: Iterable[dict], punjab: Iterable[dict],
                   crops: dict[str, dict]) -> list[dict]:
    """Every zone's rows: national zones first, then Punjab sub-zones."""
    return ([row for zone in national for row in rows_for_zone(zone, "national", crops)]
            + [row for zone in punjab for row in rows_for_zone(zone, "punjab", crops)])
