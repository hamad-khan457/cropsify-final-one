"""The recommendation pipeline end to end, and the admin path for its training data.

Runs against the throwaway test schema that tests/test_admin.py resets, migrates and
seeds (its `kb` and `client` fixtures are reused), plus the pipeline's starter data.
"""
from __future__ import annotations

from pathlib import Path

import pytest
from sqlalchemy import func, select, text, update

from app import config
from app import tables as t
from app.services import yield_model
from tests.test_admin import ADMIN, API, AUTH, audit_rows_since, client, kb, last_audit_id  # noqa: F401

ROOT = Path(__file__).resolve().parents[1]
RECOMMEND_TOKEN = "test-recommend-token"
REC = {"X-Service-Token": RECOMMEND_TOKEN}
OKARA = {"district": "Okara", "season": "rabi", "sowing_month": 11}   # a short, wheat-led list
OKARA_RABI = {"district": "Okara", "season": "rabi"}                  # a longer list to rank


@pytest.fixture(scope="module", autouse=True)
def pipeline(kb):
    with pytest.MonkeyPatch.context() as mp:
        mp.setattr(config, "RECOMMEND_SERVICE_TOKEN", RECOMMEND_TOKEN)
        from scripts.seed_training_data import seed_training
        seed_training(ROOT / "data")
        yield


def recommend(client, **body):
    r = client.post(f"{API}/recommend", headers=REC, json=body)
    assert r.status_code == 200, r.text
    return r.json()


def by_crop(body: dict) -> dict[str, dict]:
    return {rec["crop_id"]: rec for rec in body["recommendations"]}


def admin(client, method: str, path: str, **body):
    return client.request(method, f"{API}/admin/training{path}", headers=AUTH,
                          json={"admin_user_id": ADMIN, **body})


def wheat_observation(**changes) -> dict:
    return {"crop_id": "wheat", "province": "Punjab", "district_name": "Okara", "year": 2023,
            "yield_kg_per_acre": 1500, "source": "pipeline test", **changes}


# --------------------------------------------------------------------------- #
# /recommend
# --------------------------------------------------------------------------- #

@pytest.mark.parametrize("headers", [{}, {"X-Service-Token": "wrong"}, AUTH],
                         ids=["missing", "wrong", "admin-token"])
def test_recommend_requires_its_own_token(client, headers):
    r = client.post(f"{API}/recommend", headers=headers, json=OKARA)
    assert r.status_code == 401


def test_recommend_is_disabled_without_a_configured_token(client, monkeypatch):
    monkeypatch.setattr(config, "RECOMMEND_SERVICE_TOKEN", "")
    assert client.post(f"{API}/recommend", headers={"X-Service-Token": ""},
                       json=OKARA).status_code == 401


def test_every_stage_contributes_to_each_recommendation(client):
    body = recommend(client, **OKARA_RABI, area_acres=12.5)
    assert body["resolution"]["district"] == "Okara"
    assert body["shortlist_count"] > 3 and body["count"] == 3
    assert body["pipeline"]["yield_model"]["training_rows"] == 21
    assert len(body["pipeline"]["stages"]) == 4

    recs = body["recommendations"]
    assert [r["rank"] for r in recs] == list(range(1, len(recs) + 1))
    assert [r["rank_score"] for r in recs] == sorted((r["rank_score"] for r in recs), reverse=True)
    for rec in recs:
        y, e = rec["yield_estimate"], rec["economics"]
        assert rec["missing"] == [] and y and e
        assert y["basis"] == "national" and y["water_stress_factor"] == 1.0
        assert y["maunds_per_acre"] == round(y["kg_per_acre"] / 40, 2)
        revenue = y["kg_per_acre"] / 40 * e["price_pkr_per_40kg"]
        assert e["gross_revenue_pkr_per_acre"] == round(revenue)
        assert e["profit_pkr_per_acre"] == round(revenue - e["input_cost_pkr_per_acre"])
        assert e["parcel"]["profit_pkr"] == round((revenue - e["input_cost_pkr_per_acre"]) * 12.5)
        expected = 0.5 * rec["suitability"]["score"] + 0.5 * rec["profit_index"]
        assert rec["rank_score"] == pytest.approx(expected, abs=0.001)
        assert rec["match_percent"] == round(100 * rec["rank_score"])


def test_stage_one_shortlist_is_the_filter_result(client):
    screened = client.post(f"{API}/filter", json={**OKARA, "limit": 15}).json()["results"]
    body = recommend(client, **OKARA, limit=15, shortlist_size=15)
    assert body["shortlist_count"] == len(screened) == body["count"]
    recs = by_crop(body)
    assert set(recs) == {hit["crop_id"] for hit in screened}
    for hit in screened:
        assert recs[hit["crop_id"]]["suitability"]["score"] == hit["score"]
        assert recs[hit["crop_id"]]["suitability"]["reasons"] == hit["reasons"]


