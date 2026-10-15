"""
Script 3: Merge FAOSTAT national yields and CRS Punjab district yields.

Combines:
  1. data/output/yield_observations_faostat.json
  2. data/output/yield_observations_crs_punjab.json

Output:
  data/output/yield_observations.json (ready to replace cropsify-agro-service/data/yield_observations.json)
"""
import argparse
import json
import pathlib
import shutil
import sys

if hasattr(sys.stdout, "reconfigure"):
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "data" / "output"
OUT.mkdir(parents=True, exist_ok=True)
AGRO_DATA = ROOT.parent / "cropsify-agro-service" / "data"


def merge(copy_to_agro: bool = False):
    print("=" * 65)
    print("  Cropsify - Yield Data Merger")
    print("=" * 65)

    faostat_file = OUT / "yield_observations_faostat.json"
    crs_file = OUT / "yield_observations_crs_punjab.json"

    def read_json_safe(p: pathlib.Path):
        try:
            return json.loads(p.read_text(encoding="utf-8"))
        except UnicodeDecodeError:
            return json.loads(p.read_text(encoding="cp1252", errors="replace"))

    all_obs = []

    if faostat_file.exists():
        try:
            f_data = read_json_safe(faostat_file)
            obs = f_data.get("observations", [])
            print(f"[OK] Loaded {len(obs)} FAOSTAT national observations")
            all_obs.extend(obs)
        except Exception as e:
            print(f"[!] Error reading {faostat_file.name}: {e}")
    else:
        print(f"[!] Warning: {faostat_file.name} not found. Run script 1 first.")

    if crs_file.exists():
        try:
            c_data = read_json_safe(crs_file)
            obs = c_data.get("observations", [])
            print(f"[OK] Loaded {len(obs)} CRS Punjab district observations")
            all_obs.extend(obs)
        except Exception as e:
            print(f"[!] Error reading {crs_file.name}: {e}")
    else:
        print(f"[!] Warning: {crs_file.name} not found. Run script 2 first.")

    if not all_obs:
        print("[!] No observations to merge!")
        return

    # Deduplicate by (crop_id, province, district_name, year)
    seen = set()
    deduped = []
    for o in all_obs:
        key = (
            o.get("crop_id"),
            o.get("province"),
            o.get("district_name"),
            o.get("year")
        )
        if key not in seen:
            seen.add(key)
            deduped.append(o)

    # Sort deterministically
    deduped.sort(key=lambda o: (
        o.get("crop_id") or "",
        o.get("year") or 0,
        o.get("province") or "",
        o.get("district_name") or ""
    ))

    output = {
        "meta": {
            "dataset": "yield_observations",
            "status": "VERIFIED - Real Pakistani Agricultural Statistics",
            "description": (
                "Real historical yield observations from FAOSTAT (national 2010-2023) "
                "and Punjab Crop Reporting Service (district level). "
                "Converted to kg/acre (1 maund = 40 kg)."
            ),
            "units": {
                "yield_kg_per_acre": "kg per acre (1 maund = 40 kg)"
            },
            "levels": "province null = national figure; district_name requires province"
        },
        "observations": deduped
    }

    target_out = OUT / "yield_observations.json"
    target_out.write_text(json.dumps(output, indent=2, ensure_ascii=False), encoding="utf-8")

    crops = set(o["crop_id"] for o in deduped)
    districts = set(o["district_name"] for o in deduped if o.get("district_name"))
    years = set(o["year"] for o in deduped if o.get("year"))

    print(f"\n{'-' * 50}")
    print(f"  Target File:  {target_out}")
    print(f"  Total Rows:   {len(deduped)}")
    print(f"  Unique Crops: {len(crops)}")
    print(f"  Districts:    {len(districts)}")
    print(f"  Years Span:   {min(years)} - {max(years)}")
    print(f"{'-' * 50}")

    if copy_to_agro:
        dest_agro = AGRO_DATA / "yield_observations.json"
        if AGRO_DATA.exists():
            shutil.copy2(target_out, dest_agro)
            print(f"[SUCCESS] Copied to main project: {dest_agro}")
        else:
            print(f"[!] Target directory does not exist: {AGRO_DATA}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Merge yield datasets.")
    parser.add_argument("--copy-to-app", action="store_true", help="Copy output to cropsify-agro-service/data/")
    args = parser.parse_args()
    merge(copy_to_agro=args.copy_to_app)
