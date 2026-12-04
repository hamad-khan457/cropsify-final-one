"""End-to-end checks for the agro-zone service and its datasets."""
from __future__ import annotations

import pytest
from fastapi.testclient import TestClient

from app.data_loader import get_store
from app.main import app
from app.services.calendar import window_contains_month

API = "/api/v1"


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


@pytest.fixture(scope="module")
def store():
    return get_store()


# --------------------------------------------------------------------------- #
# Dataset integrity
# --------------------------------------------------------------------------- #

def test_datasets_load_and_cross_validate(store):
    counts = store.counts()
    assert counts["crops"] == 21
    assert counts["national_zones"] == 10
    assert counts["punjab_zones"] == 14
    assert counts["districts"] > 100
    assert counts["calendar_entries"] > 50
    assert counts["suitability_rows"] > 100


def test_every_zone_crop_exists(store):
    for zone in {**store.national_zones, **store.punjab_zones}.values():
        for crop_id in zone["suitable_crops"]:
            assert crop_id in store.crops, f"{zone['id']} -> {crop_id}"


def test_every_district_resolves_to_at_least_one_zone(store):
    for district in store.districts.values():
        assert district["national_zones"] or district["punjab_zones"], district["name"]


def test_every_district_has_a_centroid(store):
    missing = [d["name"] for d in store.districts.values() if not d.get("centroid")]
    assert not missing, f"districts without centroids: {missing}"


def test_stage_days_sum_to_total(store):
    for crop in store.crops.values():
        summed = sum(crop["stage_days"][s]["typical"]
                     for s in ("initial", "development", "mid_season", "late_season"))
        total = crop["total_growing_period_days"]["typical"]
        assert summed == total, (
            f"{crop['id']}: stages sum to {summed} but total says {total}")


def test_total_typical_sits_inside_its_own_range(store):
    for crop in store.crops.values():
        t = crop["total_growing_period_days"]
        assert t["min"] <= t["typical"] <= t["max"], crop["id"]


def test_stage_ranges_are_ordered(store):
    for crop in store.crops.values():
        for name, rng in crop["stage_days"].items():
            assert rng["min"] <= rng["typical"] <= rng["max"], f"{crop['id']}.{name}"


def test_punjab_zones_nest_inside_national_zones(store):
    for zone in store.punjab_zones.values():
        assert zone["parent_national_zone"] in store.national_zones


def test_every_crop_has_at_least_one_calendar_entry(store):
    covered = {e["crop_id"] for e in store.calendar}
    missing = set(store.crops) - covered
    assert not missing, f"crops with no calendar entry: {sorted(missing)}"


# --------------------------------------------------------------------------- #
# Window maths
# --------------------------------------------------------------------------- #

@pytest.mark.parametrize("month,expected", [(10, True), (11, True), (12, True),
                                            (6, False), (1, False)])
def test_window_contains_month_simple(month, expected):
    window = {"start": {"month": 10, "fortnight": 2},
              "end": {"month": 12, "fortnight": 1}, "label": ""}
    assert window_contains_month(window, month) is expected


@pytest.mark.parametrize("month,expected", [(11, True), (12, True), (1, True),
                                            (2, True), (6, False)])
def test_window_contains_month_wrapping(month, expected):
    """Sugarcane harvest runs November -> March, wrapping the year end."""
    window = {"start": {"month": 11, "fortnight": 1},
              "end": {"month": 3, "fortnight": 2}, "label": ""}
    assert window_contains_month(window, month) is expected


# --------------------------------------------------------------------------- #
# Endpoints
# --------------------------------------------------------------------------- #

def test_health(client):
    r = client.get(f"{API}/health")
    assert r.status_code == 200
    assert r.json()["status"] == "ok"


def test_list_crops_and_filter_by_season(client):
    r = client.get(f"{API}/crops", params={"season": "rabi"})
    assert r.status_code == 200
    assert all(c["season"] == "rabi" for c in r.json())
    assert any(c["id"] == "wheat" for c in r.json())


def test_get_crop_404(client):
    assert client.get(f"{API}/crops/quinoa").status_code == 404


def test_crop_cycle_projection(client):
    r = client.get(f"{API}/crops/wheat/cycle", params={"sowing_date": "2026-11-15"})
    assert r.status_code == 200
    body = r.json()
    assert body["total_days"] == 150
    assert body["harvest_date"] == "2027-04-13"
    assert [s["stage"] for s in body["stages"]] == [
        "initial", "development", "mid_season", "late_season"]


