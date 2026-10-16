"""Load the official district crop yields into yield_observations.

Source: data/district_yields/district_crop_yields_by_year.csv - MNFSR "Crops Area &
Production (District Wise)" 2022-23 and 2024-25 for every province, plus the Punjab
Crop Reporting Service's wheat estimates back to 2016-17 (see the README beside it).
Only rows the dataset marks `use_for_average` are read.

Three levels are written, which is what the yield stage reads
(app/services/district_yield.py):

  district   one row per crop, district and harvest year, where the knowledge base
             knows the district (data/district_yields/crop_map.json aliases spellings)
  province   per crop, province and year: total production / total area of every
             district in the file, including districts the knowledge base lacks
  national   the same over all four provinces

The year stored is the harvest year: the 2016-17 season is 2017. Yields are converted
to kg/acre on the basis the crop's mandi price is quoted on (paddy, phutti).

Idempotent: a row whose (crop, province, district, year, source) is already present is
left alone, so this runs on every container start and only ever adds. The first run
that adds official rows also switches the placeholder seed rows to inactive - they
stay in the table, with their audit trail, out of every average. Every insert is one
transaction with a kb_audit row, like an admin import through the API.

    python scripts/import_district_yields.py [--dry-run]
"""
from __future__ import annotations

import argparse
import csv
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from sqlalchemy import func, insert, inspect, select, text, update  # noqa: E402

from app import tables as t  # noqa: E402
from app.db import get_engine  # noqa: E402

DATA_DIR = ROOT / "data" / "district_yields"
CSV_FILE = "district_crop_yields_by_year.csv"
KG_PER_ACRE_PER_T_HA = 1000 / 2.4710538   # 404.6856
AGGREGATE_SOURCE = ("Cropsify: production / area summed over the districts of "
                    "MNFSR and Punjab CRS district tables")
PLACEHOLDER_PREFIX = "Placeholder seed value"
IMPORTER = "system:import_district_yields"
YO = t.yield_observations


def harvest_year(season: str) -> int:
    """'2016-17' -> 2017. Rabi wheat sown in 2016 is harvested, and reported, in 2017."""
    return int(season[:4]) + 1


def _kg_per_acre(t_ha: float, factor: float) -> float:
    return round(t_ha * KG_PER_ACRE_PER_T_HA * factor, 1)


def build_rows(csv_rows: list[dict], crop_map: dict, kb_districts: dict[str, str]) -> dict:
    """The observations to store, plus what was skipped and why. Pure: no database."""
    crops = crop_map["crops"]
    aliases = {k: v for k, v in crop_map.get("district_aliases", {}).items() if not k.startswith("_")}
    observations: list[dict] = []
    skipped_crops: Counter = Counter()
    unmatched_districts: set[tuple[str, str]] = set()
    moved_province: set[tuple[str, str, str]] = set()
    totals: dict[tuple, list[float]] = defaultdict(lambda: [0.0, 0.0, 0])   # production, area, n

    for r in csv_rows:
        if r["use_for_average"] != "True":
            continue
        spec = crops.get(r["crop"])
        if spec is None:
            skipped_crops[r["crop"]] += 1
            continue
        area, production = float(r["area_ha"]), float(r["production_t"])
        if area <= 0 or production <= 0:
            continue
        year = harvest_year(r["year"])
        factor = spec.get("basis_factor", 1.0)
        for key in ((r["crop"], r["province"], year), (r["crop"], None, year)):
            acc = totals[key]
            acc[0] += production
            acc[1] += area
            acc[2] += 1

        name = aliases.get(r["district"], r["district"])
        kb_province = kb_districts.get(name)
        if kb_province is None:
            unmatched_districts.add((r["province"], r["district"]))
            continue
        if kb_province != r["province"]:
            # The knowledge base files this district under another province. The row
            # follows the knowledge base, which is what zone resolution will report.
            moved_province.add((r["district"], r["province"], kb_province))
        notes = (f"{r['crop']} {r['year']}: {area:g} ha, {production:g} t "
                 f"({float(r['yield_t_ha']):.4f} t/ha)"
                 + (f", p.{int(float(r['page']))}" if r.get("page") else ""))
        if spec.get("basis_note"):
            notes += f"; {spec['basis_note']}"
        for crop_id in spec["crop_ids"]:
            observations.append({
                "crop_id": crop_id, "province": kb_province, "district_name": name, "year": year,
                "yield_kg_per_acre": _kg_per_acre(float(r["yield_t_ha"]), factor),
                "source": r["source_name"], "notes": notes, "active": True,
            })

    for (crop, province, year), (production, area, n) in sorted(
            totals.items(), key=lambda kv: (kv[0][0], kv[0][1] or "", kv[0][2])):
        spec = crops[crop]
        level = province or "Pakistan"
        notes = (f"{crop} {year - 1}-{str(year)[2:]}, {level}: {production:,.0f} t over "
                 f"{area:,.0f} ha from {n} district(s)")
        if spec.get("basis_note"):
            notes += f"; {spec['basis_note']}"
        for crop_id in spec["crop_ids"]:
            observations.append({
                "crop_id": crop_id, "province": province, "district_name": None, "year": year,
                "yield_kg_per_acre": _kg_per_acre(production / area, spec.get("basis_factor", 1.0)),
                "source": AGGREGATE_SOURCE, "notes": notes, "active": True,
            })

    return {"observations": observations, "skipped_crops": dict(skipped_crops),
            "unmatched_districts": sorted(unmatched_districts),
            "moved_province": sorted(moved_province)}


