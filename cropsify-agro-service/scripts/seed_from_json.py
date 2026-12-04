"""One-time load of data/*.json into the PostgreSQL knowledge base.

After the first seed PostgreSQL is the source of truth: admin edits land in the
database, not in these files. Seeding again would overwrite those edits, so the
script refuses - and exits non-zero - if any knowledge-base table holds a row.

zone_crop_suitability.json is not loaded (only its provenance block is). Scores
are derived from crops + zones, so storing them would let an edited crop leave
stale scores behind.

Run:  alembic upgrade head && python scripts/seed_from_json.py
"""
from __future__ import annotations

import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from sqlalchemy import func, insert, inspect, select, text  # noqa: E402

from app import tables as t  # noqa: E402
from app.data_loader import derive_district_zones  # noqa: E402
from app.db import get_engine  # noqa: E402

# Seeded calendar rows are the baseline version: valid for any as_of date
# earlier than the first admin edit.
SEED_VALID_FROM = datetime(2000, 1, 1, tzinfo=timezone.utc)

DATASET_FILES = {
    "crops": "crops.json",
    "zones_national": "zones_national.json",
    "zones_punjab": "zones_punjab.json",
    "districts": "districts.json",
    "crop_calendar": "crop_calendar.json",
    "zone_crop_suitability": "zone_crop_suitability.json",
}

GUARDED_TABLES = (t.dataset_meta, t.crops, t.crops_history, t.national_zones, t.punjab_zones,
                  t.districts, t.zone_districts, t.zone_crops, t.crop_calendar, t.kb_audit,
                  t.rotation_rules, t.activity_templates)

# Loaded when present; not a provenance dataset (no dataset_meta row).
ROTATION_RULES_FILE = "rotation_rules.json"
# Loaded when present, like the rotation rules.
ACTIVITY_TEMPLATES_FILE = "activity_templates.json"
TEMPLATE_KEYS = {"id", "crop_id", "province", "water_regime", "title", "reference_season_days",
                 "sowing_months", "source", "confidence", "activities"}

CROP_KEYS = {c.name for c in t.crops.columns}
NATIONAL_KEYS = {c.name for c in t.national_zones.columns} | {"districts", "suitable_crops", "dominant_crops"}
PUNJAB_KEYS = {c.name for c in t.punjab_zones.columns} | {"districts", "suitable_crops", "dominant_crops"}
DISTRICT_KEYS = {"name", "province", "national_zones", "punjab_zones", "centroid"}
CALENDAR_KEYS = {"crop_id", "province", "season", "variant", "sowing", "growth", "harvest",
                 "source", "confidence"}


class SeedRefused(RuntimeError):
    """The seed would lose data or overwrite the database; nothing was written."""


class AlreadySeeded(SeedRefused):
    """The tables already hold rows - the one refusal --if-empty treats as success."""


def _unknown_keys(kind: str, records: list[dict], known: set[str], key: str) -> list[str]:
    """Fields with no column would be silently dropped - report them instead."""
    return [f"{kind} {r.get(key)!r} has unmapped field(s): {sorted(set(r) - known)}"
            for r in records if set(r) - known]


def _check_documents(docs: dict[str, dict]) -> None:
    crops = docs["crops"]["crops"]
    national = docs["zones_national"]["zones"]
    punjab = docs["zones_punjab"]["zones"]
    districts = docs["districts"]["districts"]

    problems = (_unknown_keys("crop", crops, CROP_KEYS, "id")
                + _unknown_keys("national zone", national, NATIONAL_KEYS, "id")
                + _unknown_keys("punjab zone", punjab, PUNJAB_KEYS, "id")
                + _unknown_keys("district", districts, DISTRICT_KEYS, "name")
                + _unknown_keys("calendar entry", docs["crop_calendar"]["entries"],
                                CALENDAR_KEYS, "crop_id"))

    for zone in national + punjab:
        stray = [c for c in zone["dominant_crops"] if c not in zone["suitable_crops"]]
        if stray:
            problems.append(f"{zone['id']} lists {stray} as dominant but not as suitable")

    # District -> zone lists are not stored; the loader derives them from the
    # zone rows. Refuse if that derivation would not reproduce districts.json.
    derived = derive_district_zones(national, punjab)
    if list(derived) != [d["name"] for d in districts]:
        problems.append("districts.json membership/order differs from the zone files")
    for d in districts:
        got = derived.get(d["name"], {})
        for layer in ("national_zones", "punjab_zones"):
            if got.get(layer) != d[layer]:
                problems.append(f"{d['name']}.{layer}: districts.json has {d[layer]}, "
                                f"the zone files give {got.get(layer)}")

    if problems:
        raise SeedRefused("the JSON files do not load cleanly (regenerate with "
                          "scripts/build_districts.py if the zones changed):\n  - "
                          + "\n  - ".join(problems))