def test_suitability_weight_moves_the_ranking(client):
    by_score = recommend(client, **OKARA_RABI, limit=15, suitability_weight=1.0)["recommendations"]
    scores = [r["suitability"]["score"] for r in by_score]
    assert len(scores) > 3 and scores == sorted(scores, reverse=True)

    by_profit = recommend(client, **OKARA_RABI, limit=15, suitability_weight=0.0)["recommendations"]
    profits = [max(0, r["economics"]["profit_pkr_per_acre"]) for r in by_profit]
    assert profits == sorted(profits, reverse=True)
    assert [r["crop_id"] for r in by_score] != [r["crop_id"] for r in by_profit]


def test_water_shortage_cuts_yield_by_the_fao33_response(client):
    wheat = by_crop(recommend(client, **OKARA, limit=15, available_water_mm=225))["wheat"]
    y = wheat["yield_estimate"]
    assert y["water_stress_factor"] == pytest.approx(1 - 1.15 * (1 - 225 / 450), abs=0.001)
    assert y["kg_per_acre"] == pytest.approx(y["base_kg_per_acre"] * y["water_stress_factor"], abs=0.1)
    assert any("FAO-33" in note for note in y["notes"])
    assert wheat["suitability"]["penalties"]   # stage 1 flagged the shortage too


def test_unknown_district_falls_back_to_coordinates(client):
    okara = next(d for d in client.get(f"{API}/zones/districts").json() if d["name"] == "Okara")
    body = recommend(client, district="Nowhere", lat=okara["centroid"]["lat"],
                     lon=okara["centroid"]["lon"], season="rabi")
    assert body["resolution"]["district"] == "Okara"
    assert any("not in the knowledge base" in w for w in body["warnings"])

    r = client.post(f"{API}/recommend", headers=REC, json={"district": "Nowhere"})
    assert r.status_code == 404
    assert client.post(f"{API}/recommend", headers=REC, json={"season": "rabi"}).status_code == 422


# --------------------------------------------------------------------------- #
# Market prices
# --------------------------------------------------------------------------- #

def test_price_changes_are_live_and_provincial_prices_win(client, kb):
    [national] = client.get(f"{API}/admin/training/prices", headers=AUTH,
                            params={"crop_id": "wheat"}).json()["rows"]
    start = last_audit_id(kb)

    r = admin(client, "POST", "/prices", price={
        "crop_id": "wheat", "province": "Punjab", "price_pkr_per_40kg": 5000,
        "input_cost_pkr_per_acre": 90000, "effective_from": "2025-01-01", "source": "test"})
    assert r.status_code == 201, r.text
    punjab_id = r.json()["record"]["id"]
    future = admin(client, "POST", "/prices", price={
        "crop_id": "wheat", "province": "Punjab", "price_pkr_per_40kg": 9999,
        "input_cost_pkr_per_acre": 1, "effective_from": "2099-01-01", "source": "test"})
    assert future.status_code == 201

    wheat = by_crop(recommend(client, **OKARA, limit=15))["wheat"]["economics"]
    assert (wheat["price_pkr_per_40kg"], wheat["price_province"]) == (5000, "Punjab")
    assert admin(client, "POST", "/prices", price={
        "crop_id": "wheat", "province": "Punjab", "price_pkr_per_40kg": 1,
        "input_cost_pkr_per_acre": 1, "effective_from": "2025-01-01", "source": "dup"}
                 ).status_code == 409

    for price_id in (punjab_id, future.json()["record"]["id"], national["id"]):
        assert admin(client, "DELETE", f"/prices/{price_id}").status_code == 200
    rec = by_crop(recommend(client, **OKARA, limit=15))["wheat"]
    assert rec["economics"] is None and rec["missing"] == ["a current market price"]
    ranks = [r["economics"] is None for r in recommend(client, **OKARA, limit=15)["recommendations"]]
    assert ranks == sorted(ranks)   # uncosted crops come after every costed one

    restored = {k: national[k] for k in ("crop_id", "province", "price_pkr_per_40kg",
                                         "input_cost_pkr_per_acre", "effective_from", "source",
                                         "notes")}
    assert admin(client, "POST", "/prices", price=restored).status_code == 201
    assert by_crop(recommend(client, **OKARA, limit=15))["wheat"]["economics"] is not None

    actions = [(a.action, a.table_name) for a in audit_rows_since(kb, start)]
    assert actions == [("create", "market_prices")] * 2 + [("delete", "market_prices")] * 3 \
        + [("create", "market_prices")]


