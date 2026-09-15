"""The yield model and the water-stress factor, on hand-built data (no database)."""
from __future__ import annotations

import json

import pytest

from app.services import yield_model as ym
from app.services.recommend import water_stress


def obs(kg: float, *, crop: str = "wheat", province: str | None = None,
        district: str | None = None, year: int = 2024) -> ym.Observation:
    return ym.Observation(crop, province, district, year, kg)


def test_unknown_crop_has_no_prediction():
    params = ym.fit([obs(1000)])
    assert ym.predict(params, "cotton", year=2024) is None


def test_partial_pooling_matches_the_formula():
    # level 1300; Punjab residual 300 shrunk by 1/(1+2) -> 100;
    # district residual 1600 - 1300 - 100 = 200 shrunk by 1/3 -> 66.7
    params = ym.fit([obs(1000), obs(1600, province="Punjab", district="Okara")], k=2.0)

    national = ym.predict(params, "wheat", province="Sindh", year=2024)
    assert (national["kg_per_acre"], national["basis"]) == (1300.0, "national")

    province = ym.predict(params, "wheat", province="Punjab", year=2024)
    assert (province["kg_per_acre"], province["basis"]) == (1400.0, "province")

    district = ym.predict(params, "wheat", province="Punjab", district="Okara", year=2024)
    assert (district["kg_per_acre"], district["basis"]) == (1466.7, "district")
    assert district["observations"] == {"crop": 2, "province": 1, "district": 1}


def test_more_district_observations_earn_more_trust():
    predictions = []
    for n in (1, 4, 16):
        rows = [obs(1000)] + [obs(1600, province="Punjab", district="Okara")] * n
        params = ym.fit(rows, k=2.0)
        predictions.append(ym.predict(params, "wheat", province="Punjab", district="Okara",
                                      year=2024)["kg_per_acre"])
    assert predictions == sorted(predictions) and predictions[-1] < 1600


def test_trend_is_projected_and_extrapolation_is_bounded():
    rows = [obs(1000 + 20 * i, year=2020 + i) for i in range(5)]
    params = ym.fit(rows)
    crop = params["crops"]["wheat"]
    assert (crop["slope"], crop["reference_year"]) == (pytest.approx(20.0), 2024)
    assert ym.predict(params, "wheat", year=2024)["kg_per_acre"] == 1080.0
    assert ym.predict(params, "wheat", year=2026)["kg_per_acre"] == 1120.0
    assert ym.predict(params, "wheat", year=2040)["kg_per_acre"] == 1180.0   # +5 years at most


def test_trend_needs_three_years_and_is_capped():
    assert ym.fit([obs(1000, year=2023), obs(3000, year=2024)])["crops"]["wheat"]["slope"] == 0.0
    steep = ym.fit([obs(1000, year=2022), obs(2000, year=2023), obs(3000, year=2024)])
    assert steep["crops"]["wheat"]["slope"] == pytest.approx(ym.MAX_TREND_FRACTION * 2000)


def test_training_without_repeats_is_not_cross_validated():
    params, metrics = ym.train([obs(1200), obs(750, crop="cotton")])
    assert metrics["cross_validation"] is None and metrics["note"]
    assert metrics["selected_k"] == ym.DEFAULT_K and metrics["training_rows"] == 2
    assert ym.predict(params, "cotton", year=2024)["kg_per_acre"] == 750.0


def test_training_cross_validates_and_picks_k_from_the_grid():
    rows = [obs(1200), obs(750, crop="cotton")]
    for district, base in (("Okara", 1500), ("Multan", 1300), ("Sahiwal", 1450)):
        rows += [obs(base + d, province="Punjab", district=district, year=2020 + i)
                 for i, d in enumerate((-40, 10, 30, -20))]
    rows += [obs(900 + d, province="Sindh", year=2021 + i) for i, d in enumerate((0, 25, -25))]

    params, metrics = ym.train(rows)
    cv = metrics["cross_validation"]
    assert metrics["selected_k"] in ym.K_GRID
    assert cv["method"] == "leave-one-out"
    assert cv["evaluated_rows"] == len(rows) - 1   # cotton's single row cannot be held out
    assert cv["mae_kg_per_acre"] < cv["baseline_mae_kg_per_acre"]
    assert {k["k"] for k in metrics["k_search"]} == set(ym.K_GRID)
    json.dumps(params)   # stored as JSONB
    json.dumps(metrics)


def test_large_training_sets_use_k_fold():
    rows = [obs(1000 + (i % 7) * 10, province="Punjab", district=f"D{i % 30}", year=2015 + i % 10)
            for i in range(320)]
    _, metrics = ym.train(rows)
    assert metrics["cross_validation"]["method"] == "10-fold"


def test_training_on_nothing_is_an_error():
    with pytest.raises(ValueError):
        ym.train([])


@pytest.mark.parametrize("available,expected", [
    (None, 1.0),     # unknown supply: no adjustment
    (400, 1.0),      # meets the minimum need
    (300, 0.7),      # 75% of need, Ky 1.2 -> 1 - 1.2 x 0.25
    (0, 0.0),        # floored at zero
])
def test_fao33_water_stress(available, expected):
    crop = {"water_requirement_mm": {"min": 400, "max": 600}, "yield_response_factor_ky": 1.2}
    factor, note = water_stress(crop, available)
    assert factor == pytest.approx(expected)
    assert (note is None) == (expected == 1.0)