def test_wheat_punjab_activity_template(client):
    r = client.get(f"{API}/crops/wheat/activities", params={"province": "punjab"})
    assert r.status_code == 200
    body = r.json()
    assert body["id"] == "wheat-punjab-irrigated"
    acts = body["activities"]
    # Sowing first, harvest last, and every step names where it came from.
    assert acts[0]["activity_type"] == "sowing" and acts[-1]["activity_type"] == "harvest"
    assert all(a["source"] and a["confidence"] in ("high", "medium", "low") for a in acts)
    # Crown-root irrigation is fixed in days after sowing, not stretched with the season.
    cri = next(a for a in acts if a["activity_type"] == "irrigation")
    assert (cri["day"], cri["anchor"]) == (22, "sowing")
    assert [a["day"] for a in acts] == sorted(a["day"] for a in acts)


def test_activity_template_is_absent_not_invented(client):
    # No guide transcribed for Sindh wheat yet, nor for rainfed Punjab wheat: 404,
    # and the plan generator keeps its generic schedule.
    assert client.get(f"{API}/crops/wheat/activities", params={"province": "Sindh"}).status_code == 404
    assert client.get(f"{API}/crops/wheat/activities",
                      params={"province": "Punjab", "water_regime": "rainfed"}).status_code == 404
    assert client.get(f"{API}/crops/quinoa/activities", params={"province": "Punjab"}).status_code == 404


def test_activity_template_fallback_is_opt_in_and_labelled(client):
    url = f"{API}/crops/cotton/activities"
    # Without the flag a province with no guide stays a 404.
    assert client.get(url, params={"province": "Balochistan"}).status_code == 404
    r = client.get(url, params={"province": "Balochistan", "fallback": "true"})
    assert r.status_code == 200
    body = r.json()
    # The Punjab guide, still saying it is Punjab's, marked as lent.
    assert (body["id"], body["province"], body["fallback_for"]) == (
        "cotton-punjab-irrigated", "Punjab", "Balochistan")
    # A province's own guide wins over the fallback, and is not marked.
    own = client.get(f"{API}/crops/sugarcane/activities",
                     params={"province": "Sindh", "fallback": "true"}).json()
    assert (own["id"], own["fallback_for"]) == ("sugarcane-sindh-irrigated", None)
    # No Punjab guide for the crop: nothing to lend.
    assert client.get(f"{API}/crops/rice_coarse/activities",
                      params={"province": "Balochistan", "fallback": "true"}).status_code == 404


def test_activity_template_is_only_given_to_its_own_season(client):
    url = f"{API}/crops/maize/activities"
    # The Punjab maize guide is for spring sowing (January-February).
    spring = client.get(url, params={"province": "Punjab", "sowing_from": 1, "sowing_to": 2})
    assert spring.status_code == 200 and spring.json()["sowing_months"] == [1, 2]
    # Autumn maize (July-August) gets no guide rather than spring's dates and advice.
    assert client.get(url, params={"province": "Punjab", "sowing_from": 7,
                                   "sowing_to": 8}).status_code == 404
    # Nor does a province borrowing it for an autumn crop.
    assert client.get(url, params={"province": "Sindh", "fallback": "true",
                                   "sowing_from": 7, "sowing_to": 8}).status_code == 404
    # A window wrapping past December still finds the wheat guide (Oct-Dec).
    assert client.get(f"{API}/crops/wheat/activities",
                      params={"province": "Punjab", "sowing_from": 12, "sowing_to": 1}).status_code == 200
    # Without a window the season is not checked.
    assert client.get(url, params={"province": "Punjab"}).status_code == 200


# Guides for a season the crop calendar does not have yet, so they are never
# served. Shrink-only: add the calendar entry (through the admin calendar API)
# and remove the line.
KNOWN_UNSERVED_TEMPLATES = {
    "mungbean-punjab-irrigated": "spring moong (March); the calendar has only kharif moong",
    "sugarcane-khyber-pakhtunkhwa-irrigated": "September planting; the calendar has only spring planting",
}


