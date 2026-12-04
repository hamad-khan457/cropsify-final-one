"""Loads every dataset from PostgreSQL and validates cross-references.

PostgreSQL is the source of truth: seeded once from data/*.json by
scripts/seed_from_json.py, edited through the admin API after that. The Store
shape and its lookups are unchanged from the JSON-file version, so every router
and service reads exactly the dicts it read before.

Only active crops are loaded. A retired crop - with its zone-list rows and its
calendar entries - stays in the database for history and as_of reads, but out
of every current read.

A loaded Store is served for CACHE_TTL_SECONDS and then re-read; reload_store()
(POST /api/v1/admin/reload) re-reads at once. The cache is per process.
"""
from __future__ import annotations

import logging
import threading
import time
from collections import defaultdict
from dataclasses import dataclass, field
from functools import cached_property
from typing import Any

from sqlalchemy import select
from sqlalchemy.engine import Connection

from app import config
from app import tables as t
from app.db import get_engine
from app.services import suitability as suitability_svc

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
    meta: dict[str, Any] = field(default_factory=dict)
    rotation_rules: list[dict] = field(default_factory=list)
    activity_templates: list[dict] = field(default_factory=list)

    # ---------------- lookups ----------------

    @cached_property
    def _rotation_index(self) -> dict[tuple[str, str], dict]:
        return {(r["previous_crop_id"], r["next_crop_id"]): r for r in self.rotation_rules}

    def rotation_rule(self, previous_crop_id: str, next_crop_id: str) -> dict | None:
        return self._rotation_index.get((previous_crop_id, next_crop_id))

    @cached_property
    def _suitability_by_zone(self) -> dict[str, list[dict]]:
        # Scored on first use, then kept for the life of this Store - once per load.
        # A reload builds a new Store, so edited crops and zones are always rescored.
        by_zone = {zone_id: suitability_svc.rows_for_zone(zone, "national", self.crops)
                   for zone_id, zone in self.national_zones.items()}
        by_zone.update({zone_id: suitability_svc.rows_for_zone(zone, "punjab", self.crops)
                        for zone_id, zone in self.punjab_zones.items()})
        return by_zone

    @cached_property
    def suitability(self) -> list[dict]:
        """Every zone x crop score, national zones first; computed once per load."""
        return [row for rows in self._suitability_by_zone.values() for row in rows]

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

    def activity_template_for(self, crop_id: str, province: str | None,
                              water_regime: str = "irrigated",
                              fallback_province: str | None = None,
                              sowing_months: set[int] | None = None) -> dict | None:
        """The crop's season steps for a province, or None - the caller then uses
        its generic schedule. Province is matched without regard to case.

        With `sowing_months` (the months of the plan's sowing window), a guide
        written for another season is passed over: a spring-maize guide's dates and
        advice are wrong for autumn maize. A guide with no months of its own fits
        any season.

        With `fallback_province`, a province with no guide of its own borrows that
        province's guide for the same crop and water regime. The copy says so in
        `fallback_for` (the province asked for); `province` stays the guide's own,
        so nothing claims a Sindh source for Punjab advice."""
        if not province:
            return None

        def find(name: str) -> dict | None:
            wanted = name.strip().casefold()
            return next((tpl for tpl in self.activity_templates
                         if tpl["crop_id"] == crop_id and tpl["province"].casefold() == wanted
                         and tpl["water_regime"] == water_regime
                         and (not sowing_months or not tpl.get("sowing_months")
                              or sowing_months & set(tpl["sowing_months"]))), None)

        own = find(province)
        if own is not None or not fallback_province:
            return own
        borrowed = find(fallback_province)
        return {**borrowed, "fallback_for": province.strip()} if borrowed else None

    def suitability_for_zone(self, zone_id: str) -> list[dict]:
        return self._suitability_by_zone.get(zone_id, [])

    def counts(self) -> dict[str, int]:
        return {
            "crops": len(self.crops),
            "national_zones": len(self.national_zones),
            "punjab_zones": len(self.punjab_zones),
            "districts": len(self.districts),
            "calendar_entries": len(self.calendar),
            "suitability_rows": len(self.suitability),
            "rotation_rules": len(self.rotation_rules),
            "activity_templates": len(self.activity_templates),
        }