def _crop_row(c: dict) -> dict:
    return {
        "id": c["id"],
        "name_en": c["name_en"],
        "name_ur": c.get("name_ur"),
        "scientific_name": c.get("scientific_name"),
        "category": c["category"],
        "season": c["season"],
        "perennial": c.get("perennial", False),
        "stage_days": c["stage_days"],
        "total_growing_period_days": c["total_growing_period_days"],
        "kc": c["kc"],
        "rooting_depth_m": c["rooting_depth_m"],
        "depletion_fraction_p": c["depletion_fraction_p"],
        "water_requirement_mm": c["water_requirement_mm"],
        "yield_response_factor_ky": c.get("yield_response_factor_ky"),
        "temperature_c": c["temperature_c"],
        "soil_ph": c["soil_ph"],
        "soil_texture_preferred": c.get("soil_texture_preferred", []),
        "salinity_threshold_ec_ds_m": c.get("salinity_threshold_ec_ds_m"),
        "notes": c.get("notes"),
        "sources": c.get("sources", []),
    }


def _national_row(z: dict) -> dict:
    return {k: z[k] for k in ("id", "number", "name", "provinces", "annual_rainfall_mm", "climate",
                              "temperature_c", "dominant_soils", "irrigation",
                              "assured_irrigation", "constraints")}


def _punjab_row(z: dict) -> dict:
    row = {k: z[k] for k in ("id", "number", "roman", "name", "parent_national_zone",
                             "district_assignment", "annual_rainfall_mm",
                             "rainfall_reported_as_published", "temperature_c", "soil_texture",
                             "dominant_soil")}
    row["electrical_conductivity_ds_m"] = z.get("electrical_conductivity_ds_m")
    return row


def _calendar_row(e: dict) -> dict:
    sowing, growth, harvest = e["sowing"], e["growth"], e["harvest"]
    return {
        "crop_id": e["crop_id"],
        "province": e["province"],
        "season": e["season"],
        "variant": e.get("variant"),
        "sowing_start_month": sowing["start"]["month"],
        "sowing_start_fortnight": sowing["start"]["fortnight"],
        "sowing_end_month": sowing["end"]["month"],
        "sowing_end_fortnight": sowing["end"]["fortnight"],
        "growth_start_month": growth["start_month"],
        "growth_end_month": growth["end_month"],
        "harvest_start_month": harvest["start"]["month"],
        "harvest_start_fortnight": harvest["start"]["fortnight"],
        "harvest_end_month": harvest["end"]["month"],
        "harvest_end_fortnight": harvest["end"]["fortnight"],
        "sowing_label": sowing["label"],
        "harvest_label": harvest["label"],
        "source": e["source"],
        "confidence": e["confidence"],
        "valid_from": SEED_VALID_FROM,
        "valid_to": None,
    }


def _rotation_rules(data_dir: Path, crop_ids: set[str]) -> list[dict]:
    path = data_dir / ROTATION_RULES_FILE
    if not path.exists():
        return []
    rules = json.loads(path.read_text(encoding="utf-8"))["rules"]
    unknown = sorted({r[key] for r in rules for key in ("previous_crop_id", "next_crop_id")}
                     - crop_ids)
    if unknown:
        raise SeedRefused(f"{ROTATION_RULES_FILE} names unknown crops: {', '.join(unknown)}")
    return rules


def _activity_templates(data_dir: Path, crop_ids: set[str]) -> list[dict]:
    path = data_dir / ACTIVITY_TEMPLATES_FILE
    if not path.exists():
        return []
    templates = json.loads(path.read_text(encoding="utf-8"))["templates"]
    problems = _unknown_keys("activity template", templates, TEMPLATE_KEYS, "id")
    unknown = sorted({tpl["crop_id"] for tpl in templates} - crop_ids)
    if unknown:
        problems.append(f"{ACTIVITY_TEMPLATES_FILE} names unknown crops: {', '.join(unknown)}")
    if problems:
        raise SeedRefused("; ".join(problems))
    return [{k: tpl[k] for k in TEMPLATE_KEYS} for tpl in templates]


