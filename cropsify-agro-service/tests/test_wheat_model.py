"""The wheat model's maths, against the figures it was validated on. No database."""
from __future__ import annotations

import json
import logging

import pytest

from app.services import wheat_model

# Faisalabad wheat, t/ha by harvest year (Punjab CRS / MNFSR; no 2020-21 figure).
FAISALABAD = {2017: 3.2779, 2018: 3.206, 2019: 3.1303, 2020: 3.4415,
              2022: 3.2757, 2023: 3.659, 2024: 3.7641, 2025: 3.7863}
T_HA_TO_40KG_PER_ACRE = 1000 / 2.4710538 / 40


@pytest.fixture
def decision(tmp_path, monkeypatch):
    """use(content) points the model at a decision file holding `content`; None = no file."""
    def use(content: dict | str | None) -> None:
        path = tmp_path / "pk_weather_decision.json"
        if content is not None:
            path.write_text(content if isinstance(content, str) else json.dumps(content),
                            encoding="utf-8")
        monkeypatch.setattr(wheat_model, "DECISION_PATH", path)
        wheat_model.load_decision.cache_clear()
    yield use
    wheat_model.load_decision.cache_clear()


def shipped_decision() -> dict:
    return json.loads((wheat_model.ARTIFACT_DIR / "pk_weather_decision.json").read_text("utf-8"))


def test_the_artifacts_load_and_describe_the_booster():
    model = wheat_model.load()
    meta = model["meta"]
    assert model["booster"].num_feature() == len(meta["features"]) == 55
    assert len(meta["pre_features"]) + len(meta["inseason_features"]) == 55
    assert model["trend"] == {"window": 10, "min_years": 5}
    status = wheat_model.status()
    assert status["loaded"] and status["version"].startswith("wheat-trend-ratio-lgbm@")
    assert status["decision_file"] and status["trend_calibrated"]
    assert (status["enable_model"], status["mode"]) == (True, "weather_scenarios")


def test_faisalabad_2027_is_the_bias_corrected_trend():
    # A November 2026 sowing is the 2027 harvest; the latest official one is 2025.
    result = wheat_model.predict(FAISALABAD, 2027)
    assert result["mode"] == "trend_only" and result["ratio"] == 1.0
    assert result["years_used"] == sorted(FAISALABAD)
    cal = result["calibration"]
    assert cal["factors"] == {"p10": 0.9555, "p50": 1.0738, "p90": 1.2291}
    assert cal["years_used"] == [2020, 2022, 2023, 2024, 2025]
    assert cal["forward_only_error"] == {"trend": "10.2%", "corrected": "8.1%"}
    assert (cal["forward_only_coverage"], cal["horizon_years"]) == ("80%", 1)
    per_acre = {k: result[k] * T_HA_TO_40KG_PER_ACRE for k in ("p10", "p50", "p90")}
    assert result["trend"] * T_HA_TO_40KG_PER_ACRE == pytest.approx(39.48, abs=0.01)
    assert per_acre == {"p10": pytest.approx(37.7, abs=0.05), "p50": pytest.approx(42.4, abs=0.05),
                        "p90": pytest.approx(48.5, abs=0.05)}
    # a 10-acre parcel
    assert {k: round(v * 10) for k, v in per_acre.items()} == {"p10": 377, "p50": 424, "p90": 485}


def test_the_factors_come_from_the_decision_file(decision):
    content = shipped_decision()
    content["trend_calibration"] |= {"p10_factor": 0.9, "p50_factor": 1.0, "p90_factor": 1.1}
    decision(content)
    result = wheat_model.predict(FAISALABAD, 2027)
    trend = result["trend"]
    assert (result["p10"], result["p50"], result["p90"]) == pytest.approx(
        (0.9 * trend, trend, 1.1 * trend))


def test_enable_model_false_ignores_supplied_weather_and_true_uses_it(decision):
    meta = wheat_model.load()["meta"]
    weather = {"pre": {f: 0.0 for f in meta["pre_features"]} | {"abs_lat": 31.4, "season_len": 160},
               "seasons": [{f: float(i) for f in meta["inseason_features"]} for i in range(3)]}
    content = shipped_decision()
    decision(content | {"enable_model": False})
    off = wheat_model.predict(FAISALABAD, 2027, weather=weather)
    assert off["mode"] == "trend_only" and off["scenarios"] == 0 and off["calibration"]

    decision(content | {"enable_model": True})
    on = wheat_model.predict(FAISALABAD, 2027, weather=weather)
    assert on["mode"] == "weather_scenarios" and on["scenarios"] == 3
    assert on["p10"] < on["p50"] < on["p90"]
    assert on["calibration"] is None   # the correction is for the trend alone
    assert wheat_model.status()["mode"] == "weather_scenarios"


@pytest.mark.parametrize("content", [
    None,                                                     # no file
    "{not json",
    {"enable_model": "no"},
    {"enable_model": False, "trend_calibration": {"p10_factor": 1.2, "p50_factor": 1.0,
                                                  "p90_factor": 1.1}},
])
def test_without_a_usable_decision_file_the_old_range_is_kept(decision, caplog, content):
    decision(content)
    with caplog.at_level(logging.WARNING, logger=wheat_model.__name__):
        result = wheat_model.predict(FAISALABAD, 2026)
    assert "falls back to the uncorrected trend" in caplog.text
    assert result["calibration"] is None and result["mode"] == "trend_only"
    assert not wheat_model.status()["trend_calibrated"]
    # The trend with the current model's global residual range (its 10th/90th percentile).
    assert result["slope_per_year"] == pytest.approx(0.077, abs=0.001)
    assert result["p50"] == pytest.approx(3.83, abs=0.005)
    assert result["p10"] == pytest.approx(2.99, abs=0.005)
    assert result["p90"] == pytest.approx(4.68, abs=0.005)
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

    with pytest.raises(ValueError, match="pre-season features missing"):
        wheat_model.scenario_ratios({}, seasons)
