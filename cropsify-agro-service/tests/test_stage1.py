"""Stage 1 of the recommender: zone choice, water, rotation, sowing windows, exclusions.

Runs against the throwaway test schema that tests/test_admin.py resets, migrates and
seeds (its `kb` and `client` fixtures are reused).
"""
from __future__ import annotations

import pytest

from app import config
from tests.test_admin import ADMIN, API, AUTH, audit_rows_since, client, kb, last_audit_id, reload  # noqa: F401

PB_I_RAINFALL = 230   # Cholistan desert, as published


def screen(client, **body) -> dict:
    r = client.post(f"{API}/filter", json=body)
    assert r.status_code == 200, r.text
    return r.json()


def hits(body: dict) -> dict[str, dict]:
    return {h["crop_id"]: h for h in body["results"]}


def excluded(body: dict) -> dict[str, str]:
    return {e["crop_id"]: e["reason"] for e in body["excluded"]}


def square(lat: float, lon: float, half: float = 0.002) -> list[dict]:
    return [{"lat": lat - half, "lon": lon - half}, {"lat": lat - half, "lon": lon + half},
            {"lat": lat + half, "lon": lon + half}, {"lat": lat + half, "lon": lon - half}]


@pytest.fixture(scope="module")
def districts(client):
    return {d["name"]: d for d in client.get(f"{API}/zones/districts").json()}


@pytest.fixture(scope="module")
def water_need(client):
    return {c["id"]: c["water_requirement_mm"]["min"] for c in client.get(f"{API}/crops").json()}


# --------------------------------------------------------------------------- #
# Which zone is scored
# --------------------------------------------------------------------------- #

def test_a_punjab_subzone_is_scored_instead_of_the_national_zone(client):
    body = screen(client, district="Islamabad", min_score=0, limit=100)
    assert [z["id"] for z in body["resolution"]["national_zones"]] == ["AEZ-V"]
    assert [z["id"] for z in body["resolution"]["punjab_zones"]] == ["PB-XIV"]
    selection = body["zone_selection"]
    assert (selection["zone_id"], selection["zone_layer"], selection["alternatives"]) == (
        "PB-XIV", "punjab", [])
    assert body["results"] and {h["zone_id"] for h in body["results"]} == {"PB-XIV"}


def test_a_district_without_a_subzone_is_scored_in_its_national_zone(client):
    body = screen(client, district="Peshawar", min_score=0, limit=100)
    selection = body["zone_selection"]
    assert (selection["zone_id"], selection["zone_layer"]) == ("AEZ-IV", "national")
    assert {h["zone_id"] for h in body["results"]} == {"AEZ-IV"}


def test_several_subzones_pick_the_nearest_and_name_the_others(client):
    body = screen(client, district="Sahiwal", min_score=0, limit=100)
    listed = {z["id"] for z in body["resolution"]["punjab_zones"]}
    selection = body["zone_selection"]
    assert listed == {"PB-VI", "PB-VII", "PB-VIII"}
    assert {selection["zone_id"]} | {a["zone_id"] for a in selection["alternatives"]} == listed
    assert all(selection["distance_km"] <= a["distance_km"] for a in selection["alternatives"])
    assert {h["zone_id"] for h in body["results"]} == {selection["zone_id"]}
    assert any("passed over" in w for w in body["warnings"])


def test_a_boundary_is_placed_by_its_centroid(client, districts):
    okara = districts["Okara"]["centroid"]
    lat, lon = okara["lat"] + 0.01, okara["lon"] - 0.01
    resolution = screen(client, boundary=square(lat, lon))["resolution"]
    assert resolution["district"] == "Okara" and resolution["method"].startswith("boundary")
    assert resolution["point"] == {"lat": pytest.approx(lat), "lon": pytest.approx(lon)}
    assert resolution["other_districts"] == []


def test_a_boundary_reaching_into_another_district_names_both(client, districts):
    a, b = districts["Lahore"]["centroid"], districts["Kasur"]["centroid"]
    strip = [{"lat": a["lat"], "lon": a["lon"] - 0.001}, {"lat": a["lat"], "lon": a["lon"] + 0.001},
             {"lat": b["lat"], "lon": b["lon"] + 0.001}, {"lat": b["lat"], "lon": b["lon"] - 0.001}]
    resolution = screen(client, boundary=strip)["resolution"]
    assert {resolution["district"], *resolution["other_districts"]} >= {"Lahore", "Kasur"}
    assert "straddle" in resolution["warning"]


