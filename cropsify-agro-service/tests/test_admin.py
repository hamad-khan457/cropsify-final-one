"""The admin write path: authentication, validation, audit trail, versioning, cache.

Runs against a throwaway copy of the knowledge base in its own schema
(AGRO_KB_TEST_SCHEMA, default agro_kb_test), reset, migrated and seeded at the
start of the module, so writes never touch the live data test_api.py reads.
Create the schema once as a superuser:

    CREATE SCHEMA agro_kb_test AUTHORIZATION agro_kb;
"""
from __future__ import annotations

import os
import time
from datetime import timedelta
from pathlib import Path

import pytest
from alembic import command
from alembic.config import Config
from fastapi import HTTPException
from fastapi.testclient import TestClient
from sqlalchemy import func, or_, select, text
from sqlalchemy.exc import DBAPIError

from app import config, data_loader, db
from app import tables as t
from app.data_loader import DataIntegrityError
from app.main import app

ROOT = Path(__file__).resolve().parents[1]
TEST_SCHEMA = os.getenv("AGRO_KB_TEST_SCHEMA", "agro_kb_test")
TOKEN = "test-service-token"
AUTH = {"X-Service-Token": TOKEN}
ADMIN = "admin-42"
API = "/api/v1"
CALENDAR_FIELDS = [c.name for c in t.crop_calendar.columns
                   if c.name not in ("id", "lineage_id", "valid_from", "valid_to")]
RECENT = timedelta(minutes=5)


# --------------------------------------------------------------------------- #
# Fixtures and helpers
# --------------------------------------------------------------------------- #

def _clear_caches() -> None:
    if db.get_engine.cache_info().currsize:
        db.get_engine().dispose()
    db.get_engine.cache_clear()
    db.get_session_factory.cache_clear()
    data_loader.clear_store_cache()


def _reset_schema(engine) -> None:
    if TEST_SCHEMA in {"agro_kb", "public", os.getenv("DATABASE_SCHEMA", "agro_kb")}:
        pytest.fail(f"refusing to reset '{TEST_SCHEMA}': it is not a test schema", pytrace=False)
    with engine.begin() as conn:
        owned = conn.scalar(text("SELECT pg_get_userbyid(nspowner) = current_user "
                                 "FROM pg_namespace WHERE nspname = :s"), {"s": TEST_SCHEMA})
        if owned is None:
            pytest.fail(f"schema '{TEST_SCHEMA}' does not exist - create it once as a superuser: "
                        f"CREATE SCHEMA {TEST_SCHEMA} AUTHORIZATION <service role>;", pytrace=False)
        if not owned:
            pytest.fail(f"schema '{TEST_SCHEMA}' is not owned by the service role", pytrace=False)
        for (name,) in conn.execute(text("SELECT tablename FROM pg_tables WHERE schemaname = :s"),
                                    {"s": TEST_SCHEMA}).all():
            conn.execute(text(f'DROP TABLE IF EXISTS "{TEST_SCHEMA}"."{name}" CASCADE'))
        for (signature,) in conn.execute(text(
                "SELECT p.oid::regprocedure::text FROM pg_proc p "
                "WHERE p.pronamespace = cast(:s AS regnamespace)"), {"s": TEST_SCHEMA}).all():
            conn.execute(text(f"DROP FUNCTION IF EXISTS {signature} CASCADE"))


@pytest.fixture(scope="module")
def kb():
    """Engine bound to a freshly migrated and seeded test schema."""
    with pytest.MonkeyPatch.context() as mp:
        mp.setattr(config, "DATABASE_SCHEMA", TEST_SCHEMA)
        mp.setattr(config, "ADMIN_SERVICE_TOKEN", TOKEN)
        _clear_caches()
        try:
            engine = db.get_engine()
            _reset_schema(engine)
            alembic_cfg = Config()
            alembic_cfg.set_main_option("script_location", str(ROOT / "alembic"))
            command.upgrade(alembic_cfg, "head")
            from scripts.seed_from_json import seed
            seed(ROOT / "data")
            yield engine
        finally:
            _clear_caches()
    _clear_caches()   # config restored: the next module reads the live schema again


@pytest.fixture(scope="module")
def client(kb):
    with TestClient(app) as c:
        yield c


def last_audit_id(kb) -> int:
    with kb.connect() as conn:
        return conn.scalar(select(func.coalesce(func.max(t.kb_audit.c.id), 0)))


def audit_rows_since(kb, audit_id: int) -> list:
    with kb.connect() as conn:
        return conn.execute(select(t.kb_audit).where(t.kb_audit.c.id > audit_id)
                            .order_by(t.kb_audit.c.id)).all()


def db_now(kb):
    with kb.connect() as conn:
        return conn.scalar(select(func.clock_timestamp()))