# --------------------------------------------------------------------------- #
# Training data
# --------------------------------------------------------------------------- #

TRAINING_ENDPOINTS = [
    ("GET", "/summary"), ("GET", "/yields"), ("POST", "/yields"), ("POST", "/yields/import"),
    ("PUT", "/yields/1"), ("DELETE", "/yields/1"), ("GET", "/prices"), ("POST", "/prices"),
    ("PUT", "/prices/1"), ("DELETE", "/prices/1"), ("GET", "/models"), ("GET", "/models/1"),
    ("POST", "/models"), ("POST", "/models/1/activate"),
]


@pytest.mark.parametrize("method,path", TRAINING_ENDPOINTS)
def test_training_endpoints_require_the_admin_token(client, kb, method, path):
    before = last_audit_id(kb)
    r = client.request(method, f"{API}/admin/training{path}", headers=REC,
                       json={"admin_user_id": ADMIN})
    assert r.status_code == 401
    assert last_audit_id(kb) == before


@pytest.mark.parametrize("change,message", [
    ({"crop_id": "no_such_crop"}, "unknown crop"),
    ({"district_name": "Lahore", "province": "Sindh"}, "is in Punjab, not Sindh"),
    ({"district_name": "Nowhere"}, "unknown district"),
    ({"province": None}, "requires province"),
    ({"year": 1900}, "year"),
    ({"yield_kg_per_acre": 0}, "yield_kg_per_acre"),
    ({"surprise": 1}, "surprise"),
])
def test_invalid_observations_are_rejected(client, kb, change, message):
    before = last_audit_id(kb)
    r = admin(client, "POST", "/yields", observation=wheat_observation(**change))
    assert r.status_code == 422 and message in r.text, r.text
    assert last_audit_id(kb) == before


def test_observation_lifecycle_is_audited(client, kb):
    start = last_audit_id(kb)
    r = admin(client, "POST", "/yields", observation=wheat_observation(year=2019))
    assert r.status_code == 201, r.text
    created = r.json()["record"]
    assert admin(client, "POST", "/yields", observation=wheat_observation(year=2019)).status_code == 409

    r = admin(client, "PUT", f"/yields/{created['id']}",
              observation=wheat_observation(year=2019, yield_kg_per_acre=1510, active=False))
    assert r.status_code == 200 and r.json()["record"]["active"] is False
    listed = client.get(f"{API}/admin/training/yields", headers=AUTH,
                        params={"district": "okara", "active": False}).json()
    assert [row["id"] for row in listed["rows"]] == [created["id"]]
    assert admin(client, "DELETE", f"/yields/{created['id']}").status_code == 200
    assert admin(client, "DELETE", f"/yields/{created['id']}").status_code == 404

    audits = audit_rows_since(kb, start)
    assert [a.action for a in audits] == ["create", "update", "delete"]
    assert audits[1].before["yield_kg_per_acre"] == 1500 and audits[1].after["yield_kg_per_acre"] == 1510
    assert audits[2].after is None and all(a.admin_user_id == ADMIN for a in audits)


def test_import_is_all_or_nothing(client, kb):
    def count():
        with kb.connect() as conn:
            return conn.scalar(select(func.count()).select_from(t.yield_observations))

    before, start = count(), last_audit_id(kb)
    good = [wheat_observation(district_name=d, year=2018) for d in ("Okara", "Sahiwal", "Multan")]
    bad = good[:2] + [wheat_observation(district_name="Okara", province="Sindh", year=2018)]
    assert admin(client, "POST", "/yields/import", observations=bad).status_code == 422
    assert admin(client, "POST", "/yields/import", observations=good + good[:1]).status_code == 422
    assert count() == before and last_audit_id(kb) == start

    r = admin(client, "POST", "/yields/import", observations=good)
    assert r.status_code == 201, r.text
    assert r.json()["count"] == 3 and count() == before + 3
    [audit] = audit_rows_since(kb, start)
    assert (audit.action, audit.after["count"]) == ("import", 3)

    assert admin(client, "POST", "/yields/import", observations=good).status_code == 409
    assert count() == before + 3
    for row_id in r.json()["ids"]:
        assert admin(client, "DELETE", f"/yields/{row_id}").status_code == 200


# --------------------------------------------------------------------------- #
# Train -> recommend -> roll back
# --------------------------------------------------------------------------- #

