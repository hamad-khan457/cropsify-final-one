"""Market prices: the AMIS parser, the import that derives prices from it, and the reads.

The parser tests run on a real AMIS page (tests/fixtures/amis_wheat.html) and need no
database. The rest run against the throwaway test schema tests/test_admin.py resets,
migrates and seeds, plus the pipeline's starter prices.
"""
from __future__ import annotations

import json
from datetime import date, timedelta
from pathlib import Path

import pytest
from sqlalchemy import func, select, update

from app import config
from app import tables as t
from app.services import amis, economics, prices
from tests.test_admin import ADMIN, API, AUTH, audit_rows_since, client, kb, last_audit_id  # noqa: F401

ROOT = Path(__file__).resolve().parent
WHEAT_PAGE = (ROOT / "fixtures" / "amis_wheat.html").read_text(encoding="utf-8")
WHEAT_FQPS = [11750, 11750, 11200, 12300, 9550, 9000, 11000, 12575, 12375, 12550, 10500]


# --------------------------------------------------------------------------- #
# Parser - no database
# --------------------------------------------------------------------------- #

def test_a_real_page_parses_to_dated_quotes_skipping_markets_with_no_price():
    page = amis.parse_commodity_page(WHEAT_PAGE, 1)
    assert (page.commodity_name, page.price_date) == ("Wheat", date(2026, 10, 14))
    assert sorted(q.fqp_pkr for q in page.quotes) == sorted(WHEAT_FQPS)   # 72 markets, 11 quoted
    faisalabad = next(q for q in page.quotes if q.market_name == "Faisalabad")
    assert (faisalabad.market_id, faisalabad.min_pkr, faisalabad.max_pkr) == (2, 11500, 12000)


@pytest.mark.parametrize("mangle, message", [
    (lambda s: s.replace("Rs/100Kg", "Rs/40Kg"), "Rs/100Kg"),
    (lambda s: s.replace('id="ctl00_cphPage_Grd"', 'id="moved"'), "no price grid"),
    (lambda s: s.replace("Dated:14-10-2026", "Dated:today"), "unexpected grid header"),
    (lambda s: s.replace("Dated:14-10-2026", "Dated:31-02-2026"), "unreadable date"),
], ids=["other unit", "no grid", "no date", "impossible date"])
def test_a_page_that_is_not_the_expected_grid_is_refused(mangle, message):
    with pytest.raises(amis.AmisFormatError, match=message):
        amis.parse_commodity_page(mangle(WHEAT_PAGE), 1)


def test_one_commodity_failing_does_not_stop_the_others():
    def fetch(cid):
        if cid == 1:
            return WHEAT_PAGE
        if cid == 17:
            raise TimeoutError("timed out")
        return "<html>maintenance</html>"
    pages, failures = amis.fetch_commodities([1, 17, 21], fetch=fetch)
    assert list(pages) == [1]
    assert "TimeoutError" in failures[17] and "Rs/100Kg" in failures[21]


def test_every_mapped_crop_is_a_known_crop_and_no_commodity_feeds_two():
    crops = {c["id"] for c in json.loads(
        (ROOT.parent / "data" / "crops.json").read_text(encoding="utf-8"))["crops"]}
    assert set(amis.CROP_COMMODITIES) | set(amis.NOT_QUOTED) == crops
    ids = [cid for group in amis.CROP_COMMODITIES.values() for cid in group]
    assert len(ids) == len(set(ids))


# --------------------------------------------------------------------------- #
# Import - database
# --------------------------------------------------------------------------- #

@pytest.fixture(scope="module")
def priced(kb):
    from scripts.seed_training_data import seed_training
    seed_training(ROOT.parent / "data")
    return kb


def page(commodity_id: int, day: date, *fqps: float, name: str = "Test commodity",
         first_market: int = 1) -> amis.CommodityPage:
    return amis.CommodityPage(commodity_id, name, day, tuple(
        amis.Quote(first_market + i, f"Market {first_market + i}", None, None, fqp)
        for i, fqp in enumerate(fqps)))


def run_import(kb, *pages_, failures=None) -> dict:
    with kb.begin() as conn:
        return prices.import_pages(conn, {p.commodity_id: p for p in pages_}, failures or {}, ADMIN)


def punjab_rows(kb, crop_id: str) -> list:
    mp = t.market_prices
    with kb.connect() as conn:
        return conn.execute(select(mp).where(mp.c.crop_id == crop_id, mp.c.province == "Punjab")
                            .order_by(mp.c.effective_from)).all()


def national(kb, crop_id: str):
    mp = t.market_prices
    with kb.connect() as conn:
        return conn.execute(select(mp).where(mp.c.crop_id == crop_id, mp.c.province.is_(None))
                            .order_by(mp.c.effective_from.desc())).first()