# JSONB stores object keys in its own order. These are the orders the datasets
# were published with, restored on the way out so responses are unchanged.
RANGE = ("min", "max")
RANGE3 = ("min", "typical", "max")
STAGE_KEYS = ("initial", "development", "mid_season", "late_season")
KC_KEYS = ("initial", "mid", "end")
CROP_TEMPERATURE_KEYS = ("base", "optimum_min", "optimum_max", "absolute_min", "absolute_max")
NATIONAL_TEMPERATURE_KEYS = ("summer_max", "winter_min")
PUNJAB_TEMPERATURE_KEYS = ("kharif_max", "rabi_max", "rabi_min")
META_DATASETS = ("crops", "zones_national", "zones_punjab", "districts", "crop_calendar",
                 "zone_crop_suitability")


def _ordered(obj: dict | None, keys: tuple[str, ...]) -> dict | None:
    """`obj` with `keys` first, in that order, and any other keys after them."""
    if obj is None:
        return None
    out = {k: obj[k] for k in keys if k in obj}
    out.update((k, v) for k, v in obj.items() if k not in out)
    return out


def _soil_texture(mix: dict[str, float], dominant: str) -> dict[str, float]:
    """Largest share first; an even split lists the zone's dominant soil first."""
    return dict(sorted(mix.items(), key=lambda kv: (-kv[1], kv[0] != dominant)))


def derive_district_zones(national: list[dict],
                          punjab: list[dict]) -> dict[str, dict[str, list[str]]]:
    """District name -> its zone ids, districts in first-appearance order.

    The rule scripts/build_districts.py used: a district sits in every zone that
    lists it, and a Punjab sub-zone also places it in its parent national zone.
    """
    out: dict[str, dict[str, list[str]]] = {}
    for zone in national:
        for name in zone["districts"]:
            ids = out.setdefault(name, {"national_zones": [], "punjab_zones": []})["national_zones"]
            if zone["id"] not in ids:
                ids.append(zone["id"])
    for zone in punjab:
        for name in zone["districts"]:
            rec = out.setdefault(name, {"national_zones": [], "punjab_zones": []})
            if zone["id"] not in rec["punjab_zones"]:
                rec["punjab_zones"].append(zone["id"])
            if zone["parent_national_zone"] not in rec["national_zones"]:
                rec["national_zones"].append(zone["parent_national_zone"])
    return out


def _crop(r) -> dict:
    crop = {
        "id": r["id"],
        "name_en": r["name_en"],
        "name_ur": r["name_ur"],
        "scientific_name": r["scientific_name"],
        "category": r["category"],
        "season": r["season"],
        "perennial": r["perennial"],
        "stage_days": {stage: _ordered(rng, RANGE3)
                       for stage, rng in _ordered(r["stage_days"], STAGE_KEYS).items()},
        "total_growing_period_days": _ordered(r["total_growing_period_days"], RANGE3),
        "kc": _ordered(r["kc"], KC_KEYS),
        "rooting_depth_m": _ordered(r["rooting_depth_m"], RANGE),
        "depletion_fraction_p": r["depletion_fraction_p"],
        "water_requirement_mm": _ordered(r["water_requirement_mm"], RANGE),
        "yield_response_factor_ky": r["yield_response_factor_ky"],
        "temperature_c": _ordered(r["temperature_c"], CROP_TEMPERATURE_KEYS),
        "soil_ph": _ordered(r["soil_ph"], RANGE),
        "soil_texture_preferred": list(r["soil_texture_preferred"]),
        "salinity_threshold_ec_ds_m": r["salinity_threshold_ec_ds_m"],
    }
    if r["notes"] is not None:
        crop["notes"] = r["notes"]
    crop["sources"] = list(r["sources"])
    return crop


def _window(r, phase: str) -> dict:
    return {
        "start": {"month": r[f"{phase}_start_month"], "fortnight": r[f"{phase}_start_fortnight"]},
        "end": {"month": r[f"{phase}_end_month"], "fortnight": r[f"{phase}_end_fortnight"]},
        "label": r[f"{phase}_label"],
    }


def _calendar_entry(r) -> dict:
    return {
        "crop_id": r["crop_id"],
        "province": r["province"],
        "season": r["season"],
        "variant": r["variant"],
        "sowing": _window(r, "sowing"),
        "growth": {"start_month": r["growth_start_month"], "end_month": r["growth_end_month"]},
        "harvest": _window(r, "harvest"),
        "source": r["source"],
        "confidence": r["confidence"],
    }