def _follow_district_provinces(conn) -> list:
    """District rows take their district's province from the knowledge base.

    A row is stored under the province the knowledge base gave its district at
    import time. When an admin corrects a district's province, its rows follow
    here, so the yield stage still finds them and the next import does not add a
    second copy under the new province. Audited like any other write.
    """
    d = t.districts
    moved = conn.execute(
        update(YO).where(YO.c.district_name == d.c.name, YO.c.province != d.c.province)
        .values(province=d.c.province, updated_at=func.now())
        .returning(YO.c.id, YO.c.district_name, YO.c.province)).all()
    if moved:
        conn.execute(insert(t.kb_audit).values(
            admin_user_id=IMPORTER, action="update", table_name=YO.name,
            record_id=f"province_follows_district:{len(moved)}", before=None,
            after={"count": len(moved),
                   "districts": sorted({f"{r.district_name} -> {r.province}" for r in moved})}))
    return moved


def _key(row) -> tuple:
    return (row["crop_id"], row["province"] or "", row["district_name"] or "", row["year"],
            row["source"])


def import_yields(data_dir: Path = DATA_DIR, *, dry_run: bool = False, engine=None) -> dict:
    engine = engine or get_engine()
    if not inspect(engine).has_table(YO.name):
        raise SystemExit("yield_observations is missing - run `alembic upgrade head` first")
    crop_map = json.loads((data_dir / "crop_map.json").read_text(encoding="utf-8"))
    with (data_dir / CSV_FILE).open(encoding="utf-8", newline="") as f:
        csv_rows = list(csv.DictReader(f))

    with engine.begin() as conn:
        known_crops = set(conn.scalars(select(t.crops.c.id)))
        kb_districts = dict(conn.execute(select(t.districts.c.name, t.districts.c.province)).all())
        built = build_rows(csv_rows, crop_map, kb_districts)
        rows = [r for r in built["observations"] if r["crop_id"] in known_crops]
        missing_crops = sorted({r["crop_id"] for r in built["observations"]} - known_crops)

        # Two containers starting together must not both insert the same rows.
        conn.execute(text(f"LOCK TABLE {YO.name} IN SHARE ROW EXCLUSIVE MODE"))
        report_fixes = [] if dry_run else _follow_district_provinces(conn)
        existing = {_key(r) for r in conn.execute(
            select(YO.c.crop_id, YO.c.province, YO.c.district_name, YO.c.year, YO.c.source)).mappings()}
        had_official = conn.scalar(select(YO.c.id).where(
            YO.c.source.in_({r["source"] for r in rows})).limit(1)) is not None
        new = [r for r in rows if _key(r) not in existing]

        report = {"read": len(csv_rows), "candidates": len(rows), "inserted": 0,
                  "already_present": len(rows) - len(new), "new": len(new),
                  "placeholders_deactivated": 0,
                  "skipped_crops": built["skipped_crops"], "unknown_crop_ids": missing_crops,
                  "unmatched_districts": built["unmatched_districts"],
                  "district_province_differs": built["moved_province"],
                  "province_corrected": len(report_fixes)}
        if dry_run or not new:
            return report

        conn.execute(insert(YO), new)
        report["inserted"] = len(new)
        deactivated = []
        if not had_official:
            deactivated = list(conn.scalars(
                update(YO).where(YO.c.source.startswith(PLACEHOLDER_PREFIX), YO.c.active.is_(True))
                .values(active=False).returning(YO.c.id)))
        report["placeholders_deactivated"] = len(deactivated)
        conn.execute(insert(t.kb_audit).values(
            admin_user_id=IMPORTER, action="import", table_name=YO.name,
            record_id=f"district_yields:{len(new)}", before=None,
            after={"count": len(new), "file": CSV_FILE, "placeholders_deactivated": deactivated}))
    return report


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Load official district yields.")
    parser.add_argument("--data-dir", type=Path, default=DATA_DIR)
    parser.add_argument("--dry-run", action="store_true", help="report, write nothing")
    args = parser.parse_args(argv)
    report = import_yields(args.data_dir, dry_run=args.dry_run)
    if args.dry_run:
        print(f"dry run: would add {report['new']} of {report['candidates']} rows")
    print(f"district yields: {report['inserted']} added, {report['already_present']} already "
          f"present, {report['placeholders_deactivated']} placeholder row(s) deactivated")
    if report["unmatched_districts"]:
        print(f"  {len(report['unmatched_districts'])} district(s) not in the knowledge base "
              "(counted in province and national figures only): "
              + ", ".join(f"{d} ({p})" for p, d in report["unmatched_districts"]))
    if report["province_corrected"]:
        print(f"  {report['province_corrected']} district row(s) moved to their district's "
              "corrected province")
    for district, csv_province, kb_province in report["district_province_differs"]:
        print(f"  note: the source lists {district} under {csv_province}; the knowledge base "
              f"files it under {kb_province}")
    if report["unknown_crop_ids"]:
        print(f"  crop ids missing from the knowledge base: {', '.join(report['unknown_crop_ids'])}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