def reload(client) -> dict:
    r = client.post(f"{API}/admin/reload", headers=AUTH)
    assert r.status_code == 200, r.text
    return r.json()


def crop_body(client, crop_id: str = "wheat", **changes) -> dict:
    crop = client.get(f"{API}/crops/{crop_id}").json()
    crop.update(changes)
    return {"admin_user_id": ADMIN, "crop": crop}


def current_calendar_row(kb, crop_id: str, province: str):
    cal = t.crop_calendar
    with kb.connect() as conn:
        return conn.execute(select(cal).where(cal.c.crop_id == crop_id, cal.c.province == province,
                                              cal.c.valid_to.is_(None))
                            .order_by(cal.c.lineage_id)).first()


def calendar_body(row, **changes) -> dict:
    return {"admin_user_id": ADMIN,
            "entry": {**{f: getattr(row, f) for f in CALENDAR_FIELDS}, **changes}}


def set_path(body: dict, path: tuple, value) -> dict:
    node = body
    for key in path[:-1]:
        node = node[key]
    node[path[-1]] = value
    return body


# --------------------------------------------------------------------------- #
# Authentication
# --------------------------------------------------------------------------- #

ADMIN_ENDPOINTS = [
    ("POST", "/admin/crops"), ("PUT", "/admin/crops/wheat"), ("DELETE", "/admin/crops/wheat"),
    ("POST", "/admin/calendar"), ("PUT", "/admin/calendar/1"), ("DELETE", "/admin/calendar/1"),
    ("PUT", "/admin/zones/PB-VIII/crops"), ("PUT", "/admin/districts/Okara"),
    ("POST", "/admin/reload"),
]


@pytest.mark.parametrize("headers", [{}, {"X-Service-Token": "wrong"}, {"X-Service-Token": ""}],
                         ids=["missing", "wrong", "empty"])
@pytest.mark.parametrize("method,path", ADMIN_ENDPOINTS)
def test_admin_endpoints_require_the_service_token(client, kb, method, path, headers):
    """401 comes before body validation, and nothing is written or audited."""
    before = last_audit_id(kb)
    r = client.request(method, API + path, headers=headers, json={"admin_user_id": ADMIN})
    assert r.status_code == 401, r.text
    assert last_audit_id(kb) == before


def test_admin_api_is_disabled_when_no_token_is_configured(client, kb, monkeypatch):
    monkeypatch.setattr(config, "ADMIN_SERVICE_TOKEN", "")
    r = client.request("DELETE", f"{API}/admin/calendar/1", headers={"X-Service-Token": ""},
                       json={"admin_user_id": ADMIN})
    assert r.status_code == 401


def test_read_endpoints_stay_public(client):
    assert client.get(f"{API}/crops/wheat").status_code == 200


# --------------------------------------------------------------------------- #
# Validation - rejected before anything is written
# --------------------------------------------------------------------------- #

@pytest.mark.parametrize("path,value,message", [
    (("crop", "id"), "rice_test_1", "stage_days typical values sum to"),
    (("crop", "stage_days", "initial", "min"), 21, "min <= typical <= max"),
    (("crop", "total_growing_period_days", "max"), 149, "min <= typical <= max"),
    (("crop", "soil_ph", "max"), 15, "less than or equal to 14"),
    (("crop", "colour"), "golden", "Extra inputs are not permitted"),
    (("crop", "id"), "Wheat Crop", "String should match pattern"),
    (("admin_user_id",), "", "at least 1 character"),
], ids=["stages-not-summing", "stage-range", "total-range", "soil-ph", "unknown-field",
        "bad-crop-id", "no-admin-user"])
def test_invalid_crop_is_rejected(client, kb, path, value, message):
    body = set_path(crop_body(client), path, value)
    if message.startswith("stage_days typical"):
        body["crop"]["total_growing_period_days"]["typical"] += 1
    before = last_audit_id(kb)
    r = client.post(f"{API}/admin/crops", headers=AUTH, json=body)
    assert r.status_code == 422, r.text
    assert message in r.text
    assert last_audit_id(kb) == before


def test_crop_ids_are_permanent(client, kb):
    body = crop_body(client, "wheat")
    body["crop"]["id"] = "wheat_renamed"
    r = client.put(f"{API}/admin/crops/wheat", headers=AUTH, json=body)
    assert r.status_code == 422 and "permanent" in r.text


def test_creating_an_existing_crop_conflicts(client, kb):
    r = client.post(f"{API}/admin/crops", headers=AUTH, json=crop_body(client, "wheat"))
    assert r.status_code == 409


