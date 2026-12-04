"""Pakistani district weather for the wheat model, and the estimate that uses it. No database."""
from __future__ import annotations

import csv

import pytest

from app.services import district_yield, wheat_model, wheat_weather

FAISALABAD = {2017: 3.2779, 2018: 3.206, 2019: 3.1303, 2020: 3.4415,
              2022: 3.2757, 2023: 3.659, 2024: 3.7641, 2025: 3.7863}


def _row(meta: dict, province: str, district: str, year: int, *, complete=True,
         pre_complete=True, value: float = 1.0) -> dict:
    row = {"adm_id": f"PK-{district}", "province": province, "district": district,
           "harvest_year": year, "complete": complete, "pre_complete": pre_complete}
    row |= {f: value for f in meta["features"]}
    return row | {"abs_lat": 31.4, "season_len": 160}


@pytest.fixture
def weather_file(tmp_path, monkeypatch):
    """write(rows) puts a pk_weather_features.csv holding `rows` in place; None = no file."""
    meta = wheat_model.load()["meta"]

    def write(rows: list[dict] | None):
        path = tmp_path / ("pk_weather_features.csv" if rows is not None else "absent.csv")
        if rows is not None:
            with path.open("w", encoding="utf-8", newline="") as fh:
                writer = csv.DictWriter(fh, fieldnames=list(rows[0]))
                writer.writeheader()
                writer.writerows(rows)
        monkeypatch.setattr(wheat_weather, "PATH", path)
        wheat_weather.load.cache_clear()
        return meta

    yield write
    wheat_weather.load.cache_clear()


def test_scenarios_are_every_complete_earlier_season(weather_file):
    meta = wheat_model.load()["meta"]
    rows = [_row(meta, "Punjab", "Faisalabad", y, value=float(y - 2000)) for y in range(2015, 2027)]
    rows[3]["complete"] = False                     # 2018 has a gap in its weather
    weather_file(rows)
    w = wheat_weather.for_season("Punjab", "Faisalabad", 2026)
    assert w["season_years"] == [2015, 2016, 2017, 2019, 2020, 2021, 2022, 2023, 2024, 2025]
    assert len(w["seasons"]) == 10 and set(w["seasons"][0]) == set(meta["inseason_features"])
    assert w["pre_source"] == "this_season" and w["pre"]["prec_pre"] == 26.0
    assert set(w["pre"]) == set(meta["pre_features"])


def test_without_this_seasons_pre_sowing_weather_the_district_median_stands_in(weather_file):
    meta = wheat_model.load()["meta"]
    weather_file([_row(meta, "Punjab", "Faisalabad", y, value=float(y - 2010)) for y in range(2011, 2026)])
    w = wheat_weather.for_season("punjab", "faisalabad", 2027)   # names match case-blind
    assert w["pre_source"] == "climatology"
    assert w["pre"]["prec_pre"] == 8.0                           # median of 1..15


def test_a_district_name_unique_in_pakistan_is_found_without_its_province(weather_file):
    meta = wheat_model.load()["meta"]
    weather_file([_row(meta, "Punjab", "Faisalabad", y) for y in range(2015, 2026)])
    assert wheat_weather.for_season(None, "Faisalabad", 2026) is not None
    assert wheat_weather.for_season("Punjab", "Okara", 2026) is None
    assert wheat_weather.for_season("Punjab", None, 2026) is None


def test_fewer_than_five_past_seasons_or_no_file_gives_no_weather(weather_file):
    meta = wheat_model.load()["meta"]
    weather_file([_row(meta, "Punjab", "Faisalabad", y) for y in range(2021, 2026)])
    assert wheat_weather.for_season("Punjab", "Faisalabad", 2026) is not None   # 5 seasons
    assert wheat_weather.for_season("Punjab", "Faisalabad", 2025) is None       # 4 seasons
    weather_file(None)
    assert wheat_weather.for_season("Punjab", "Faisalabad", 2026) is None


def test_the_estimate_uses_the_weather_and_says_where_it_came_from(weather_file):
    meta = wheat_model.load()["meta"]
    weather_file([_row(meta, "Punjab", "Faisalabad", y) for y in range(2011, 2026)])
    history = {"district": {"years": FAISALABAD, "sources": {"MNFSR"}}}
    weather = wheat_weather.for_season("Punjab", "Faisalabad", 2027)
    est = district_yield.estimate(history, "wheat", 2027, weather=weather)
    run = est["wheat_model"]
    assert est["method"] == "wheat_model" and run["mode"] == "weather_scenarios"
    assert run["scenarios"] == 15 and run["calibration"] is None
    assert est["p10"] < est["kg_per_acre"] < est["p90"]
    assert any("15 past seasons' weather (2011-2025)" in n for n in est["notes"])
    assert any("typical pre-sowing weather stands in" in n for n in est["notes"])
    assert district_yield.method_label(est["method"], run).startswith("wheat model")

    # No weather for the district: the calibrated trend, as before.
    plain = district_yield.estimate(history, "wheat", 2027)
    assert plain["wheat_model"]["mode"] == "trend_only"