def test_retraining_on_edited_data_changes_recommendations(client, kb):
    seed_model = client.get(f"{API}/admin/training/summary", headers=AUTH).json()["active_model"]
    baseline = by_crop(recommend(client, **OKARA, limit=15))["wheat"]["yield_estimate"]
    assert baseline["basis"] == "national"

    rows = [wheat_observation(year=y, yield_kg_per_acre=kg)
            for y, kg in ((2021, 1500), (2022, 1550), (2023, 1600), (2024, 1650))]
    assert admin(client, "POST", "/yields/import", observations=rows).status_code == 201
    summary = client.get(f"{API}/admin/training/summary", headers=AUTH).json()
    assert summary["training_data_changed_since_active_model"] is True
    wheat_row = next(c for c in summary["crops"] if c["crop_id"] == "wheat")
    assert wheat_row["active_observations"] == 5 and wheat_row["has_current_price"]

    # Editing the data alone changes nothing: recommendations follow the active model.
    assert by_crop(recommend(client, **OKARA, limit=15))["wheat"]["yield_estimate"] == baseline

    start = last_audit_id(kb)
    r = admin(client, "POST", "/models", notes="with Okara district yields")
    assert r.status_code == 201, r.text
    trained = r.json()["record"]
    assert "params" not in trained and trained["is_active"] is True
    assert trained["training_rows"] == 25
    assert trained["metrics"]["cross_validation"]["evaluated_rows"] == 5
    assert trained["metrics"]["selected_k"] in yield_model.K_GRID
    assert client.get(f"{API}/admin/training/summary",
                      headers=AUTH).json()["training_data_changed_since_active_model"] is False

    body = recommend(client, **OKARA, limit=15)
    estimate = by_crop(body)["wheat"]["yield_estimate"]
    assert body["pipeline"]["yield_model"]["id"] == trained["id"]
    assert estimate["basis"] == "district" and estimate["kg_per_acre"] > baseline["kg_per_acre"]
    assert estimate["observations"] == {"crop": 5, "province": 4, "district": 4}

    # Roll back to the seed model, then train without activating.
    assert admin(client, "POST", f"/models/{seed_model['id']}/activate").status_code == 200
    assert by_crop(recommend(client, **OKARA, limit=15))["wheat"]["yield_estimate"] == baseline
    r = admin(client, "POST", "/models", activate=False)
    assert r.status_code == 201 and r.json()["record"]["is_active"] is False
    assert recommend(client, **OKARA)["pipeline"]["yield_model"]["id"] == seed_model["id"]

    models = client.get(f"{API}/admin/training/models", headers=AUTH).json()
    assert [m["is_active"] for m in models].count(True) == 1
    assert "params" in client.get(f"{API}/admin/training/models/{trained['id']}", headers=AUTH).json()
    assert [(a.action, a.table_name) for a in audit_rows_since(kb, start)] == [
        ("train", "yield_models"), ("activate", "yield_models"), ("train", "yield_models")]


def test_without_an_active_model_crops_rank_on_suitability(client, kb):
    with kb.begin() as conn:
        active_id = conn.scalar(select(t.yield_models.c.id).where(t.yield_models.c.is_active))
        conn.execute(update(t.yield_models).values(is_active=False))
    try:
        body = recommend(client, **OKARA, limit=15)
        assert body["pipeline"]["yield_model"] is None
        assert any("no trained yield model" in w for w in body["warnings"])
        recs = body["recommendations"]
        assert all(r["economics"] is None and "an active yield model" in r["missing"] for r in recs)
        assert [r["rank_score"] for r in recs] == [r["suitability"]["score"] for r in recs]
    finally:
        assert admin(client, "POST", f"/models/{active_id}/activate").status_code == 200


def test_training_needs_active_observations(client, kb):
    with kb.begin() as conn:
        conn.execute(text("UPDATE yield_observations SET active = false"))
    try:
        r = admin(client, "POST", "/models")
        assert r.status_code == 422 and "no active yield observations" in r.text
    finally:
        with kb.begin() as conn:
            conn.execute(text("UPDATE yield_observations SET active = true"))


# --------------------------------------------------------------------------- #
# Admin-panel reads and the seed guard
# --------------------------------------------------------------------------- #

def test_audit_log_and_flat_calendar_reads(client):
    audit = client.get(f"{API}/admin/audit", headers=AUTH,
                       params={"table_name": "yield_models", "limit": 2}).json()
    assert audit["total"] >= 3 and len(audit["rows"]) == 2
    assert audit["rows"][0]["id"] > audit["rows"][1]["id"]

    rows = client.get(f"{API}/admin/calendar", headers=AUTH, params={"crop_id": "wheat"}).json()
    assert rows and all(r["crop_id"] == "wheat" and r["valid_to"] is None and r["id"] for r in rows)
    assert client.get(f"{API}/admin/audit").status_code == 401


def test_seeding_the_pipeline_again_is_refused(kb):
    from scripts.seed_training_data import AlreadySeeded, main, seed_training
    with pytest.raises(AlreadySeeded):
        seed_training(ROOT / "data")
    assert main([]) == 1
    assert main(["--if-empty"]) == 0