@pytest.mark.parametrize("changes,message", [
    ({"sowing_start_month": 13}, "less than or equal to 12"),
    ({"harvest_end_fortnight": 3}, "less than or equal to 2"),
    ({"crop_id": "quinoa"}, "unknown crop 'quinoa'"),
    ({"season": "monsoon"}, "Input should be"),
])
def test_invalid_calendar_entry_is_rejected(client, kb, changes, message):
    body = calendar_body(current_calendar_row(kb, "wheat", "Punjab"), **changes)
    before = last_audit_id(kb)
    r = client.post(f"{API}/admin/calendar", headers=AUTH, json=body)
    assert r.status_code == 422, r.text
    assert message in r.text
    assert last_audit_id(kb) == before


@pytest.mark.parametrize("zone_id,crops,status,message", [
    ("PB-VIII", {"suitable_crops": ["wheat"], "dominant_crops": ["maize"]}, 422, "must also be suitable"),
    ("PB-VIII", {"suitable_crops": ["wheat", "quinoa"]}, 422, "unknown crop(s): quinoa"),
    ("PB-VIII", {"suitable_crops": ["wheat", "wheat"]}, 422, "more than once"),
    ("PB-XXX", {"suitable_crops": ["wheat"]}, 404, "unknown zone"),
])
def test_invalid_zone_crop_list_is_rejected(client, kb, zone_id, crops, status, message):
    before = last_audit_id(kb)
    r = client.put(f"{API}/admin/zones/{zone_id}/crops", headers=AUTH,
                   json={"admin_user_id": ADMIN, "crops": crops})
    assert r.status_code == status, r.text
    assert message in r.text
    assert last_audit_id(kb) == before


@pytest.mark.parametrize("name,district,status,message", [
    ("Okara", {"national_zones": [], "punjab_zones": []}, 422, "at least one zone"),
    ("Okara", {"national_zones": ["PB-VIII"]}, 422, "not national zones: PB-VIII"),
    ("Okara", {"punjab_zones": ["AEZ-IV"]}, 422, "not punjab zones: AEZ-IV"),
    ("Newtown", {"punjab_zones": ["PB-VIII"]}, 422, "creating it requires province, lat, lon"),
    ("okara", {"punjab_zones": ["PB-VIII"]}, 409, "matched case-insensitively"),
    ("Okara", {"punjab_zones": ["PB-VIII"], "lat": 50.0}, 422, "less than or equal to 37.5"),
])
def test_invalid_district_write_is_rejected(client, kb, name, district, status, message):
    before = last_audit_id(kb)
    r = client.put(f"{API}/admin/districts/{name}", headers=AUTH,
                   json={"admin_user_id": ADMIN, "district": district})
    assert r.status_code == status, r.text
    assert message in r.text
    assert last_audit_id(kb) == before


def test_database_check_violation_maps_to_422(kb):
    """The CHECK constraints stay as the backstop behind the write schemas."""
    from app.routers import admin
    with pytest.raises(HTTPException) as caught:
        with admin._transaction() as conn:
            conn.execute(text("UPDATE crop_calendar SET sowing_start_month = 13 "
                              "WHERE id = (SELECT min(id) FROM crop_calendar)"))
    assert caught.value.status_code == 422
    assert "ck_crop_calendar_sowing_start_month_range" in caught.value.detail


# --------------------------------------------------------------------------- #
# Audit trail and versioning
# --------------------------------------------------------------------------- #

def test_crop_lifecycle_is_audited_and_versioned(client, kb):
    start = last_audit_id(kb)
    body = crop_body(client, "barley", id="barley_test", name_en="Barley (test)")

    r = client.post(f"{API}/admin/crops", headers=AUTH, json=body)
    assert r.status_code == 201, r.text
    assert r.json()["action"] == "create" and r.json()["record"]["id"] == "barley_test"
    assert r.json()["record"]["active"] is True

    old_min = body["crop"]["water_requirement_mm"]["min"]
    body["crop"]["water_requirement_mm"]["min"] = old_min + 50
    r = client.put(f"{API}/admin/crops/barley_test", headers=AUTH, json=body)
    assert r.status_code == 200, r.text

    r = client.request("DELETE", f"{API}/admin/crops/barley_test", headers=AUTH,
                       json={"admin_user_id": ADMIN})
    assert r.status_code == 200, r.text

    audits = audit_rows_since(kb, start)
    assert [(a.action, a.table_name, a.record_id, a.admin_user_id) for a in audits] == [
        ("create", "crops", "barley_test", ADMIN),
        ("update", "crops", "barley_test", ADMIN),
        ("delete", "crops", "barley_test", ADMIN),
    ]
    create, change, removal = audits
    assert create.before is None and create.after["name_en"] == "Barley (test)"
    assert change.before["water_requirement_mm"]["min"] == old_min
    assert change.after["water_requirement_mm"]["min"] == old_min + 50
    assert removal.before["id"] == "barley_test" and removal.after is None

    now = db_now(kb)
    with kb.connect() as conn:
        history = conn.execute(select(t.crops_history).where(t.crops_history.c.id == "barley_test")
                               .order_by(t.crops_history.c.history_id)).all()
        assert conn.scalar(select(t.crops.c.id).where(t.crops.c.id == "barley_test")) is None
    assert [h.operation for h in history] == ["UPDATE", "DELETE"]
    assert history[0].valid_to == history[1].valid_from      # consecutive versions share a boundary
    assert history[0].valid_from < history[0].valid_to < history[1].valid_to <= now
    assert now - RECENT < history[0].valid_to
    assert history[0].water_requirement_mm["min"] == old_min
    assert history[1].water_requirement_mm["min"] == old_min + 50


