"""Strategy steps 3-6, and the POST /api/v1/analyse contract.

A synthetic field is built directly on a 10 m UTM grid near Rawalpindi: ~200 m
square, with an 80 m stressed square in the middle (64 pixels). Every expected
number is known in advance. The Node API's suite runs the same scenario through
this service against a real parcel stored in PostGIS.
"""
from __future__ import annotations

import pytest

from app.pipeline import analyse, rules, utm

SRID = 32643
E0, N0 = 300000.0, 3720000.0
SIZE = 200.0  # metres
TRIM = 5.0


def _ring(inset: float) -> list[list[float]]:
    corners = [(E0 + inset, N0 + inset), (E0 + SIZE - inset, N0 + inset),
               (E0 + SIZE - inset, N0 + SIZE - inset), (E0 + inset, N0 + SIZE - inset)]
    ring = [list(utm.inverse(e, n, SRID)) for e, n in corners]
    return ring + [ring[0]]


RING = _ring(TRIM)                       # the trimmed boundary, as Node sends it
AREA = (SIZE - 2 * TRIM) ** 2            # trimmed area, m²

# Pixel centres over the *untrimmed* field: 20 x 20, offset 7 m so no centre sits
# exactly on the 5 m trim line (where point-in-polygon is a coin toss). Centres at
# 7..187 m are inside the trimmed field; the last row and column (197 m) are not.
GRID = [(E0 + 7 + 10 * i, N0 + 7 + 10 * j) for i in range(20) for j in range(20)]
CX, CY = E0 + SIZE / 2, N0 + SIZE / 2


def in_patch(e, n):
    return abs(e - CX) < 40 and abs(n - CY) < 40


PATCH = [(e, n) for e, n in GRID if in_patch(e, n)]            # 8 x 8 = 64 centres
PATCH_E = sum(e for e, _ in PATCH) / len(PATCH)
PATCH_N = sum(n for _, n in PATCH) / len(PATCH)


def pass_of(day, fn):
    pixels = []
    for e, n in GRID:
        lon, lat = utm.inverse(e, n, SRID)
        ndvi, ndmi = fn(e, n)
        pixels.append([lon, lat, ndvi, ndmi])
    return {"acquired_on": day, "pixels": pixels}


HEALTHY = lambda e, n: (0.72, 0.25)                                      # noqa: E731
PATCHED = lambda e, n: (0.22, -0.08) if in_patch(e, n) else (0.72, 0.25)  # noqa: E731
BARE = lambda e, n: (0.15, -0.1)                                         # noqa: E731


def run(passes, previous=None):
    return analyse.analyse_parcel(passes, ring=RING, area_m2=AREA, srid=SRID, pixel_size=10,
                                  previous=previous)


# ---------------------------------------------------------------------------
# Step 3
# ---------------------------------------------------------------------------

def test_step3_drops_the_edge_ring_and_keeps_the_indices():
    s3 = analyse.step3(pass_of("2026-10-01", HEALTHY)["pixels"], ring=RING, area_m2=AREA, pixel_size=10)
    assert s3["received"] == 400
    assert len(s3["pixels"]) == 19 * 19          # the row and column 3 m from the far edges are dropped
    assert s3["outside_trim"] == 400 - 361
    assert all(p[2] == 0.72 and p[3] == 0.25 for p in s3["pixels"])
    assert s3["status"] == "usable"
    assert s3["cloud_pct"] < 5                   # trimming is not mistaken for cloud


def test_a_pass_mostly_lost_to_cloud_goes_no_further():
    cloudy = pass_of("2026-10-01", HEALTHY)
    cloudy["pixels"] = cloudy["pixels"][::3]
    a = run([cloudy])[0]
    assert a["step3"]["status"] == "cloudy"
    assert a["step4"] is None and a["step5"] is None and a["zones"] == []


# ---------------------------------------------------------------------------
# Steps 4-5
# ---------------------------------------------------------------------------