def test_a_crop_is_priced_at_the_median_quote_per_40kg_with_the_admins_input_cost(priced):
    kb = priced
    day = date(2026, 10, 1)
    before = last_audit_id(kb)
    # 11000 is the median: one mandi quoting a premium lot must not move the figure.
    result = run_import(kb, page(17, day, 9000, 11000, 12000, 60000, 10000))
    assert result["prices_created"] == ["maize"]
    (row,) = punjab_rows(kb, "maize")
    assert row.price_pkr_per_40kg == 11000 * 40 / 100
    assert row.input_cost_pkr_per_acre == national(kb, "maize").input_cost_pkr_per_acre
    assert (row.effective_from, row.source) == (day, prices.DERIVED_SOURCE)
    assert "5 quote(s) from 5 mandi(s)" in row.notes
    (audit,) = audit_rows_since(kb, before)
    assert (audit.action, audit.table_name, audit.admin_user_id) == ("import", "market_prices", ADMIN)
    assert audit.after["created"][0]["id"] == row.id


def test_pooled_commodities_share_one_median(priced):
    kb = priced
    day = date(2026, 10, 1)
    # desi gram: Gram Black Bareek (9) and Gram Black Mota (144)
    run_import(kb, page(9, day, 20000, 21000), page(144, day, 22000, first_market=10))
    (row,) = punjab_rows(kb, "chickpea")
    assert row.price_pkr_per_40kg == 21000 * 0.4


def test_reimporting_a_day_corrects_it_instead_of_adding_rows(priced):
    kb = priced
    day = date(2026, 10, 2)
    run_import(kb, page(23, day, 16000, 17000, 18000))
    before = last_audit_id(kb)
    result = run_import(kb, page(23, day, 16000, 17500, 18000))   # AMIS corrected a quote
    assert (result["prices_created"], result["prices_updated"]) == ([], ["onion"])
    (row,) = punjab_rows(kb, "onion")
    assert row.price_pkr_per_40kg == 17500 * 0.4
    with kb.connect() as conn:
        assert conn.scalar(select(func.count()).select_from(t.mandi_prices)
                           .where(t.mandi_prices.c.crop_id == "onion")) == 3
    (audit,) = audit_rows_since(kb, before)
    assert audit.before["updated"][0]["price_pkr_per_40kg"] == 17000 * 0.4

    again = run_import(kb, page(23, day, 16000, 17500, 18000))
    assert (again["prices_unchanged"], again["audit_id"]) == (["onion"], None)


def test_an_admin_price_for_the_same_day_is_never_overwritten(priced, client):
    kb = priced
    day = date(2026, 10, 3)
    manual = {"crop_id": "tomato", "province": "Punjab", "price_pkr_per_40kg": 3333,
              "input_cost_pkr_per_acre": 200000, "effective_from": day.isoformat(),
              "source": "Lahore market committee rate sheet"}
    r = client.post(f"{API}/admin/training/prices", headers=AUTH,
                    json={"admin_user_id": ADMIN, "price": manual})
    assert r.status_code == 201, r.text
    result = run_import(kb, page(26, day, 9000, 9500))
    assert "admin-entered" in result["skipped"]["tomato"]
    (row,) = punjab_rows(kb, "tomato")
    assert (row.price_pkr_per_40kg, row.source) == (3333, manual["source"])


def test_input_cost_follows_the_admin_not_the_importers_own_copy(priced):
    kb = priced
    run_import(kb, page(21, date(2026, 10, 4), 10000))
    with kb.begin() as conn:   # the admin revises the national cost of production
        conn.execute(update(t.market_prices).where(t.market_prices.c.crop_id == "potato",
                                                   t.market_prices.c.province.is_(None))
                     .values(input_cost_pkr_per_acre=300000))
    run_import(kb, page(21, date(2026, 10, 5), 10400))
    rows = punjab_rows(kb, "potato")
    assert [r.input_cost_pkr_per_acre for r in rows][-1] == 300000


def test_a_crop_amis_did_not_quote_keeps_its_last_price(priced):
    kb = priced
    result = run_import(kb, page(1, date(2026, 10, 6), 11750), failures={17: "timed out"})
    assert "last price stands" in result["skipped"]["barley"]
    assert result["commodities_failed"] == {"17": "timed out"}
    assert result["not_quoted_by_amis"] == amis.NOT_QUOTED


def test_recommendations_for_punjab_use_the_amis_price_and_others_the_national(priced):
    kb = priced
    run_import(kb, page(1, date(2026, 10, 7), 11000, 12000, 13000))
    with kb.connect() as conn:
        punjab = economics.current_prices(conn, ["wheat"], "Punjab", date(2026, 10, 8))["wheat"]
        sindh = economics.current_prices(conn, ["wheat"], "Sindh", date(2026, 10, 8))["wheat"]
    assert (punjab["price_pkr_per_40kg"], punjab["source"]) == (4800, prices.DERIVED_SOURCE)
    assert sindh["province"] is None