def test_deleting_a_referenced_crop_is_refused_atomically(client, kb):
    before = last_audit_id(kb)
    r = client.request("DELETE", f"{API}/admin/crops/wheat", headers=AUTH,
                       json={"admin_user_id": ADMIN})
    assert r.status_code == 409 and "still referenced" in r.text and "retire it instead" in r.text
    assert last_audit_id(kb) == before
    with kb.connect() as conn:
        assert conn.scalar(select(t.crops.c.id).where(t.crops.c.id == "wheat")) == "wheat"
        assert conn.scalar(select(func.count()).select_from(t.crops_history)
                           .where(t.crops_history.c.id == "wheat")) == 0


def test_calendar_edit_closes_the_previous_version(client, kb):
    old = current_calendar_row(kb, "wheat", "Punjab")
    listing = client.get(f"{API}/calendar").json()
    position = next(i for i, e in enumerate(listing)
                    if (e["crop_id"], e["province"], e["variant"]) == ("wheat", "Punjab", old.variant))
    start = last_audit_id(kb)

    r = client.put(f"{API}/admin/calendar/{old.id}", headers=AUTH,
                   json=calendar_body(old, sowing_start_month=11, sowing_start_fortnight=1,
                                      sowing_label="November (test)"))
    assert r.status_code == 200, r.text
    new = r.json()["record"]
    assert new["id"] != old.id and new["lineage_id"] == old.lineage_id

    now = db_now(kb)
    cal = t.crop_calendar
    with kb.connect() as conn:
        versions = conn.execute(select(cal).where(cal.c.lineage_id == old.lineage_id)
                                .order_by(cal.c.id)).all()
    assert [v.id for v in versions] == [old.id, new["id"]]
    closed, opened = versions
    assert closed.valid_to == opened.valid_from and opened.valid_to is None
    assert now - RECENT < closed.valid_to <= now
    assert opened.sowing_start_month == 11

    [audit] = audit_rows_since(kb, start)
    assert (audit.action, audit.table_name, audit.record_id) == ("update", "crop_calendar",
                                                                  str(old.lineage_id))
    assert audit.before["id"] == old.id and audit.before["sowing_start_month"] == old.sowing_start_month
    assert audit.after["id"] == new["id"] and audit.after["sowing_start_month"] == 11

    # A stale form (the closed version's id) cannot overwrite the newer edit.
    r = client.put(f"{API}/admin/calendar/{old.id}", headers=AUTH, json=calendar_body(old))
    assert r.status_code == 409 and f"current version is {new['id']}" in r.text
    assert last_audit_id(kb) == audit.id

    # Written rows round-trip through the loader, and the entry keeps its place.
    reload(client)
    listing = client.get(f"{API}/calendar").json()
    edited = listing[position]
    assert (edited["crop_id"], edited["province"], edited["variant"]) == ("wheat", "Punjab", old.variant)
    assert edited["sowing"]["start"] == {"month": 11, "fortnight": 1}
    assert edited["sowing"]["label"] == "November (test)"


def test_calendar_entry_create_and_retire(client, kb):
    template = current_calendar_row(kb, "barley", "Punjab") or current_calendar_row(kb, "wheat", "Punjab")
    start = last_audit_id(kb)
    r = client.post(f"{API}/admin/calendar", headers=AUTH,
                    json=calendar_body(template, province="Sindh", variant="admin test variant"))
    assert r.status_code == 201, r.text
    created = r.json()["record"]
    assert created["lineage_id"] == created["id"] and created["valid_to"] is None

    r = client.request("DELETE", f"{API}/admin/calendar/{created['id']}", headers=AUTH,
                       json={"admin_user_id": ADMIN})
    assert r.status_code == 200, r.text
    r = client.request("DELETE", f"{API}/admin/calendar/{created['id']}", headers=AUTH,
                       json={"admin_user_id": ADMIN})
    assert r.status_code == 409 and "has been deleted" in r.text

    cal = t.crop_calendar
    with kb.connect() as conn:
        retired = conn.execute(select(cal).where(cal.c.id == created["id"])).one()
    assert retired.valid_from < retired.valid_to <= db_now(kb)
    assert [(a.action, a.record_id) for a in audit_rows_since(kb, start)] == [
        ("create", str(created["id"])), ("delete", str(created["id"]))]

    reload(client)
    variants = {e["variant"] for e in client.get(f"{API}/calendar", params={"province": "Sindh"}).json()}
    assert "admin test variant" not in variants


