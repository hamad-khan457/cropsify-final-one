"""The wheat model's maths, against the figures it was validated on. No database."""
from __future__ import annotations

import pytest

from app.services import wheat_model

# Faisalabad wheat, t/ha by harvest year (Punjab CRS / MNFSR; no 2020-21 figure).
FAISALABAD = {2017: 3.2779, 2018: 3.206, 2019: 3.1303, 2020: 3.4415,
              2022: 3.2757, 2023: 3.659, 2024: 3.7641, 2025: 3.7863}
T_HA_TO_40KG_PER_ACRE = 1000 / 2.4710538 / 40


def test_the_artifacts_load_and_describe_the_booster():
    model = wheat_model.load()
    meta = model["meta"]
    assert model["booster"].num_feature() == len(meta["features"]) == 55
    assert len(meta["pre_features"]) + len(meta["inseason_features"]) == 55
    assert model["trend"] == {"window": 10, "min_years": 5}
    status = wheat_model.status()
    assert status["loaded"] and status["version"].startswith("wheat-trend-ratio-lgbm@")


def test_faisalabad_2026_matches_the_published_example():
    result = wheat_model.predict(FAISALABAD, 2026)
    assert result["mode"] == "trend_only" and result["ratio"] == 1.0
    assert result["slope_per_year"] == pytest.approx(0.077, abs=0.001)
    assert result["p50"] == pytest.approx(3.83, abs=0.005)
    assert result["p10"] == pytest.approx(2.69, abs=0.005)
    assert result["p90"] == pytest.approx(5.02, abs=0.005)
    # 40 kg units per acre, and a 10-acre parcel
    assert result["p50"] * T_HA_TO_40KG_PER_ACRE == pytest.approx(38.7, abs=0.05)
    assert result["p50"] * T_HA_TO_40KG_PER_ACRE * 10 == pytest.approx(387, abs=0.5)


def test_only_harvests_before_the_target_count_and_at_most_ten():
    history = {y: 1000 + 10 * (y - 2000) for y in range(2000, 2030)}
    fitted = wheat_model.fit_trend(history, 2026)
    assert fitted["years_used"] == list(range(2016, 2026))
    assert fitted["trend"] == pytest.approx(1260)


def test_fewer_than_five_harvests_gives_no_trend():
    four = {2022: 3.3, 2023: 3.4, 2024: 3.5, 2025: 3.6}
    assert wheat_model.fit_trend(four, 2026) is None
    assert wheat_model.predict(four, 2026) is None


def test_the_trend_is_held_inside_the_historical_range():
    steep = {2021: 1.0, 2022: 1.0, 2023: 1.0, 2024: 1.0, 2025: 5.0}
    fitted = wheat_model.fit_trend(steep, 2030)
    assert fitted["clipped"] and fitted["trend"] == pytest.approx(1.2 * 5.0)


def test_weather_scenarios_run_the_booster_once_per_past_season():
    meta = wheat_model.load()["meta"]
    pre = {f: 0.0 for f in meta["pre_features"]} | {"abs_lat": 31.4, "season_len": 160}
    seasons = [{f: float(i) for f in meta["inseason_features"]} for i in range(3)]
    ratios = wheat_model.scenario_ratios(pre, seasons)
    assert len(ratios) == 3 and all(0.0 < r < 3.0 for r in ratios)

    result = wheat_model.predict(FAISALABAD, 2026, weather={"pre": pre, "seasons": seasons})
    assert result["mode"] == "weather_scenarios" and result["scenarios"] == 3
    assert result["p10"] < result["p50"] < result["p90"]

    with pytest.raises(ValueError, match="pre-season features missing"):
        wheat_model.scenario_ratios({}, seasons)