def seed(data_dir: Path) -> dict[str, int]:
    docs = {name: json.loads((data_dir / file).read_text(encoding="utf-8"))
            for name, file in DATASET_FILES.items()}
    _check_documents(docs)
    rotation_rules = _rotation_rules(data_dir, {c["id"] for c in docs["crops"]["crops"]})
    activity_templates = _activity_templates(data_dir, {c["id"] for c in docs["crops"]["crops"]})

    national = docs["zones_national"]["zones"]
    punjab = docs["zones_punjab"]["zones"]
    layers = (("national", national), ("punjab", punjab))

    engine = get_engine()
    missing = [tbl.name for tbl in GUARDED_TABLES if not inspect(engine).has_table(tbl.name)]
    if missing:
        raise SeedRefused(f"tables missing ({', '.join(missing)}) - run `alembic upgrade head` first")

    rows = {
        t.dataset_meta: [{"dataset": name, "meta": docs[name]["meta"]} for name in DATASET_FILES],
        t.crops: [_crop_row(c) for c in docs["crops"]["crops"]],
        t.national_zones: [_national_row(z) for z in national],
        t.punjab_zones: [_punjab_row(z) for z in punjab],
        t.districts: [{"name": d["name"], "province": d["province"],
                       "lat": d["centroid"]["lat"], "lon": d["centroid"]["lon"]}
                      for d in docs["districts"]["districts"]],
        t.zone_districts: [{"zone_id": z["id"], "zone_layer": layer, "district_name": name,
                            "position": pos}
                           for layer, zones in layers for z in zones
                           for pos, name in enumerate(z["districts"])],
        t.zone_crops: [{"zone_id": z["id"], "zone_layer": layer, "crop_id": crop_id,
                        "is_dominant": crop_id in z["dominant_crops"], "position": pos,
                        "dominant_position": (z["dominant_crops"].index(crop_id)
                                              if crop_id in z["dominant_crops"] else None)}
                       for layer, zones in layers for z in zones
                       for pos, crop_id in enumerate(z["suitable_crops"])],
        t.crop_calendar: [_calendar_row(e) for e in docs["crop_calendar"]["entries"]],
        **({t.rotation_rules: rotation_rules} if rotation_rules else {}),
        **({t.activity_templates: activity_templates} if activity_templates else {}),
    }

    with engine.begin() as conn:
        # Lock before counting so two deployments seeding at once cannot both
        # see empty tables. Plain reads are not blocked.
        conn.execute(text("LOCK TABLE " + ", ".join(tbl.name for tbl in GUARDED_TABLES)
                          + " IN EXCLUSIVE MODE"))
        populated = {tbl.name: n for tbl in GUARDED_TABLES
                     if (n := conn.scalar(select(func.count()).select_from(tbl)))}
        if populated:
            raise AlreadySeeded(
                "the knowledge base already holds rows ("
                + ", ".join(f"{name}={n}" for name, n in populated.items())
                + "). PostgreSQL is the source of truth after the first seed; "
                "re-seeding would overwrite admin edits.")
        for table, table_rows in rows.items():   # dict order = foreign-key order
            conn.execute(insert(table), table_rows)

    return {table.name: len(table_rows) for table, table_rows in rows.items()}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Seed the agro knowledge base from data/*.json.")
    parser.add_argument("--data-dir", type=Path, default=ROOT / "data")
    parser.add_argument("--if-empty", action="store_true",
                        help="exit 0 instead of 1 when the knowledge base is already seeded "
                             "(container start-up)")
    args = parser.parse_args(argv)
    try:
        counts = seed(args.data_dir)
    except AlreadySeeded as exc:
        if args.if_empty:
            print("knowledge base already seeded - nothing to do")
            return 0
        print(f"seed refused: {exc}", file=sys.stderr)
        return 1
    except SeedRefused as exc:
        print(f"seed refused: {exc}", file=sys.stderr)
        return 1
    print("seeded " + ", ".join(f"{name}={n}" for name, n in counts.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