# --------------------------------------------------------------------------- #
# Water from the irrigation source
# --------------------------------------------------------------------------- #

def test_a_rainfed_parcel_is_judged_on_zone_rainfall_alone(client, water_need):
    body = screen(client, zone_id="PB-I", irrigation="rainfed", min_score=0, limit=100)
    assert "rainfed" in body["water_basis"]
    assert body["results"]
    for hit in body["results"]:
        estimated = [p for p in hit["penalties"] if p.startswith("estimated water")]
        assert bool(estimated) == (water_need[hit["crop_id"]] > PB_I_RAINFALL), hit


def test_tubewell_adds_a_share_of_the_need_and_canal_is_assured(client, water_need):
    share = config.TUBEWELL_WATER_SHARE
    tubewell = screen(client, zone_id="PB-I", irrigation="tubewell", min_score=0, limit=100)
    for hit in tubewell["results"]:
        need = water_need[hit["crop_id"]]
        short = PB_I_RAINFALL + share * need < need
        assert any(p.startswith("estimated water") for p in hit["penalties"]) == short, hit

    canal = screen(client, zone_id="PB-I", irrigation="canal", min_score=0, limit=100)
    assert "assured" in canal["water_basis"]
    assert not any("water" in p for h in canal["results"] for p in h["penalties"])

    measured = screen(client, zone_id="PB-I", irrigation="rainfed", available_water_mm=5000,
                      min_score=0, limit=100)
    assert measured["water_basis"].startswith("measured")
    assert not any("water" in p for h in measured["results"] for p in h["penalties"])


# --------------------------------------------------------------------------- #
# Rotation
# --------------------------------------------------------------------------- #

def test_rice_is_not_recommended_straight_after_rice(client):
    query = {"district": "Sheikhupura", "season": "kharif", "min_score": 0, "limit": 100}
    assert "rice_basmati" in hits(screen(client, **query))
    body = screen(client, **query, previous_crops=["rice_basmati"])
    assert not {"rice_basmati", "rice_coarse"} & set(hits(body))
    assert "rice straight after rice" in excluded(body)["rice_basmati"]


def test_previous_crops_match_by_name_and_older_seasons_weigh_half(client):
    query = {"district": "Okara", "season": "rabi", "min_score": 0, "limit": 100}
    base = hits(screen(client, **query))["wheat"]["score"]
    last = hits(screen(client, **query, previous_crops=["Wheat"]))["wheat"]
    older = hits(screen(client, **query, previous_crops=["Onion (dry)", "wheat"]))["wheat"]
    assert last["score"] == pytest.approx(round(base - 0.15, 3))
    assert older["score"] == pytest.approx(round(base - 0.075, 3))
    assert any(p.startswith("rotation: Wheat was grown last season") for p in last["penalties"])


def test_a_legume_before_a_cereal_earns_a_bonus(client):
    base = hits(screen(client, district="Okara", min_score=0, limit=100))
    after = hits(screen(client, district="Okara", min_score=0, limit=100, previous_crops=["Gram"]))
    for crop_id in ("wheat", "maize"):
        assert after[crop_id]["score"] == pytest.approx(min(1.0, base[crop_id]["score"] + 0.05))
        assert any(r.startswith("rotation: Gram") for r in after[crop_id]["reasons"])
    assert after["potato"]["score"] == base["potato"]["score"]


def test_an_unrecognised_previous_crop_is_reported(client):
    body = screen(client, district="Okara", previous_crops=["banana"])
    assert any("banana" in w for w in body["warnings"])


# --------------------------------------------------------------------------- #
# Exclusions and sowing windows
# --------------------------------------------------------------------------- #

def test_excluded_crops_say_why(client):
    body = screen(client, district="Multan", max_duration_days=150, min_score=0, limit=100)
    assert excluded(body)["sugarcane"] == "needs 400 days; only 150 available"

    body = screen(client, district="Sheikhupura", season="rabi", min_score=0, limit=100)
    assert excluded(body)["rice_basmati"] == "kharif crop; you asked for rabi"

    strict = screen(client, district="Okara", min_score=0.99, limit=100)
    below = {c for c, reason in excluded(strict).items() if "below the minimum" in reason}
    assert below and not below & set(hits(strict))
    zone_crops = set(client.get(f"{API}/zones/PB-VIII").json()["suitable_crops"])
    assert set(hits(strict)) | set(excluded(strict)) == zone_crops   # nothing vanishes silently


