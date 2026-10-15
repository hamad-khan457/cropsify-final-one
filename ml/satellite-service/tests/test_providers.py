"""Imagery providers: the shared pass helpers, choosing a provider, and the Earth
Engine provider's orchestration.

Earth Engine itself cannot be reached from a test: its two network seams
(`_list`, `_sample`) are stood in for, and everything around them — grouping
tiles into passes, cleaning pixels, configuration, error handling — runs for
real. The expression graph those seams build is checked by a live run.
"""
from __future__ import annotations

from datetime import datetime, timezone

import pytest

from app import config
from app.imagery import common, gee, providers
from app.imagery.common import ProviderError
from app.pipeline import utm

# ---------------------------------------------------------------------------
# Shared helpers — ported case for case from the Node API's satellite.test.js
# ---------------------------------------------------------------------------


def test_pixel_size_stays_at_10_m_until_a_parcel_would_exceed_one_response():
    assert common.pixel_size_for(400000) == 10        # ~100 acres
    # ~500 acres is exactly MAX_PIXELS at 20 m; one square metre more needs 30 m.
    assert common.pixel_size_for(2000000) == 20
    assert common.pixel_size_for(2000001) == 30
    assert 2000000 / (20 * 20) == common.MAX_PIXELS


def test_utm_zone_covers_pakistan():
    assert utm.srid_for(67.0, 24.9) == 32642          # Karachi
    assert utm.srid_for(73.0, 33.6) == 32643          # Rawalpindi
    assert utm.srid_for(71.5, 30.2) == 32642          # Multan


def test_two_tiles_from_the_same_day_become_one_pass():
    t = datetime(2026, 9, 1, 5, 51, tzinfo=timezone.utc).timestamp() * 1000
    passes = common.group_passes([(t, "A"), (t + 3000, "B"), (t + 5 * 86400000, "C")])
    assert len(passes) == 2
    assert passes[0]["acquired_on"] == "2026-09-01" and passes[0]["image_ids"] == ["A", "B"]
    assert passes[0]["acquired_at"] == datetime(2026, 9, 1, 5, 51, tzinfo=timezone.utc)


def test_non_finite_or_out_of_range_indices_are_dropped_not_stored_as_zero():
    assert common.clean_pixels([
        [73.1234567, 33.1234567, 0.71234, 0.2], [73, 33, None, 0.1], [73, 33, 1.5, 0], [73, 33, 0.5, None],
        [73, 33, float("nan"), 0.1],
    ]) == [[73.123457, 33.123457, 0.712, 0.2], [73, 33, 0.5, None]]


# ---------------------------------------------------------------------------
# Choosing a provider
# ---------------------------------------------------------------------------

@pytest.fixture()
def env(monkeypatch):
    def set_(**kw):
        for k in ("SATELLITE_PROVIDER", "GEE_PROJECT", "GEE_SERVICE_ACCOUNT_KEY_FILE", "GEE_SERVICE_ACCOUNT_KEY"):
            monkeypatch.setattr(config, k, kw.get(k, ""))
    return set_


def test_with_no_earth_engine_account_it_uses_earth_search(env):
    env()
    assert providers.choose() == providers.Choice("earth-search", True, None)


def test_with_a_project_and_key_it_uses_earth_engine_unpinned(env):
    env(GEE_PROJECT="p", GEE_SERVICE_ACCOUNT_KEY='{"client_email": "x"}')
    assert providers.choose().name == "gee"


@pytest.mark.parametrize("kw,reason", [
    ({"SATELLITE_PROVIDER": "off"}, "SATELLITE_PROVIDER=off"),
    ({"SATELLITE_PROVIDER": "gee"}, "GEE_PROJECT"),
    ({"SATELLITE_PROVIDER": "gee", "GEE_PROJECT": "p"}, "GEE_SERVICE_ACCOUNT_KEY"),
    ({"SATELLITE_PROVIDER": "landsat"}, "landsat is not gee, earth-search or off"),
])
def test_a_provider_that_cannot_run_says_why(env, kw, reason):
    env(**kw)
    choice = providers.choose()
    assert choice.configured is False
    assert reason in choice.reason


def test_health_reports_the_provider_and_why_it_cannot_run(env, client):
    env(SATELLITE_PROVIDER="gee")
    body = client.get("/health").json()
    assert body["imagery_provider"] == "gee"
    assert body["imagery_configured"] is False
    assert "GEE_PROJECT" in body["imagery_reason"]


def test_analyse_with_no_usable_provider_is_a_503_with_the_reason(env, client, auth):
    env(SATELLITE_PROVIDER="off")
    res = client.post("/api/v1/analyse", headers=auth, json={
        "parcel": {"ring": [[73, 33], [73.001, 33], [73.001, 33.001], [73, 33]], "area_m2": 10000, "srid": 32643},
        "window": {"since": "2026-09-01T00:00:00Z", "until": "2026-10-01T00:00:00Z"}})
    assert res.status_code == 503
    assert "SATELLITE_PROVIDER=off" in res.json()["detail"]


