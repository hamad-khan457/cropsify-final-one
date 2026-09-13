"""Loads every JSON dataset once at startup and validates cross-references."""
from __future__ import annotations

import json
import logging
from dataclasses import dataclass, field
from functools import lru_cache
from pathlib import Path
from typing import Any

from app.config import DATA_DIR, DATA_FILES

log = logging.getLogger(__name__)


class DataIntegrityError(RuntimeError):
    """Raised when a dataset references something that does not exist."""


@dataclass
class Store:
    crops: dict[str, dict] = field(default_factory=dict)
    national_zones: dict[str, dict] = field(default_factory=dict)
    punjab_zones: dict[str, dict] = field(default_factory=dict)
    districts: dict[str, dict] = field(default_factory=dict)
    calendar: list[dict] = field(default_factory=list)
    suitability: list[dict] = field(default_factory=list)
    meta: dict[str, Any] = field(default_factory=dict)

    # ---------------- lookups ----------------

    def zone(self, zone_id: str) -> dict | None:
        return self.national_zones.get(zone_id) or self.punjab_zones.get(zone_id)

    def zone_layer(self, zone_id: str) -> str | None:
        if zone_id in self.national_zones:
            return "national"
        if zone_id in self.punjab_zones:
            return "punjab"
        return None

    def district(self, name: str) -> dict | None:
        return self.districts.get(name.strip().casefold())

    def calendar_for(self, crop_id: str, province: str | None = None,
                     season: str | None = None) -> list[dict]:
        out = [e for e in self.calendar if e["crop_id"] == crop_id]
        if province:
            out = [e for e in out if e["province"] == province]
        if season:
            out = [e for e in out if e["season"] == season]
        return out

    def suitability_for_zone(self, zone_id: str) -> list[dict]:
        return [r for r in self.suitability if r["zone_id"] == zone_id]

    def counts(self) -> dict[str, int]:
        return {
            "crops": len(self.crops),
            "national_zones": len(self.national_zones),
            "punjab_zones": len(self.punjab_zones),
            "districts": len(self.districts),
            "calendar_entries": len(self.calendar),
            "suitability_rows": len(self.suitability),
        }


def _read(name: str) -> dict:
    path: Path = DATA_DIR / DATA_FILES[name]
    if not path.exists():
        raise DataIntegrityError(f"missing dataset file: {path}")
    return json.loads(path.read_text(encoding="utf-8"))


def _validate(store: Store) -> None:
    problems: list[str] = []

    for zone_id, zone in {**store.national_zones, **store.punjab_zones}.items():
        for key in ("suitable_crops", "dominant_crops"):
            for crop_id in zone.get(key, []):
                if crop_id not in store.crops:
                    problems.append(f"{zone_id}.{key} references unknown crop '{crop_id}'")
        for crop_id in zone.get("dominant_crops", []):
            if crop_id not in zone.get("suitable_crops", []):
                problems.append(f"{zone_id} lists '{crop_id}' as dominant but not as suitable")

    for zone_id, zone in store.punjab_zones.items():
        parent = zone.get("parent_national_zone")
        if parent not in store.national_zones:
            problems.append(f"{zone_id} has unknown parent_national_zone '{parent}'")

    for entry in store.calendar:
        if entry["crop_id"] not in store.crops:
            problems.append(f"calendar entry references unknown crop '{entry['crop_id']}'")

    for row in store.suitability:
        if row["crop_id"] not in store.crops:
            problems.append(f"suitability row references unknown crop '{row['crop_id']}'")
        if store.zone(row["zone_id"]) is None:
            problems.append(f"suitability row references unknown zone '{row['zone_id']}'")

    known_districts = {d["name"] for d in store.districts.values()}
    for zone_id, zone in {**store.national_zones, **store.punjab_zones}.items():
        for name in zone.get("districts", []):
            if name not in known_districts:
                problems.append(f"{zone_id} references district '{name}' missing from districts.json")

    if problems:
        raise DataIntegrityError(
            "dataset integrity check failed:\n  - " + "\n  - ".join(problems))


@lru_cache(maxsize=1)
def get_store() -> Store:
    crops_doc = _read("crops")
    national_doc = _read("zones_national")
    punjab_doc = _read("zones_punjab")
    districts_doc = _read("districts")
    calendar_doc = _read("crop_calendar")
    suitability_doc = _read("zone_crop_suitability")

    store = Store(
        crops={c["id"]: c for c in crops_doc["crops"]},
        national_zones={z["id"]: z for z in national_doc["zones"]},
        punjab_zones={z["id"]: z for z in punjab_doc["zones"]},
        districts={d["name"].casefold(): d for d in districts_doc["districts"]},
        calendar=calendar_doc["entries"],
        suitability=suitability_doc["suitability"],
        meta={
            "crops": crops_doc["meta"],
            "zones_national": national_doc["meta"],
            "zones_punjab": punjab_doc["meta"],
            "districts": districts_doc["meta"],
            "crop_calendar": calendar_doc["meta"],
            "zone_crop_suitability": suitability_doc["meta"],
        },
    )
    _validate(store)
    log.info("loaded datasets: %s", store.counts())
    return store


def reload_store() -> Store:
    get_store.cache_clear()
    return get_store()