def test_a_sowing_month_outside_the_window_is_a_penalty_not_an_exclusion(client):
    query = {"district": "Okara", "season": "rabi", "min_score": 0, "limit": 100}
    base = hits(screen(client, **query))["wheat"]["score"]   # Punjab: mid-October to early December
    assert hits(screen(client, **query, sowing_month=11))["wheat"]["score"] == base

    near = hits(screen(client, **query, sowing_month=9))["wheat"]    # one fortnight early
    assert near["score"] == pytest.approx(round(base - 0.10, 3))
    assert any("sowing outside the recommended window" in p for p in near["penalties"])

    far = hits(screen(client, **query, sowing_month=7))["wheat"]
    assert far["score"] == pytest.approx(round(base - 0.25, 3))


def test_sowing_soon_keeps_only_windows_that_open_in_time(client):
    query = {"district": "Okara", "min_score": 0, "limit": 100}
    autumn = screen(client, **query, sowing_within_days=30, reference_date="2026-10-01")
    assert "wheat" in hits(autumn)
    spring = screen(client, **query, sowing_within_days=30, reference_date="2026-05-01")
    assert excluded(spring)["wheat"] == "no sowing window opens in the next 30 days"
    assert "wheat" in hits(screen(client, **query, sowing_within_days=365))


# --------------------------------------------------------------------------- #
# Admin tooling
# --------------------------------------------------------------------------- #

def test_zone_coverage_lists_the_active_crops_a_zone_leaves_out(client):
    r = client.get(f"{API}/admin/zones/coverage", headers=AUTH)
    assert r.status_code == 200, r.text
    rows = {z["zone_id"]: z for z in r.json()}
    assert len(rows) == 24
    active = {c["id"] for c in client.get(f"{API}/crops").json()}
    listed = set(client.get(f"{API}/zones/PB-VIII").json()["suitable_crops"])
    assert set(rows["PB-VIII"]["missing_crops"]) == active - listed
    assert rows["PB-VIII"]["listed_crops"] == len(listed)
    assert client.get(f"{API}/admin/zones/coverage").status_code == 401


def test_rotation_rules_are_edited_audited_and_served_after_reload(client, kb):
    # Last in the module: it blocks wheat after wheat.
    start = last_audit_id(kb)
    [rule] = client.get(f"{API}/admin/rotation-rules", headers=AUTH,
                        params={"previous_crop_id": "wheat", "next_crop_id": "wheat"}).json()
    assert rule["verdict"] == "discouraged"
    fields = {k: rule[k] for k in ("previous_crop_id", "next_crop_id", "reason", "source")}

    r = client.put(f"{API}/admin/rotation-rules/{rule['id']}", headers=AUTH,
                   json={"admin_user_id": ADMIN, "rule": {**fields, "verdict": "blocked"}})
    assert r.status_code == 200, r.text
    query = {"district": "Okara", "season": "rabi", "min_score": 0, "limit": 100,
             "previous_crops": ["wheat"]}
    assert "wheat" in hits(screen(client, **query))   # the cached Store until a reload
    reload(client)
    assert "wheat" in excluded(screen(client, **query))

    rules_url = f"{API}/admin/rotation-rules"
    for bad in ({**fields, "verdict": "maybe"}, {**fields, "next_crop_id": "quinoa", "verdict": "blocked"}):
        assert client.post(rules_url, headers=AUTH, json={"admin_user_id": ADMIN, "rule": bad}).status_code == 422
    duplicate = client.post(rules_url, headers=AUTH,
                            json={"admin_user_id": ADMIN, "rule": {**fields, "verdict": "blocked"}})
    assert duplicate.status_code == 409
    created = client.post(rules_url, headers=AUTH, json={"admin_user_id": ADMIN, "rule": {
        "previous_crop_id": "barley", "next_crop_id": "barley", "verdict": "discouraged",
        "reason": "test", "source": "test"}})
    assert created.status_code == 201, created.text
    assert client.request("DELETE", f"{rules_url}/{created.json()['record_id']}", headers=AUTH,
                          json={"admin_user_id": ADMIN}).status_code == 200

    assert [(a.action, a.table_name) for a in audit_rows_since(kb, start)] == [
        ("update", "rotation_rules"), ("create", "rotation_rules"), ("delete", "rotation_rules")]
    assert client.get(rules_url).status_code == 401
