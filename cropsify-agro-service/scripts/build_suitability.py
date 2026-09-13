"""Build data/zone_crop_suitability.json from the zone layers and crops.json.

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

Run:  python scripts/build_suitability.py
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
DATA = ROOT / "data"

from app.services import soil as soil_svc  # noqa: E402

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


def main() -> None:
    crops = {c["id"]: c for c in json.loads((DATA / "crops.json").read_text())["crops"]}
    national = json.loads((DATA / "zones_national.json").read_text())["zones"]
    punjab = json.loads((DATA / "zones_punjab.json").read_text())["zones"]

    rows = []
    unknown: set[str] = set()

    for zone in national:
        rainfall = zone.get("annual_rainfall_mm", {}).get("max")
        summer_max = zone.get("temperature_c", {}).get("summer_max")
        winter_min = zone.get("temperature_c", {}).get("winter_min")
        assured = zone.get("assured_irrigation", "partial")
        for crop_id in zone["suitable_crops"]:
            crop = crops.get(crop_id)
            if crop is None:
                unknown.add(crop_id)
                continue
            score, reasons = score_zone_crop(
                zone, crop, assured_irrigation=assured, rainfall=rainfall,
                summer_max=summer_max, winter_min=winter_min)
            rows.append({
                "zone_layer": "national",
                "zone_id": zone["id"],
                "zone_name": zone["name"],
                "crop_id": crop_id,
                "crop_name": crop["name_en"],
                "season": crop["season"],
                "score": score,
                "rating": bucket(score),
                "reasons": reasons,
            })

    for zone in punjab:
        rainfall = zone.get("annual_rainfall_mm")
        summer_max = zone.get("temperature_c", {}).get("kharif_max")
        winter_min = zone.get("temperature_c", {}).get("rabi_min")
        for crop_id in zone["suitable_crops"]:
            crop = crops.get(crop_id)
            if crop is None:
                unknown.add(crop_id)
                continue
            score, reasons = score_zone_crop(
                zone, crop, assured_irrigation="full", rainfall=rainfall,
                summer_max=summer_max, winter_min=winter_min)
            rows.append({
                "zone_layer": "punjab",
                "zone_id": zone["id"],
                "zone_name": zone["name"],
                "parent_national_zone": zone["parent_national_zone"],
                "crop_id": crop_id,
                "crop_name": crop["name_en"],
                "season": crop["season"],
                "score": score,
                "rating": bucket(score),
                "reasons": reasons,
            })

    out = {
        "meta": {
            "dataset": "zone_crop_suitability",
            "version": "1.0.0",
            "description": "Zone x crop suitability screen, derived from the zone layers and crops.json.",
            "generated_by": "scripts/build_suitability.py",
            "scoring": "See the module docstring in scripts/build_suitability.py.",
            "row_count": len(rows),
        },
        "suitability": rows,
    }
    (DATA / "zone_crop_suitability.json").write_text(
        json.dumps(out, indent=2, ensure_ascii=False) + "\n")
    print(f"wrote {len(rows)} suitability rows")
    if unknown:
        print("WARNING - crop ids referenced by a zone but missing from crops.json:",
              ", ".join(sorted(unknown)))


if __name__ == "__main__":
    main()