def test_step4_removes_040_and_above():
    s4 = analyse.step4([[0, 0, 0.40, 0], [0, 0, 0.399, 0], [0, 0, 0.8, 0], [0, 0, 0.1, 0]])
    assert s4["threshold"] == 0.4
    assert s4["removed_healthy"] == 2
    assert [p[2] for p in s4["weak"]] == [0.399, 0.1]


def test_the_stressed_square_is_one_zone_centred_on_the_square():
    a = run([pass_of("2026-10-01", PATCHED)])[0]
    assert a["step4"]["weak_count"] == 64
    assert len(a["zones"]) == 1
    z = a["zones"][0]
    assert z["pixel_count"] == 64 and z["area_ha"] == 0.64
    assert len(PATCH) == 64
    e, n = utm.forward(z["lng"], z["lat"], SRID)
    assert abs(e - PATCH_E) < 0.01 and abs(n - PATCH_N) < 0.01


def test_clusters_below_01_ha_are_counted_but_not_kept():
    speck = lambda e, n: (0.2, -0.1) if abs(e - CX) < 15 and abs(n - CY) < 15 else (0.72, 0.25)  # noqa: E731
    a = run([pass_of("2026-10-01", speck)])[0]
    assert a["step5"]["clusters_found"] == 1     # a cluster …
    assert a["step5"]["too_small"] == 1          # … but under 0.1 ha
    assert a["zones"] == []


# ---------------------------------------------------------------------------
# Step 6
# ---------------------------------------------------------------------------

def test_the_zone_is_set_against_the_rest_of_the_field():
    z = run([pass_of("2026-10-01", PATCHED)])[0]["zones"][0]
    assert z["mean_ndvi"] == 0.22 and z["rest_mean_ndvi"] == 0.72
    assert z["confirmed"] is True
    assert "0.22 against 0.72 in the rest of the parcel" in z["confirmation"]
    assert z["likely_cause"] == "water_stress"
    assert z["cause_explanation"].startswith("Low canopy moisture (NDMI -0.08)")


def test_and_against_the_same_pixels_in_the_previous_pass_from_the_batch():
    a = run([pass_of("2026-10-01", HEALTHY), pass_of("2026-10-06", PATCHED)])
    assert [p["acquired_on"] for p in a] == ["2026-10-01", "2026-10-06"]
    z = a[1]["zones"][0]
    assert z["prev_mean_ndvi"] == 0.72
    assert z["prev_acquired_on"] == "2026-10-01"
    assert z["ndvi_drop_pct"] == pytest.approx(69.44, abs=0.01)


def test_the_previous_pass_can_come_from_the_caller():
    before = analyse.step3(pass_of("2026-09-26", HEALTHY)["pixels"], ring=RING, area_m2=AREA, pixel_size=10)
    z = run([pass_of("2026-10-06", PATCHED)],
            previous={"acquired_on": "2026-09-26", "pixels": before["pixels"]})[0]["zones"][0]
    assert z["prev_acquired_on"] == "2026-09-26"
    assert z["prev_mean_ndvi"] == 0.72


def test_passes_are_taken_oldest_first_whatever_order_they_arrive_in():
    a = run([pass_of("2026-10-06", PATCHED), pass_of("2026-10-01", HEALTHY)])
    assert [p["acquired_on"] for p in a] == ["2026-10-01", "2026-10-06"]
    assert a[1]["zones"][0]["prev_acquired_on"] == "2026-10-01"


def test_a_field_low_everywhere_is_one_big_zone_not_confirmed():
    z = run([pass_of("2026-10-01", BARE)])[0]["zones"][0]
    assert z["rest_share"] < rules.MIN_REST_SHARE
    assert z["confirmed"] is False
    assert "bare soil" in z["confirmation"]


# ---------------------------------------------------------------------------
# The endpoint
# ---------------------------------------------------------------------------

def _body(passes, previous=None):
    return {"parcel": {"ring": RING, "area_m2": AREA, "srid": SRID}, "pixel_size_m": 10,
            "passes": passes, "previous": previous}


