"""Stage 2's choice of yield source, the harvest year, and the district-yield importer.

The first half needs no database. The importer tests reuse test_admin.py's
throwaway schema.
"""
from __future__ import annotations

import csv
import json
from datetime import date
from pathlib import Path

import pytest
from sqlalchemy import func, select

from app import tables as t
from app.services import calendar as cal
from app.services import district_yield
from scripts import import_district_yields as importer
from tests.test_admin import client, kb  # noqa: F401

ROOT = Path(__file__).resolve().parents[1]


def history(**levels: dict[int, float]) -> dict:
    return {level: {"years": years, "sources": {f"{level} source"}} for level, years in levels.items()}


# --------------------------------------------------------------------------- #
# Which figure stands for the coming harvest
# --------------------------------------------------------------------------- #

def test_wheat_with_five_district_harvests_uses_the_bias_corrected_trend():
    h = history(district={y: 1300 + 30 * (y - 2020) for y in range(2020, 2026)},
                province={2025: 1200}, national={2025: 1100})
    est = district_yield.estimate(h, "wheat", 2026)
    assert (est["method"], est["basis"]) == ("wheat_model", "district")
    run = est["wheat_model"]
    factors = run["calibration"]["factors"]
    assert run["mode"] == "trend_only" and run["trend_kg_per_acre"] == pytest.approx(1480)
    assert (est["p10"], est["kg_per_acre"], est["p90"]) == pytest.approx(
        (1480 * factors["p10"], 1480 * factors["p50"], 1480 * factors["p90"]))
    assert district_yield.method_label(est["method"], run) == (
        "district trend, bias-corrected (weather model tested: trend more accurate for Pakistan)")
    assert "bias-corrected" in est["range_basis"]
    assert any("8.1% against 10.2% uncorrected" in n and "80% of the time" in n
               for n in est["notes"])
    assert not any("years past the last official harvest" in n for n in est["notes"])
    assert est["observations"] == {"crop": 8, "province": 1, "district": 6}


def test_two_years_past_the_last_harvest_says_the_correction_was_tested_one_ahead():
    h = history(district={y: 1300 + 30 * (y - 2020) for y in range(2020, 2026)})
    est = district_yield.estimate(h, "wheat", 2027)
    assert any("tested 1 year ahead, but 2027 is 2 years past the last official harvest (2025)"
               in n for n in est["notes"])


def test_the_uncorrected_trend_keeps_its_old_label():
    run = {"mode": "trend_only", "calibration": None}
    assert district_yield.method_label("wheat_model", run) == district_yield.TREND_ONLY_LABEL


def test_wheat_with_four_harvests_and_other_crops_use_the_district_average():
    four = {2022: 1000, 2023: 1100, 2024: 1200, 2025: 1300}
    wheat = district_yield.estimate(history(district=four), "wheat", 2026)
    maize = district_yield.estimate(history(district={**four, 2018: 1, 2019: 1}), "maize", 2026)
    for est in (wheat, maize):
        assert (est["method"], est["kg_per_acre"]) == ("district_avg_4yr", 1150)
        # lowest and highest of the four harvests - no bias factor
        assert (est["p10"], est["p90"]) == (1000, 1300) and est["years_used"] == [2022, 2023, 2024, 2025]
        assert est["wheat_model"] is None
    assert any("needs 5 district harvests" in n for n in wheat["notes"])


def test_a_november_2026_sowing_projects_the_trend_to_2027():
    wheat = {"sowing": {"start": {"month": 11, "fortnight": 1}, "end": {"month": 12, "fortnight": 2}},
             "harvest": {"start": {"month": 4, "fortnight": 1}, "end": {"month": 5, "fortnight": 1}}}
    year = cal.harvest_year_for(wheat, date(2026, 10, 17), 11)
    assert year == 2027
    linear = {y: 1000 + 20 * (y - 2016) for y in range(2016, 2026)}   # data ends 2025
    est = district_yield.estimate(history(district=linear), "wheat", year)
    # the line extended to 2027 itself (1220), not to "last data year + 1" (1200)
    assert est["harvest_year"] == 2027
    assert est["wheat_model"]["trend_kg_per_acre"] == pytest.approx(1220)