def test_two_edits_in_the_same_second_are_distinct_versions(client, kb):
    """timestamptz versions: back-to-back edits never collapse into a zero-length version."""
    cal = t.crop_calendar
    with kb.connect() as conn:
        base = conn.execute(select(cal).where(cal.c.valid_to.is_(None),
                                              cal.c.crop_id.notin_(["wheat", "barley"]))
                            .order_by(cal.c.lineage_id)).first()
    first = client.put(f"{API}/admin/calendar/{base.id}", headers=AUTH,
                       json=calendar_body(base, sowing_label="same-second edit 1"))
    second = client.put(f"{API}/admin/calendar/{first.json()['record']['id']}", headers=AUTH,
                        json=calendar_body(base, sowing_label="same-second edit 2"))
    assert first.status_code == 200 and second.status_code == 200, (first.text, second.text)

    crop_id = next(c["id"] for c in reversed(client.get(f"{API}/crops").json())
                   if c["id"] not in {"wheat", "barley"})
    body = crop_body(client, crop_id)
    original_notes = body["crop"]["notes"]
    edits = []
    for note in ("same-second note 1", "same-second note 2"):
        body["crop"]["notes"] = note
        edits.append(client.put(f"{API}/admin/crops/{crop_id}", headers=AUTH, json=body))
    assert all(r.status_code == 200 for r in edits), [r.text for r in edits]

    with kb.connect() as conn:
        # Calendar: the lineage now has three versions with shared, strictly ordered boundaries.
        versions = conn.execute(select(cal).where(cal.c.lineage_id == base.lineage_id)
                                .order_by(cal.c.valid_from)).all()
        assert [v.sowing_label for v in versions] == [
            base.sowing_label, "same-second edit 1", "same-second edit 2"]
        t1, t2 = versions[1].valid_from, versions[2].valid_from
        assert versions[0].valid_to == t1 and versions[1].valid_to == t2 and versions[2].valid_to is None
        assert t1 < t2 and t2 - t1 < timedelta(seconds=1)

        def label_at(instant):
            return conn.scalars(select(cal.c.sowing_label).where(
                cal.c.lineage_id == base.lineage_id, cal.c.valid_from <= instant,
                or_(cal.c.valid_to.is_(None), cal.c.valid_to > instant))).all()

        assert label_at(t1 - timedelta(microseconds=1)) == [base.sowing_label]
        assert label_at(t1) == ["same-second edit 1"]
        assert label_at(t2 - timedelta(microseconds=1)) == ["same-second edit 1"]
        assert label_at(t2) == ["same-second edit 2"]

        # Crops: history first, falling back to the live row.
        h = t.crops_history
        history = conn.execute(select(h).where(h.c.id == crop_id).order_by(h.c.history_id)).all()
        assert [row.notes for row in history[-2:]] == [original_notes, "same-second note 1"]
        c1, c2 = history[-2].valid_to, history[-1].valid_to
        assert history[-1].valid_from == c1 and c1 < c2 and c2 - c1 < timedelta(seconds=1)

        def notes_at(instant):
            past = conn.execute(select(h.c.notes).where(h.c.id == crop_id, h.c.valid_from <= instant,
                                                        h.c.valid_to > instant)
                                .order_by(h.c.history_id.desc()).limit(1)).first()
            if past is not None:
                return past.notes
            return conn.scalar(select(t.crops.c.notes).where(t.crops.c.id == crop_id))

        assert notes_at(c1 - timedelta(microseconds=1)) == original_notes
        assert notes_at(c1) == "same-second note 1"
        assert notes_at(c2 - timedelta(microseconds=1)) == "same-second note 1"
        assert notes_at(c2) == "same-second note 2"