def _load(conn: Connection) -> Store:
    rows = lambda stmt: conn.execute(stmt).mappings().all()  # noqa: E731

    zone_districts: dict[tuple[str, str], list[str]] = defaultdict(list)
    for r in rows(select(t.zone_districts).order_by(t.zone_districts.c.position,
                                                    t.zone_districts.c.district_name)):
        zone_districts[(r["zone_layer"], r["zone_id"])].append(r["district_name"])

    suitable: dict[tuple[str, str], list[str]] = defaultdict(list)
    dominant_ranked: dict[tuple[str, str], list[tuple[int, str]]] = defaultdict(list)
    for r in rows(select(t.zone_crops).join(t.crops, t.crops.c.id == t.zone_crops.c.crop_id)
                  .where(t.crops.c.active)
                  .order_by(t.zone_crops.c.position, t.zone_crops.c.crop_id)):
        key = (r["zone_layer"], r["zone_id"])
        suitable[key].append(r["crop_id"])
        if r["is_dominant"]:
            dominant_ranked[key].append((r["dominant_position"], r["crop_id"]))
    dominant = {key: [crop_id for _, crop_id in sorted(ranked)]
                for key, ranked in dominant_ranked.items()}

    national: dict[str, dict] = {}
    for r in rows(select(t.national_zones).order_by(t.national_zones.c.number)):
        key = ("national", r["id"])
        national[r["id"]] = {
            "id": r["id"],
            "number": r["number"],
            "name": r["name"],
            "provinces": list(r["provinces"]),
            "districts": zone_districts.get(key, []),
            "annual_rainfall_mm": _ordered(r["annual_rainfall_mm"], RANGE),
            "climate": r["climate"],
            "temperature_c": _ordered(r["temperature_c"], NATIONAL_TEMPERATURE_KEYS),
            "dominant_soils": list(r["dominant_soils"]),
            "irrigation": r["irrigation"],
            "constraints": list(r["constraints"]),
            "suitable_crops": suitable.get(key, []),
            "dominant_crops": dominant.get(key, []),
            "assured_irrigation": r["assured_irrigation"],
        }

    punjab: dict[str, dict] = {}
    for r in rows(select(t.punjab_zones).order_by(t.punjab_zones.c.number)):
        key = ("punjab", r["id"])
        zone = {
            "id": r["id"],
            "number": r["number"],
            "roman": r["roman"],
            "name": r["name"],
            "parent_national_zone": r["parent_national_zone"],
            "districts": zone_districts.get(key, []),
            "district_assignment": r["district_assignment"],
            "annual_rainfall_mm": r["annual_rainfall_mm"],
            "rainfall_reported_as_published": r["rainfall_reported_as_published"],
            "temperature_c": _ordered(r["temperature_c"], PUNJAB_TEMPERATURE_KEYS),
            "soil_texture": _soil_texture(r["soil_texture"], r["dominant_soil"]),
            "dominant_soil": r["dominant_soil"],
        }
        if r["electrical_conductivity_ds_m"] is not None:
            zone["electrical_conductivity_ds_m"] = _ordered(r["electrical_conductivity_ds_m"], RANGE)
        zone["suitable_crops"] = suitable.get(key, [])
        zone["dominant_crops"] = dominant.get(key, [])
        punjab[r["id"]] = zone

    known = {("national", z) for z in national} | {("punjab", z) for z in punjab}
    orphans = sorted(k for k in set(zone_districts) | set(suitable) if k not in known)
    if orphans:
        raise DataIntegrityError(
            "zone_districts / zone_crops reference unknown zones: "
            + ", ".join(f"{layer}:{zone_id}" for layer, zone_id in orphans))

    district_rows = {r["name"]: r for r in rows(select(t.districts).order_by(t.districts.c.name))}
    derived = derive_district_zones(list(national.values()), list(punjab.values()))
    districts: dict[str, dict] = {}
    for name in list(derived) + [n for n in district_rows if n not in derived]:
        r = district_rows[name]
        zones = derived.get(name, {"national_zones": [], "punjab_zones": []})
        districts[name.casefold()] = {
            "name": r["name"],
            "province": r["province"],
            "national_zones": zones["national_zones"],
            "punjab_zones": zones["punjab_zones"],
            "centroid": {"lat": r["lat"], "lon": r["lon"]},
        }

    # Ordered by lineage, so an edited entry keeps its place in the list.
    calendar = [_calendar_entry(r) for r in rows(
        select(t.crop_calendar).join(t.crops, t.crops.c.id == t.crop_calendar.c.crop_id)
        .where(t.crop_calendar.c.valid_to.is_(None), t.crops.c.active)
        .order_by(t.crop_calendar.c.lineage_id))]

    crops = {r["id"]: _crop(r)
             for r in rows(select(t.crops).where(t.crops.c.active).order_by(t.crops.c.id))}
    if not crops:
        raise DataIntegrityError(
            "the knowledge base is empty - run `alembic upgrade head` and "
            "`python scripts/seed_from_json.py`")

    meta_rows = {r["dataset"]: r["meta"] for r in rows(select(t.dataset_meta))}
    missing_meta = [name for name in META_DATASETS if name not in meta_rows]
    if missing_meta:
        raise DataIntegrityError(f"dataset_meta is missing: {', '.join(missing_meta)}")

    # A rule naming a retired crop stays in the database but out of the screen.
    rotation_rules = [dict(r) for r in rows(select(t.rotation_rules).order_by(t.rotation_rules.c.id))
                      if r["previous_crop_id"] in crops and r["next_crop_id"] in crops]

    # Like the rules: a retired crop's template stays stored but is not served.
    activity_templates = [
        {k: r[k] for k in ("id", "crop_id", "province", "water_regime", "title",
                           "reference_season_days", "sowing_months", "source", "confidence",
                           "activities")}
        for r in rows(select(t.activity_templates).order_by(t.activity_templates.c.id))
        if r["crop_id"] in crops]

    return Store(
        rotation_rules=rotation_rules,
        activity_templates=activity_templates,
        crops=crops,
        national_zones=national,
        punjab_zones=punjab,
        districts=districts,
        calendar=calendar,
        meta={name: meta_rows[name] for name in META_DATASETS},
    )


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

    known_districts = {d["name"] for d in store.districts.values()}
    for zone_id, zone in {**store.national_zones, **store.punjab_zones}.items():
        for name in zone.get("districts", []):
            if name not in known_districts:
                problems.append(f"{zone_id} references unknown district '{name}'")

    if problems:
        raise DataIntegrityError(
            "dataset integrity check failed:\n  - " + "\n  - ".join(problems))