def test_activity_template_file_matches_the_contract():
    import json
    from pathlib import Path

    from app.models import ActivityTemplate
    root = Path(__file__).resolve().parents[1] / "data"
    doc = json.loads((root / "activity_templates.json").read_text(encoding="utf-8"))
    crops = {c["id"]: c for c in json.loads((root / "crops.json").read_text(encoding="utf-8"))["crops"]}
    entries = json.loads((root / "crop_calendar.json").read_text(encoding="utf-8"))["entries"]
    calendar = {(e["crop_id"], e["province"]) for e in entries}

    def window(e):
        first, last = e["sowing"]["start"]["month"], e["sowing"]["end"]["month"]
        return {(first - 1 + i) % 12 + 1 for i in range((last - first) % 12 + 1)}
    step_keys = set(ActivityTemplate.model_fields["activities"].annotation.__args__[0].model_fields)
    ids = [tpl["id"] for tpl in doc["templates"]]
    assert len(ids) == len(set(ids)), "duplicate template ids"
    for tpl in doc["templates"]:
        ActivityTemplate(**tpl)   # raises on a bad field
        tid, acts = tpl["id"], tpl["activities"]
        slug = tpl["province"].casefold().replace(" ", "-")
        assert tid == f"{tpl['crop_id']}-{slug}-{tpl['water_regime']}", tid
        assert "fallback_for" not in tpl, f"{tid}: fallback_for is set by the service, not the file"
        # A crop the service knows, in a province whose calendar grows it.
        assert (tpl["crop_id"], tpl["province"]) in calendar, tid
        # Which season it was written for, and that season is one its own
        # province actually sows in - otherwise it would never be served there.
        assert tpl.get("sowing_months"), f"{tid}: no sowing_months"
        assert tid in KNOWN_UNSERVED_TEMPLATES or any(set(tpl["sowing_months"]) & window(e) for e in entries
                   if (e["crop_id"], e["province"]) == (tpl["crop_id"], tpl["province"])), tid
        ref = tpl["reference_season_days"]
        assert ref == crops[tpl["crop_id"]]["total_growing_period_days"]["typical"], tid
        assert all(set(a) <= step_keys for a in acts), f"{tid}: unknown step key"
        assert all(a["source"].strip() and a["details"].strip() for a in acts), tid
        # Sowing first at day 0, harvest last at the season's end, in date order.
        # The plan generator caps every step at the season length, so a step
        # past it would land on the harvest day.
        assert (acts[0]["activity_type"], acts[0]["day"]) == ("sowing", 0), tid
        assert [a["activity_type"] for a in acts].count("sowing") == 1, tid
        assert (acts[-1]["activity_type"], acts[-1]["day"]) == ("harvest", ref), tid
        assert [a["day"] for a in acts] == sorted(a["day"] for a in acts), tid
        assert any(a["activity_type"] == "pest_control" for a in acts), tid
    assert set(KNOWN_UNSERVED_TEMPLATES) <= set(ids), "a known-unserved guide is gone: drop its line"


def test_resolve_by_district(client):
    r = client.get(f"{API}/zones/resolve", params={"district": "Okara"})
    assert r.status_code == 200
    body = r.json()
    assert body["province"] == "Punjab"
    assert {z["id"] for z in body["punjab_zones"]} & {"PB-VIII"}


def test_resolve_by_latlon(client):
    """A point near Faisalabad should land in the Northern Irrigated Plain."""
    r = client.get(f"{API}/zones/resolve", params={"lat": 31.42, "lon": 73.08})
    assert r.status_code == 200
    body = r.json()
    assert body["district"] == "Faisalabad"
    assert body["distance_km"] < 5
    assert "AEZ-IV" in {z["id"] for z in body["national_zones"]}
    assert body["warning"]


def test_resolve_unknown_district(client):
    assert client.get(f"{API}/zones/resolve", params={"district": "Atlantis"}).status_code == 404


def test_zone_detail_lists_subzones(client):
    r = client.get(f"{API}/zones/AEZ-IV")
    assert r.status_code == 200
    body = r.json()
    assert body["layer"] == "national"
    assert any(z["id"] == "PB-X" for z in body["punjab_subzones"])


def test_calendar_for_month(client):
    """November is the big wheat-sowing month across the country."""
    r = client.get(f"{API}/calendar/month/11")
    assert r.status_code == 200
    crops = {e["crop_id"] for e in r.json()}
    assert "wheat" in crops


def test_calendar_harvest_phase(client):
    r = client.get(f"{API}/calendar/month/4",
                   params={"province": "Punjab", "phase": "harvest"})
    assert r.status_code == 200
    assert "wheat" in {e["crop_id"] for e in r.json()}


# --------------------------------------------------------------------------- #
# The filter
# --------------------------------------------------------------------------- #

def test_filter_requires_a_location(client):
    assert client.post(f"{API}/filter", json={}).status_code == 422


def test_filter_by_district_returns_ranked_hits(client):
    r = client.post(f"{API}/filter", json={"district": "Sheikhupura", "season": "kharif"})
    assert r.status_code == 200
    body = r.json()
    assert body["count"] > 0
    scores = [h["score"] for h in body["results"]]
    assert scores == sorted(scores, reverse=True)
    assert "rice_basmati" in {h["crop_id"] for h in body["results"]}


def test_filter_prefers_the_punjab_subzone_layer(client):
    r = client.post(f"{API}/filter", json={"district": "Chakwal"})
    body = r.json()
    hit = next(h for h in body["results"] if h["crop_id"] == "groundnut")
    assert hit["zone_layer"] == "punjab"
    assert hit["zone_id"] == "PB-XIII"