def test_replacing_a_zone_crop_list(client, kb):
    zone = client.get(f"{API}/zones/PB-VIII").json()
    suitable = list(reversed(zone["suitable_crops"]))
    dominant = [suitable[0]]
    start = last_audit_id(kb)

    r = client.put(f"{API}/admin/zones/PB-VIII/crops", headers=AUTH,
                   json={"admin_user_id": ADMIN,
                         "crops": {"suitable_crops": suitable, "dominant_crops": dominant}})
    assert r.status_code == 200, r.text
    assert r.json()["record"] == {"zone_id": "PB-VIII", "zone_layer": "punjab",
                                  "suitable_crops": suitable, "dominant_crops": dominant}
    [audit] = audit_rows_since(kb, start)
    assert (audit.action, audit.table_name, audit.record_id) == ("update", "zone_crops", "PB-VIII")
    assert audit.before["suitable_crops"] == zone["suitable_crops"]
    assert audit.before["dominant_crops"] == zone["dominant_crops"]

    reload(client)
    reloaded = client.get(f"{API}/zones/PB-VIII").json()
    assert (reloaded["suitable_crops"], reloaded["dominant_crops"]) == (suitable, dominant)
    scores = {row["crop_id"]: row for row in client.get(f"{API}/zones/PB-VIII/crops").json()}
    assert scores[suitable[0]]["reasons"][0] == "listed as a dominant crop of the zone"
    for crop_id in set(zone["dominant_crops"]) - set(dominant):
        assert scores[crop_id]["reasons"][0] == "listed among the zone's suitable crops"


def test_reassigning_and_creating_districts(client, kb):
    parent = client.get(f"{API}/zones/PB-X").json()["parent_national_zone"]
    start = last_audit_id(kb)

    r = client.put(f"{API}/admin/districts/Okara", headers=AUTH,
                   json={"admin_user_id": ADMIN, "district": {"punjab_zones": ["PB-X"]}})
    assert r.status_code == 200, r.text
    record = r.json()["record"]
    assert (record["national_zones"], record["punjab_zones"]) == ([], ["PB-X"])
    assert record["resolved_national_zones"] == [parent]

    r = client.put(f"{API}/admin/districts/Testabad", headers=AUTH, json={
        "admin_user_id": ADMIN,
        "district": {"province": "Punjab", "lat": 31.0, "lon": 73.0,
                     "national_zones": ["AEZ-IV"], "punjab_zones": ["PB-VIII"]}})
    assert r.status_code == 200, r.text
    assert r.json()["action"] == "create"

    audits = audit_rows_since(kb, start)
    assert [(a.action, a.table_name, a.record_id) for a in audits] == [
        ("update", "districts", "Okara"), ("create", "districts", "Testabad")]
    assert "PB-VIII" in audits[0].before["punjab_zones"]
    assert audits[1].before is None

    reload(client)
    okara = client.get(f"{API}/zones/resolve", params={"district": "Okara"}).json()
    assert [z["id"] for z in okara["punjab_zones"]] == ["PB-X"]
    assert [z["id"] for z in okara["national_zones"]] == [parent]
    testabad = client.get(f"{API}/zones/resolve", params={"district": "testabad"}).json()
    assert testabad["province"] == "Punjab"
    assert [z["id"] for z in testabad["punjab_zones"]] == ["PB-VIII"]


# --------------------------------------------------------------------------- #
# Retiring crops
# --------------------------------------------------------------------------- #

def test_retiring_a_crop_hides_it_from_current_reads(client, kb):
    reload(client)
    hits = client.post(f"{API}/filter", json={"district": "Multan", "min_score": 0.0,
                                              "limit": 100}).json()["results"]
    crop_id = next(h["crop_id"] for h in hits
                   if h["crop_id"] not in {"wheat", "barley"} and h["calendar"])
    body = crop_body(client, crop_id)
    start = last_audit_id(kb)

    body["crop"]["active"] = False
    r = client.put(f"{API}/admin/crops/{crop_id}", headers=AUTH, json=body)
    assert r.status_code == 200, r.text
    assert r.json()["record"]["active"] is False
    [audit] = audit_rows_since(kb, start)
    assert audit.before["active"] is True and audit.after["active"] is False

    reload(client)
    assert crop_id not in {c["id"] for c in client.get(f"{API}/crops").json()}
    assert client.get(f"{API}/crops/{crop_id}").status_code == 404
    hits = client.post(f"{API}/filter", json={"district": "Multan", "min_score": 0.0,
                                              "limit": 100}).json()["results"]
    assert crop_id not in {h["crop_id"] for h in hits}
    assert crop_id not in {e["crop_id"] for e in client.get(f"{API}/calendar").json()}
    assert all(crop_id not in z["suitable_crops"]
               for layer in client.get(f"{API}/zones").json().values() for z in layer)

    # Still in the database: the row, its zone lists, its calendar history and its versions.
    with kb.connect() as conn:
        assert conn.scalar(select(t.crops.c.active).where(t.crops.c.id == crop_id)) is False
        assert conn.scalar(select(func.count()).select_from(t.zone_crops)
                           .where(t.zone_crops.c.crop_id == crop_id)) > 0
        assert conn.scalar(select(func.count()).select_from(t.crop_calendar)
                           .where(t.crop_calendar.c.crop_id == crop_id)) > 0
        last_version = conn.execute(select(t.crops_history).where(t.crops_history.c.id == crop_id)
                                    .order_by(t.crops_history.c.history_id.desc())).first()
        assert last_version.active is True
    r = client.request("DELETE", f"{API}/admin/crops/{crop_id}", headers=AUTH,
                       json={"admin_user_id": ADMIN})
    assert r.status_code == 409

    # Omitting `active` on an edit keeps the crop retired; true brings it back.
    body["crop"].pop("active")
    body["crop"]["name_en"] += " (edited while retired)"
    r = client.put(f"{API}/admin/crops/{crop_id}", headers=AUTH, json=body)
    assert r.status_code == 200 and r.json()["record"]["active"] is False
    body["crop"]["active"] = True
    assert client.put(f"{API}/admin/crops/{crop_id}", headers=AUTH, json=body).status_code == 200
    reload(client)
    assert crop_id in {c["id"] for c in client.get(f"{API}/crops").json()}
    hits = client.post(f"{API}/filter", json={"district": "Multan", "min_score": 0.0,
                                              "limit": 100}).json()["results"]
    assert crop_id in {h["crop_id"] for h in hits}