def test_the_average_falls_back_district_province_national():
    one_district_year = history(district={2025: 900}, province={2024: 1000, 2025: 1200},
                                national={2025: 800})
    est = district_yield.estimate(one_district_year, "maize", 2026)
    assert (est["method"], est["kg_per_acre"]) == ("province_avg_4yr", 1100)

    est = district_yield.estimate(history(national={2023: 700, 2025: 900}), "maize", 2026)
    assert (est["method"], est["basis"], est["kg_per_acre"]) == ("national_avg_4yr", "national", 800)
    assert district_yield.estimate(history(national={2026: 700}), "maize", 2026) is None
    assert district_yield.estimate(None, "maize", 2026) is None


@pytest.mark.parametrize("today,sowing_month,expected", [
    (date(2026, 10, 16), None, 2027),   # wheat window opening now -> the 2027 harvest
    (date(2026, 10, 16), 11, 2027),
    (date(2026, 5, 1), None, 2027),     # window already shut this year -> next sowing
    (date(2026, 1, 10), 11, 2027),
    (date(2026, 1, 10), None, 2026),    # Nov-Dec window still open in January
])
def test_the_harvest_year_follows_the_sowing(today, sowing_month, expected):
    wheat = {"sowing": {"start": {"month": 10, "fortnight": 2}, "end": {"month": 1, "fortnight": 1}},
             "harvest": {"start": {"month": 4, "fortnight": 1}, "end": {"month": 5, "fortnight": 1}}}
    assert cal.harvest_year_for(wheat, today, sowing_month) == expected


def test_a_kharif_crop_is_harvested_the_year_it_is_sown():
    rice = {"sowing": {"start": {"month": 6, "fortnight": 1}, "end": {"month": 7, "fortnight": 1}},
            "harvest": {"start": {"month": 10, "fortnight": 2}, "end": {"month": 11, "fortnight": 2}}}
    assert cal.harvest_year_for(rice, date(2026, 10, 16)) == 2027
    assert cal.harvest_year_for(rice, date(2026, 3, 1)) == 2026


# --------------------------------------------------------------------------- #
# The importer: pure row building
# --------------------------------------------------------------------------- #

def _csv_row(**over) -> dict:
    row = {"province": "Punjab", "district": "Okara", "crop": "Wheat", "year": "2023-24",
           "area_ha": "100", "production_t": "350", "yield_t_ha": "3.5", "use_for_average": "True",
           "source_name": "test source", "page": "4.0"}
    return {**row, **over}


def test_rows_are_converted_aggregated_and_mapped():
    crop_map = json.loads((ROOT / "data/district_yields/crop_map.json").read_text(encoding="utf-8"))
    rows = [
        _csv_row(),
        _csv_row(district="Kot Addu", area_ha="300", production_t="1350", yield_t_ha="4.5"),
        _csv_row(crop="Rice", area_ha="10", production_t="20", yield_t_ha="2.0"),
        _csv_row(crop="Mango"),
        _csv_row(use_for_average="False"),
    ]
    built = importer.build_rows(rows, crop_map, {"Okara": "Punjab"})
    obs = built["observations"]
    okara_wheat = next(o for o in obs if o["crop_id"] == "wheat" and o["district_name"] == "Okara")
    assert okara_wheat["year"] == 2024
    assert okara_wheat["yield_kg_per_acre"] == pytest.approx(3.5 * 404.6856, abs=0.1)

    # Kot Addu has no knowledge-base district, but counts towards Punjab: 1700 t / 400 ha.
    punjab = next(o for o in obs if o["crop_id"] == "wheat" and o["province"] == "Punjab"
                  and o["district_name"] is None)
    assert punjab["yield_kg_per_acre"] == pytest.approx(4.25 * 404.6856, abs=0.1)
    assert ("Punjab", "Kot Addu") in built["unmatched_districts"]

    # Milled rice is stored as paddy, once per rice crop id.
    rice = [o for o in obs if o["district_name"] == "Okara" and o["crop_id"].startswith("rice")]
    assert {o["crop_id"] for o in rice} == {"rice_basmati", "rice_coarse"}
    assert all(o["yield_kg_per_acre"] == pytest.approx(2.0 * 404.6856 * 1.5, abs=0.1) for o in rice)
    assert built["skipped_crops"] == {"Mango": 1}