def test_filter_respects_max_duration(client):
    r = client.post(f"{API}/filter",
                    json={"district": "Multan", "max_duration_days": 120})
    for hit in r.json()["results"]:
        assert hit["total_growing_period_days"] <= 120
    assert "sugarcane" not in {h["crop_id"] for h in r.json()["results"]}


def test_filter_sowing_month_narrows_results(client):
    wide = client.post(f"{API}/filter", json={"district": "Okara", "limit": 100})
    narrow = client.post(f"{API}/filter",
                         json={"district": "Okara", "sowing_month": 11, "limit": 100})
    assert narrow.json()["count"] <= wide.json()["count"]
    for hit in narrow.json()["results"]:
        assert hit["calendar"] is not None


def test_filter_salinity_penalises_sensitive_crops(client):
    """At EC 7 dS/m, barley (threshold 8) should out-rank onion (threshold 1.2)."""
    r = client.post(f"{API}/filter", json={
        "district": "Bhakkar", "soil_ec_ds_m": 7.0, "min_score": 0.0, "limit": 100})
    hits = {h["crop_id"]: h for h in r.json()["results"]}
    if "barley" in hits and "onion" in hits:
        assert hits["barley"]["score"] > hits["onion"]["score"]
    assert any("salinity" in p for h in hits.values() for p in h["penalties"])


def test_filter_water_shortfall_is_flagged(client):
    r = client.post(f"{API}/filter", json={
        "district": "Rahim Yar Khan", "available_water_mm": 300,
        "min_score": 0.0, "limit": 100})
    hits = {h["crop_id"]: h for h in r.json()["results"]}
    if "sugarcane" in hits:
        assert any("available water" in p for p in hits["sugarcane"]["penalties"])


def test_filter_by_zone_id_skips_resolution(client):
    r = client.post(f"{API}/filter", json={"zone_id": "PB-XII"})
    body = r.json()
    assert body["resolution"] is None
    assert all(h["zone_id"] == "PB-XII" for h in body["results"])


def test_filter_unknown_zone_404(client):
    assert client.post(f"{API}/filter", json={"zone_id": "PB-XXX"}).status_code == 404


def test_get_and_post_filter_agree(client):
    a = client.post(f"{API}/filter", json={"district": "Multan", "season": "kharif"}).json()
    b = client.get(f"{API}/filter",
                   params={"district": "Multan", "season": "kharif"}).json()
    assert [h["crop_id"] for h in a["results"]] == [h["crop_id"] for h in b["results"]]


def test_sources_endpoint_names_pmd_and_fao(client):
    body = client.get(f"{API}/sources").json()
    blob = str(body).lower()
    assert "pakistan meteorological department" in blob
    assert "fao" in blob


# --------------------------------------------------------------------------- #
# Soil texture handling
# --------------------------------------------------------------------------- #

def test_sandy_is_not_treated_as_sandy_loam():
    """A plain substring test would call these a match; they are not."""
    from app.services import soil
    penalty, note = soil.mismatch_penalty("sandy", ["sandy loam", "loam"])
    assert penalty > 0
    assert note is not None


def test_exact_texture_match_is_free():
    from app.services import soil
    penalty, note = soil.mismatch_penalty("Sandy Loam", ["sandy loam"])
    assert penalty == 0.0 and note is None


def test_far_texture_mismatch_costs_more_than_a_near_one():
    from app.services import soil
    near, _ = soil.mismatch_penalty("loam", ["sandy loam"])
    far, _ = soil.mismatch_penalty("sand", ["clay"])
    assert 0 < near < far


def test_unknown_texture_is_ignored_rather_than_penalised():
    from app.services import soil
    assert soil.mismatch_penalty("volcanic ash", ["loam"]) == (0.0, None)


def test_sandy_parcel_penalises_a_loam_crop_in_the_filter(client):
    r = client.post("/api/v1/filter", json={
        "district": "Bhakkar", "soil_texture": "sandy", "min_score": 0.0, "limit": 100})
    hits = {h["crop_id"]: h for h in r.json()["results"]}
    # Bhakkar is scored in its nearest Punjab sub-zone, PB-IX (Thal - gram), whose list has
    # no cotton; wheat (prefers loam, clay loam, sandy loam) is the loam crop there.
    assert "wheat" in hits
    assert any("texture" in p for p in hits["wheat"]["penalties"]), hits["wheat"]["penalties"]
    if "pearl_millet" in hits:
        assert not hits["pearl_millet"]["penalties"] or all(
            "texture" not in p for p in hits["pearl_millet"]["penalties"])