# --------------------------------------------------------------------------- #
# The TTL cache and POST /admin/reload
# --------------------------------------------------------------------------- #

def test_a_write_is_served_after_reload_not_before(client, kb):
    """Acceptance: change wheat's sowing window, and /filter reflects it after reload."""
    reload(client)
    query = {"season": "rabi", "sowing_month": 11}
    district = next(d["name"] for d in client.get(f"{API}/zones/districts",
                                                  params={"province": "Punjab"}).json()
                    if "wheat" in {h["crop_id"] for h in client.post(
                        f"{API}/filter", json={"district": d["name"], **query}).json()["results"]})

    cal = t.crop_calendar
    with kb.connect() as conn:
        punjab_wheat = conn.execute(select(cal).where(cal.c.crop_id == "wheat",
                                                      cal.c.province == "Punjab",
                                                      cal.c.valid_to.is_(None))).all()
    for row in punjab_wheat:
        r = client.put(f"{API}/admin/calendar/{row.id}", headers=AUTH, json=calendar_body(
            row, sowing_start_month=2, sowing_start_fortnight=1,
            sowing_end_month=3, sowing_end_fortnight=2, sowing_label="February to March (test)"))
        assert r.status_code == 200, r.text

    def wheat() -> dict | None:
        results = client.post(f"{API}/filter", json={"district": district, **query,
                                                      "min_score": 0.0}).json()["results"]
        return next((h for h in results if h["crop_id"] == "wheat"), None)

    before = wheat()
    assert before and not any("sowing outside" in p for p in before["penalties"]), \
        "the cached Store should still hold the old window before reload"
    body = reload(client)
    assert body["status"] == "reloaded" and body["datasets"]["crops"] >= 21
    # November is now more than a month from the February-March window: penalised, not removed.
    after = wheat()
    assert after["score"] == pytest.approx(max(0.0, before["score"] - 0.25))
    assert any("sowing outside the recommended window" in p for p in after["penalties"])


def test_store_is_reread_once_the_ttl_expires(client, kb, monkeypatch):
    fake_now = [1_000_000.0]
    monkeypatch.setattr(config, "CACHE_TTL_SECONDS", 600)
    monkeypatch.setattr(data_loader, "_clock", lambda: fake_now[0])
    reload(client)

    body = crop_body(client, "barley")
    new_name = body["crop"]["name_en"] + " (ttl test)"
    body["crop"]["name_en"] = new_name
    assert client.put(f"{API}/admin/crops/barley", headers=AUTH, json=body).status_code == 200

    fake_now[0] += 599
    assert client.get(f"{API}/crops/barley").json()["name_en"] != new_name
    fake_now[0] += 2
    assert client.get(f"{API}/crops/barley").json()["name_en"] == new_name


def test_a_failed_reload_keeps_serving_the_previous_load(client, kb, monkeypatch):
    reload(client)
    before = client.get(f"{API}/crops").json()

    def broken_load(conn):
        raise DataIntegrityError("simulated bad data")

    monkeypatch.setattr(data_loader, "_load", broken_load)
    r = client.post(f"{API}/admin/reload", headers=AUTH)
    assert r.status_code == 503 and "previous load" in r.text
    assert client.get(f"{API}/crops").json() == before

    # A TTL-expiry re-read that fails keeps serving the previous load too.
    monkeypatch.setattr(data_loader, "_clock", lambda: time.monotonic() + 10_000_000)
    assert client.get(f"{API}/crops").status_code == 200
    assert client.get(f"{API}/crops").json() == before


