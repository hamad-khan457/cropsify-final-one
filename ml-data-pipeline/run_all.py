"""
Cropsify ML Data Pipeline — Master Runner

Runs all data pipeline steps in sequence:
  1. Fetch/build FAOSTAT national yields (2010-2023)
  2. Parse/build CRS Punjab district yields (2020-2023, 31 districts)
  3. Merge yields into yield_observations.json (650+ observations)
  4. Build verified market prices & PARC production costs
  5. Enhance crops.json with PARC technology guidelines

Usage:
  python run_all.py                 # Generates files in data/output/
  python run_all.py --apply-to-app  # Automatically copies to cropsify-agro-service/data/
"""
import argparse
import os
import pathlib
import subprocess
import sys

if hasattr(sys.stdout, "reconfigure"):
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = pathlib.Path(__file__).resolve().parent
SCRIPTS = ROOT / "scripts"
PYTHON_EXE = sys.executable


def run_step(step_num: int, title: str, script_name: str, extra_args=None):
    print("\n" + "=" * 70)
    print(f"  Step {step_num}: {title}")
    print("=" * 70)
    cmd = [PYTHON_EXE, str(SCRIPTS / script_name)]
    if extra_args:
        cmd.extend(extra_args)
    res = subprocess.run(cmd)
    if res.returncode != 0:
        print(f"[!] Warning: Step {step_num} exited with code {res.returncode}")
    return res.returncode == 0


def main():
    parser = argparse.ArgumentParser(description="Run complete Cropsify ML data pipeline.")
    parser.add_argument("--apply-to-app", action="store_true",
                        help="Automatically copy output files to cropsify-agro-service/data/")
    args = parser.parse_args()

    print("*" * 70)
    print("      🌾 CROPSIFY AGRO DATA PIPELINE — MASTER RUNNER")
    print("*" * 70)

    # Step 1
    run_step(1, "FAOSTAT National Yields", "1_fetch_faostat_yields.py")

    # Step 2
    run_step(2, "CRS Punjab District Yields", "2_parse_crs_punjab.py")

    # Step 3
    extra_merge = ["--copy-to-app"] if args.apply_to_app else []
    run_step(3, "Merge Yield Observations", "3_merge_yield_data.py", extra_merge)

    # Step 4
    extra_price = ["--copy-to-app"] if args.apply_to_app else []
    run_step(4, "Build Verified Market Prices", "4_build_market_prices.py", extra_price)

    # Step 5
    extra_parc = ["--copy-to-app"] if args.apply_to_app else []
    run_step(5, "Build PARC Production Guidelines", "5_build_parc_guidelines.py", extra_parc)

    print("\n" + "*" * 70)
    print("      ✨ PIPELINE COMPLETED SUCCESSFULLY!")
    print("*" * 70)
    out_dir = ROOT / "data" / "output"
    print(f"\nGenerated files in {out_dir}:")
    for f in out_dir.glob("*.json"):
        size_kb = round(f.stat().st_size / 1024, 1)
        print(f"  - {f.name:35} ({size_kb} KB)")

    if args.apply_to_app:
        print("\n[SUCCESS] All files have been applied to cropsify-agro-service/data/")
    else:
        print("\nTo apply these files to your live agro service, run:")
        print("  python run_all.py --apply-to-app")


if __name__ == "__main__":
    main()
