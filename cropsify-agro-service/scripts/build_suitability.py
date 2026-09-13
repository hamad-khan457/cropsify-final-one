"""Build data/zone_crop_suitability.json from the zone layers and crops.json.

The scoring rules live in app/services/suitability.py, which the service runs at
request time against PostgreSQL. This script applies the same code to the JSON
seed files, so the committed snapshot stays reviewable alongside them; the
database never stores scores.

Run:  python scripts/build_suitability.py
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
DATA = ROOT / "data"

from app.services.suitability import rows_for_zones  # noqa: E402


def main() -> None:
    crops = {c["id"]: c for c in json.loads((DATA / "crops.json").read_text())["crops"]}
    national = json.loads((DATA / "zones_national.json").read_text())["zones"]
    punjab = json.loads((DATA / "zones_punjab.json").read_text())["zones"]

    rows = rows_for_zones(national, punjab, crops)
    unknown = {crop_id for zone in national + punjab for crop_id in zone["suitable_crops"]
               if crop_id not in crops}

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