# --------------------------------------------------------------------------- #
# Append-only tables
# --------------------------------------------------------------------------- #

@pytest.mark.parametrize("table", ["kb_audit", "crops_history"])
@pytest.mark.parametrize("statement", ["UPDATE {table} SET recorded_at = now()",
                                       "DELETE FROM {table}", "TRUNCATE {table}"])
def test_audit_and_history_tables_are_append_only(kb, table, statement):
    if table == "kb_audit":
        statement = statement.replace("recorded_at", "at")
    with kb.begin() as conn:
        conn.execute(text("INSERT INTO kb_audit (admin_user_id, action, table_name, record_id) "
                          "VALUES ('probe', 'update', 'crops', 'wheat')"))
    with pytest.raises(DBAPIError, match="append-only"):
        with kb.begin() as conn:
            if table == "crops_history":
                conn.execute(text("UPDATE crops SET notes = coalesce(notes, '') || ' ' "
                                  "WHERE id = 'wheat'"))
            conn.execute(text(statement.format(table=table)))


# --------------------------------------------------------------------------- #
# Restore (M10 FE-4)
# --------------------------------------------------------------------------- #

def _restore(client, audit_id):
    return client.post(f"{API}/admin/audit/{audit_id}/restore", headers=AUTH, json={"admin_user_id": ADMIN})


def test_a_crop_edit_can_be_restored_as_a_new_audited_version(client, kb):
    original = client.get(f"{API}/crops/wheat").json()["notes"]
    edited = client.put(f"{API}/admin/crops/wheat", headers=AUTH, json=crop_body(client, notes="Temporary note"))
    assert edited.status_code == 200, edited.text
    r = _restore(client, edited.json()["audit_id"])
    assert r.status_code == 200, r.text
    assert r.json()["action"] == "restore" and r.json()["record"]["notes"] == original
    rows = audit_rows_since(kb, edited.json()["audit_id"])
    assert [(x.action, x.table_name, x.record_id) for x in rows] == [("restore", "crops", "wheat")]
    assert rows[0].before["notes"] == "Temporary note" and rows[0].after["notes"] == original


def test_a_calendar_edit_is_restored_as_a_new_version_in_its_lineage(client, kb):
    row = current_calendar_row(kb, "wheat", "Punjab")
    edited = client.put(f"{API}/admin/calendar/{row.id}", headers=AUTH,
                        json=calendar_body(row, sowing_label="Edited label"))
    assert edited.status_code == 200, edited.text
    r = _restore(client, edited.json()["audit_id"])
    assert r.status_code == 200, r.text
    now = current_calendar_row(kb, "wheat", "Punjab")
    assert now.lineage_id == row.lineage_id and now.sowing_label == row.sowing_label
    assert now.id not in (row.id, edited.json()["record"]["id"])      # a new version, nothing rewritten


def test_a_deleted_rotation_rule_comes_back_for_its_pair_of_crops(client, kb):
    rule = {"previous_crop_id": "soybean", "next_crop_id": "berseem", "verdict": "beneficial",
            "reason": "Legume after legume test rule", "source": "test"}
    made = client.post(f"{API}/admin/rotation-rules", headers=AUTH, json={"admin_user_id": ADMIN, "rule": rule})
    assert made.status_code == 201, made.text
    gone = client.request("DELETE", f"{API}/admin/rotation-rules/{made.json()['record_id']}", headers=AUTH,
                          json={"admin_user_id": ADMIN})
    assert gone.status_code == 200, gone.text
    r = _restore(client, gone.json()["audit_id"])
    assert r.status_code == 200, r.text
    assert {k: r.json()["record"][k] for k in rule} == rule
    client.request("DELETE", f"{API}/admin/rotation-rules/{r.json()['record_id']}", headers=AUTH,
                   json={"admin_user_id": ADMIN})


def test_restore_refuses_what_it_cannot_put_back(client, kb):
    assert _restore(client, 10**9).status_code == 404
    rule = {"previous_crop_id": "soybean", "next_crop_id": "berseem", "verdict": "beneficial",
            "reason": "Created only, nothing before it", "source": "test"}
    made = client.post(f"{API}/admin/rotation-rules", headers=AUTH, json={"admin_user_id": ADMIN, "rule": rule})
    r = _restore(client, made.json()["audit_id"])
    assert r.status_code == 422 and "no earlier version" in r.text
    client.request("DELETE", f"{API}/admin/rotation-rules/{made.json()['record_id']}", headers=AUTH,
                   json={"admin_user_id": ADMIN})