def test_the_shipped_csv_covers_faisalabad_wheat():
    with (ROOT / "data/district_yields" / importer.CSV_FILE).open(encoding="utf-8") as f:
        years = sorted(importer.harvest_year(r["year"]) for r in csv.DictReader(f)
                       if r["crop"] == "Wheat" and r["district"] == "Faisalabad"
                       and r["use_for_average"] == "True")
    assert years == [2017, 2018, 2019, 2020, 2022, 2023, 2024, 2025]


# --------------------------------------------------------------------------- #
# The importer against the database
# --------------------------------------------------------------------------- #

def test_the_import_adds_once_and_retires_the_placeholders(kb):
    from scripts.seed_training_data import seed_training
    seed_training(ROOT / "data", train=False)   # the placeholders the import replaces

    def counts():
        with kb.connect() as conn:
            yo = t.yield_observations
            return (conn.scalar(select(func.count()).select_from(yo)),
                    conn.scalar(select(func.count()).select_from(yo).where(
                        yo.c.source.startswith(importer.PLACEHOLDER_PREFIX), yo.c.active)))

    first = importer.import_yields(engine=kb)
    total, active_placeholders = counts()
    assert first["inserted"] > 5000 and active_placeholders == 0
    assert first["placeholders_deactivated"] == 21

    again = importer.import_yields(engine=kb)
    assert again["inserted"] == 0 and again["already_present"] == first["candidates"]
    assert counts() == (total, 0)

    with kb.connect() as conn:
        rows = district_yield.load_history(conn, ["wheat"], district="Faisalabad", province="Punjab")
    est = district_yield.estimate(rows["wheat"], "wheat", 2026)   # no weather: trend_only
    assert est["method"] == "wheat_model"
    # The 38.7 x 40 kg/acre trend, times the decision file's bias correction when it has one.
    cal = est["wheat_model"]["calibration"]
    factor = cal["factors"]["p50"] if cal else 1.0
    assert est["kg_per_acre"] / 40 == pytest.approx(38.7 * factor, abs=0.05)


def test_border_districts_are_in_their_own_provinces():
    districts = {d["name"]: d["province"] for d in json.loads(
        (ROOT / "data/districts.json").read_text(encoding="utf-8"))["districts"]}
    for name in ("Mirpur Khas", "Umerkot", "Tharparkar"):
        assert districts[name] == "Sindh", name
    for name in ("Barkhan", "Kohlu", "Musakhel"):
        assert districts[name] == "Balochistan", name


def test_district_rows_follow_a_corrected_province(kb):
    yo, d = t.yield_observations, t.districts
    importer.import_yields(engine=kb)   # already loaded above; adds nothing
    with kb.begin() as conn:
        conn.execute(d.update().where(d.c.name == "Okara").values(province="Sindh"))
    try:
        report = importer.import_yields(engine=kb)
        assert report["province_corrected"] > 0 and report["inserted"] == 0
        with kb.connect() as conn:
            provinces = set(conn.scalars(select(yo.c.province).where(yo.c.district_name == "Okara")))
        assert provinces == {"Sindh"}
        assert importer.import_yields(engine=kb)["province_corrected"] == 0
    finally:
        with kb.begin() as conn:
            conn.execute(d.update().where(d.c.name == "Okara").values(province="Punjab"))
        assert importer.import_yields(engine=kb)["province_corrected"] > 0
