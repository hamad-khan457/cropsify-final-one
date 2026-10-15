"""The satellite rules — ported case for case from the Node API's satellite.test.js."""
from __future__ import annotations

import re

from app.pipeline import rules


def test_severity_follows_mean_ndvi_bands():
    assert rules.severity_for(0.15) == "critical"
    assert rules.severity_for(0.25) == "high"
    assert rules.severity_for(0.35) == "medium"


def test_water_stress_needs_both_low_ndvi_and_negative_ndmi():
    assert rules.likely_cause(0.25, -0.05, None)["cause"] == "water_stress"
    # Wet but sparse is not water stress.
    assert rules.likely_cause(0.25, 0.1, None)["cause"] == "low_vigour"
    assert rules.likely_cause(0.35, 0.1, 40)["cause"] == "rapid_decline"


def test_confirmed_by_contrast_with_the_rest_of_the_parcel():
    v = rules.confirm_zone(0.25, 0.7, 0.9, None, None)
    assert v["confirmed"] is True
    assert re.search(r"0\.25 against 0\.70", v["reason"])


def test_confirmed_by_a_drop_since_the_previous_pass():
    v = rules.confirm_zone(0.35, 0.38, 0.5, 30, "2026-09-01")
    assert v["confirmed"] is True
    assert "30% since the pass on 2026-09-01" in v["reason"]


def test_a_field_low_everywhere_with_nothing_to_compare_is_not_confirmed():
    v = rules.confirm_zone(0.2, 0.22, 0.05, None, None)
    assert v["confirmed"] is False
    assert "bare soil" in v["reason"]


def test_a_whole_parcel_zone_with_a_modest_fall_says_so():
    # The figures from a real bare field near Faisalabad, 2026-10-06.
    v = rules.confirm_zone(0.065, 0.516, 5 / 425, 19.76, "2026-10-01")
    assert v["confirmed"] is False
    assert "nearly the whole parcel, down 19.8% since the pass on 2026-10-01, under the 20%" in v["reason"]
    assert "not distinct" not in v["reason"].lower()


def test_an_unconfirmed_zone_names_the_comparison_it_could_make():
    first = rules.confirm_zone(0.36, 0.42, 0.52, None, None)
    assert first["confirmed"] is False
    assert "no earlier pass to compare with" in first["reason"]
    assert "since the last pass" not in first["reason"]
    later = rules.confirm_zone(0.37, 0.41, 0.23, 4, "2026-09-26")
    assert "no sharp drop since the pass on 2026-09-26" in later["reason"]


def test_contrast_does_not_count_when_almost_none_of_the_parcel_is_outside():
    assert rules.confirm_zone(0.2, 0.7, 0.1, None, None)["confirmed"] is False


def test_cloud_share_from_the_measured_area_clamped():
    assert rules.cloud_pct_for(50, 10000, 10) == 50
    assert rules.cloud_pct_for(0, 10000, 10) == 100
    assert rules.cloud_pct_for(110, 10000, 10) == 0


def test_summary_counts_stressed_pixels_and_skips_a_missing_ndmi():
    s = rules.summarise_pixels([[0, 0, 0.2, None], [0, 0, 0.8, 0.3]])
    assert s == {"pixel_count": 2, "ndvi_mean": 0.5, "ndvi_min": 0.2, "ndvi_max": 0.8,
                 "ndmi_mean": 0.3, "stressed_pct": 50}


def test_rounding_matches_javascript_not_bankers():
    # Python's round(0.5) is 0; JavaScript's Math.round(0.5) is 1. Stored values
    # must not change because the code moved languages.
    assert rules.js_round(0.5) == 1
    assert rules.js_round(2.5) == 3
    assert rules.js_round(-2.5) == -2
    assert rules.r2(12.5 / 100 * 100) == 12.5


def test_inside_ring():
    square = [[0, 0], [10, 0], [10, 10], [0, 10], [0, 0]]
    assert rules.inside_ring(5, 5, square)
    assert not rules.inside_ring(15, 5, square)