# ---------------------------------------------------------------------------
# The Earth Engine provider, with its two network seams stood in for
# ---------------------------------------------------------------------------

RING = [[72.999, 33.599], [73.001, 33.599], [73.001, 33.601], [72.999, 33.601], [72.999, 33.599]]
SINCE = datetime(2026, 9, 1, tzinfo=timezone.utc)
UNTIL = datetime(2026, 10, 1, tzinfo=timezone.utc)


class FakeGee(gee.GeeProvider):
    def __init__(self, rows, pixels_by_day, fail=None):
        self.rows, self.pixels_by_day, self.fail, self.sampled = rows, pixels_by_day, fail, []

    def _list(self, ring, since, until):
        if self.fail == "list":
            raise RuntimeError("Caller does not have required permission to use project p")
        return self.rows

    def _sample(self, ring, acquired_on, srid, pixel_size):
        self.sampled.append((acquired_on, srid, pixel_size))
        return self.pixels_by_day[acquired_on]


@pytest.fixture()
def configured(env):
    env(GEE_PROJECT="p", GEE_SERVICE_ACCOUNT_KEY='{"client_email": "x"}')


def ms(y, m, d, h=5, mi=51):
    return datetime(y, m, d, h, mi, tzinfo=timezone.utc).timestamp() * 1000


def test_gee_groups_tiles_into_passes_samples_each_once_and_cleans(configured):
    fake = FakeGee(
        rows=[(ms(2026, 9, 20), "T43SCT_late"), (ms(2026, 9, 5), "T43SCT_a"), (ms(2026, 9, 5, mi=52), "T43SCS_b")],
        pixels_by_day={"2026-09-05": [[73.0000004, 33.6, 0.71234, 0.2], [73, 33.6, 1.7, 0.1]],
                       "2026-09-20": [[73, 33.6, 0.3, None]]},
    )
    scenes = fake.fetch_scenes(ring=RING, srid=32643, pixel_size=10, since=SINCE, until=UNTIL)
    assert [s["acquired_on"] for s in scenes] == ["2026-09-05", "2026-09-20"]   # oldest first
    assert scenes[0]["image_ids"] == ["T43SCT_a", "T43SCS_b"]                    # overlap = one pass
    assert scenes[0]["pixels"] == [[73.0, 33.6, 0.712, 0.2]]                      # 1.7 dropped, rounded
    assert scenes[1]["pixels"] == [[73, 33.6, 0.3, None]]
    assert fake.sampled == [("2026-09-05", 32643, 10), ("2026-09-20", 32643, 10)]


def test_gee_with_no_passes_is_an_empty_list(configured):
    assert FakeGee([], {}).fetch_scenes(ring=RING, srid=32643, pixel_size=10, since=SINCE, until=UNTIL) == []


def test_an_earth_engine_error_is_a_provider_error_naming_it(configured):
    with pytest.raises(ProviderError, match="Earth Engine: Caller does not have required permission"):
        FakeGee([], {}, fail="list").fetch_scenes(ring=RING, srid=32643, pixel_size=10, since=SINCE, until=UNTIL)


def test_gee_unconfigured_refuses_before_touching_google(env):
    env()
    fake = FakeGee([(ms(2026, 9, 5), "x")], {"2026-09-05": []})
    with pytest.raises(ProviderError, match="not configured"):
        fake.fetch_scenes(ring=RING, srid=32643, pixel_size=10, since=SINCE, until=UNTIL)
    assert fake.sampled == []


def test_window_mode_uses_the_chosen_provider(configured, client, auth, monkeypatch):
    fake = FakeGee(rows=[(ms(2026, 9, 5), "T")], pixels_by_day={"2026-09-05": []})
    monkeypatch.setattr(providers, "provider_for", lambda choice: fake)
    res = client.post("/api/v1/analyse", headers=auth, json={
        "parcel": {"ring": RING, "area_m2": 40000, "srid": 32643},
        "window": {"since": "2026-09-01T00:00:00Z", "until": "2026-10-01T00:00:00Z"}})
    assert res.status_code == 200, res.text
    body = res.json()
    assert body["provider"] == "gee"
    assert body["pixel_size_m"] == 10
    assert body["passes"][0]["image_ids"] == ["T"]
    assert body["passes"][0]["step3"]["status"] == "cloudy"    # no clear pixels


def test_the_service_chooses_the_pixel_size_from_the_untrimmed_area(configured, client, auth, monkeypatch):
    fake = FakeGee(rows=[], pixels_by_day={})
    monkeypatch.setattr(providers, "provider_for", lambda choice: fake)
    res = client.post("/api/v1/analyse", headers=auth, json={
        "parcel": {"ring": RING, "area_m2": 1900000, "full_area_m2": 2000001, "srid": 32643},
        "window": {"since": "2026-09-01T00:00:00Z", "until": "2026-10-01T00:00:00Z"}})
    assert res.json()["pixel_size_m"] == 30