def test_endpoint_runs_steps_3_to_6(client, auth):
    res = client.post("/api/v1/analyse",
                      json=_body([pass_of("2026-10-01", HEALTHY), pass_of("2026-10-06", PATCHED)]),
                      headers=auth)
    assert res.status_code == 200
    body = res.json()
    assert body["model_version"] == "dbscan-py-v1"
    assert len(body["passes"]) == 2
    z = body["passes"][1]["zones"][0]
    assert z["confirmed"] is True and z["pixel_count"] == 64 and z["model_version"] == "dbscan-py-v1"


def test_endpoint_needs_the_token(client):
    assert client.post("/api/v1/analyse", json=_body([])).status_code == 401


def test_endpoint_rejects_a_bad_date(client, auth):
    res = client.post("/api/v1/analyse", json=_body([{"acquired_on": "1 Oct", "pixels": []}]), headers=auth)
    assert res.status_code == 422


def test_endpoint_accepts_no_passes(client, auth):
    res = client.post("/api/v1/analyse", json=_body([]), headers=auth)
    assert res.status_code == 200 and res.json()["passes"] == []


# ---------------------------------------------------------------------------
# Window mode: the service fetches the imagery itself
# ---------------------------------------------------------------------------

def _window_body():
    return {"parcel": {"ring": RING, "area_m2": AREA, "srid": SRID}, "pixel_size_m": 10,
            "window": {"since": "2026-09-01T00:00:00Z", "until": "2026-10-15T00:00:00Z"}}


def test_window_mode_fetches_then_analyses(client, auth, monkeypatch):
    from app.imagery.earthsearch import EarthSearchProvider
    from app.routers import analyse as router
    from tests.sentinel2_fixtures import SEARCH_URL, fake_earth_search, make_item

    def dn(band, e, n):
        stressed = {"red": 1500, "nir": 2000, "nir08": 1800, "swir16": 2200, "scl": 4}
        healthy = {"red": 400, "nir": 4000, "nir08": 3000, "swir16": 2000, "scl": 4}
        return (stressed if in_patch(e, n) else healthy)[band]

    net = fake_earth_search([make_item(id="S2B_T", datetime="2026-10-06T05:55:00Z", ring=RING, value=dn)])
    monkeypatch.setattr(router, "imagery_provider", lambda: EarthSearchProvider(fetch=net, search_url=SEARCH_URL))
    res = client.post("/api/v1/analyse", json=_window_body(), headers=auth)
    assert res.status_code == 200, res.text
    body = res.json()
    assert body["provider"] == "earth-search"
    [p] = body["passes"]
    assert p["acquired_on"] == "2026-10-06" and p["image_ids"] == ["S2B_T"]
    assert p["acquired_at"].startswith("2026-10-06T05:55:00")
    assert len(p["zones"]) == 1 and p["zones"][0]["confirmed"] is True


def test_window_mode_imagery_failure_is_a_502_with_the_reason(client, auth, monkeypatch):
    from app.imagery.common import ProviderError
    from app.routers import analyse as router

    class Down:
        name = "earth-search"

        def fetch_scenes(self, **kw):
            raise ProviderError("reading pass 2026-10-11: terminated")

    monkeypatch.setattr(router, "imagery_provider", lambda: Down())
    res = client.post("/api/v1/analyse", json=_window_body(), headers=auth)
    assert res.status_code == 502
    assert res.json()["detail"] == "Imagery provider failed: reading pass 2026-10-11: terminated"


def test_window_and_passes_together_are_refused(client, auth):
    body = _window_body()
    body["passes"] = []
    assert client.post("/api/v1/analyse", json=body, headers=auth).status_code == 422


def test_supplied_passes_report_their_source(client, auth):
    res = client.post("/api/v1/analyse", json=_body([pass_of("2026-10-01", HEALTHY)]), headers=auth)
    assert res.json()["provider"] == "supplied"