def _load_store() -> Store:
    # One snapshot for every query, so a concurrent admin write can never hand
    # the loader half of an edit.
    with get_engine().connect().execution_options(isolation_level="REPEATABLE READ") as conn:
        store = _load(conn)
    _validate(store)
    log.info("loaded datasets: %s", store.counts())
    return store


# ---------------- the per-process TTL cache ----------------

_clock = time.monotonic
_lock = threading.Lock()
_cached: Store | None = None
_loaded_at = 0.0


def _is_fresh() -> bool:
    age = _clock() - _loaded_at
    return _cached is not None and 0 <= age < config.CACHE_TTL_SECONDS


def get_store() -> Store:
    """The loaded Store, re-read from PostgreSQL once it is CACHE_TTL_SECONDS old.

    If a re-read fails the previous load keeps being served (and the failure is
    logged) until the next attempt a TTL later; only the very first load raises.
    """
    global _cached, _loaded_at
    if _is_fresh():
        return _cached
    with _lock:
        if _is_fresh():   # another request re-read it while this one waited
            return _cached
        try:
            store = _load_store()
        except Exception:
            if _cached is None:
                raise
            log.exception("re-reading the knowledge base failed; serving the previous load")
            _loaded_at = _clock()
            return _cached
        _cached, _loaded_at = store, _clock()
        return store


def reload_store() -> Store:
    """Re-read now. Raises if the database cannot be read; the previous load stays cached."""
    global _cached, _loaded_at
    with _lock:
        store = _load_store()
        _cached, _loaded_at = store, _clock()
        return store


def clear_store_cache() -> None:
    """Forget the loaded Store, so the next get_store() reads the database."""
    global _cached
    with _lock:
        _cached = None