def test_a_profit_costed_on_a_placeholder_price_is_flagged_and_a_live_one_is_not(
        priced, client, monkeypatch):
    monkeypatch.setattr(config, "RECOMMEND_SERVICE_TOKEN", "recommend-token")
    run_import(priced, page(1, amis.today_pkt(), 11000, 12000, 13000))

    def wheat_and_warnings(district: str):
        r = client.post(f"{API}/recommend", headers={"X-Service-Token": "recommend-token"},
                        json={"district": district, "season": "rabi", "limit": 15})
        assert r.status_code == 200, r.text
        body = r.json()
        wheat = next(c for c in body["recommendations"] if c["crop_id"] == "wheat")
        flagged = [w for w in body["warnings"] if "placeholder or out-of-date" in w]
        return wheat, flagged

    wheat, flagged = wheat_and_warnings("Okara")            # Punjab: today's AMIS price
    assert wheat["economics"]["price_source"] == prices.DERIVED_SOURCE
    assert not any("Wheat" in w for w in flagged)

    wheat, flagged = wheat_and_warnings("Sukkur")           # Sindh: the national seed figure
    assert wheat["economics"]["price_province"] is None
    assert any("Wheat" in w for w in flagged)


# --------------------------------------------------------------------------- #
# Endpoints
# --------------------------------------------------------------------------- #

def test_the_board_says_how_far_each_price_can_be_trusted(priced, client, monkeypatch):
    run_import(priced, page(1, date(2026, 10, 7), 11000, 12000, 13000))
    monkeypatch.setattr(amis, "today_pkt", lambda: date(2026, 10, 9))
    body = client.get(f"{API}/prices", params={"province": "Punjab"}).json()
    rows = {r["crop_id"]: r for r in body["prices"]}
    assert rows["wheat"]["status"] == "live" and rows["wheat"]["age_days"] == 2
    assert rows["wheat"]["latest_market"]["quotes"] == 3
    assert rows["sugarcane"]["status"] == "placeholder"
    assert "mill" in rows["sugarcane"]["amis_coverage"]

    monkeypatch.setattr(amis, "today_pkt", lambda: date(2026, 10, 7) + timedelta(days=30))
    stale = {r["crop_id"]: r for r in client.get(f"{API}/prices",
                                                 params={"province": "Punjab"}).json()["prices"]}
    assert stale["wheat"]["status"] == "stale"

    national_only = {r["crop_id"]: r for r in client.get(f"{API}/prices").json()["prices"]}
    assert national_only["wheat"]["status"] == "placeholder"


def test_history_and_mandi_quotes_show_the_evidence(priced, client, monkeypatch):
    monkeypatch.setattr(amis, "today_pkt", lambda: date(2026, 10, 12))
    history = client.get(f"{API}/prices/onion/history", params={"province": "Punjab"}).json()
    assert [d["median_pkr_per_40kg"] for d in history["daily"]] == [17500 * 0.4]
    assert {p["status"] for p in history["prices"]} == {"stale"}   # 10 days old on the 12th

    markets = client.get(f"{API}/prices/onion/markets").json()
    assert markets["price_date"] == "2026-10-02"
    assert sorted(q["fqp_pkr_per_100kg"] for q in markets["quotes"]) == [16000, 17500, 18000]
    assert client.get(f"{API}/prices/no_such_crop/markets").status_code == 404


def test_the_import_endpoint_needs_the_admin_token_and_reports_an_unreachable_amis(
        priced, client, monkeypatch):
    monkeypatch.setattr(config, "RECOMMEND_SERVICE_TOKEN", "recommend-token")
    body = {"admin_user_id": ADMIN}
    for headers in ({}, {"X-Service-Token": "recommend-token"}):
        assert client.post(f"{API}/admin/training/prices/import-amis", headers=headers,
                           json=body).status_code == 401

    def refused(cid):
        raise OSError("refused")
    monkeypatch.setattr(amis, "fetch_page", refused)
    r = client.post(f"{API}/admin/training/prices/import-amis", headers=AUTH, json=body)
    assert r.status_code == 502 and "refused" in r.json()["detail"]

    monkeypatch.setattr(amis, "fetch_page", lambda cid: WHEAT_PAGE if cid == 1 else "<html></html>")
    r = client.post(f"{API}/admin/training/prices/import-amis", headers=AUTH, json=body)
    assert r.status_code == 200, r.text
    assert (r.json()["price_dates"], r.json()["quotes_stored"]) == (["2026-10-14"], len(WHEAT_FQPS))
    md = t.mandi_prices
    with priced.connect() as conn:
        stored = conn.scalars(select(md.c.fqp_pkr_per_100kg).where(
            md.c.crop_id == "wheat", md.c.price_date == date(2026, 10, 14))).all()
    assert sorted(stored) == sorted(WHEAT_FQPS)
