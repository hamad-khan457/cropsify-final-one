"""The Earth Search provider, offline: a fake catalogue and synthetic COGs.
Ported case for case from the Node API's satellite.earthsearch.test.js."""
from __future__ import annotations

import json
import math
from datetime import datetime, timezone

import pytest

from app.imagery import earthsearch as es
from app.imagery.common import ProviderError
from app.imagery.http import Response
from app.pipeline import utm
from tests.sentinel2_fixtures import SEARCH_URL, FakeNet, fake_earth_search, make_item

# ~185 m x 222 m near Rawalpindi, the same shape the Node job tests use.
RING = [[72.999, 33.599], [73.001, 33.599], [73.001, 33.601], [72.999, 33.601], [72.999, 33.599]]
SRID = 32643
_pts = [utm.forward(lon, lat, SRID) for lon, lat in RING]
CX = round(((min(p[0] for p in _pts) + max(p[0] for p in _pts)) / 2) / 20) * 20
CY = round(((min(p[1] for p in _pts) + max(p[1] for p in _pts)) / 2) / 20) * 20


def in_patch(e, n):
    return abs(e - CX) < 40 and abs(n - CY) < 40   # an 80 m square: 64 pixels at 10 m


# DNs with the BOA offset already removed (reflectance = DN / 10 000).
HEALTHY = {"red": 400, "nir": 4000, "nir08": 3000, "swir16": 2000, "scl": 4}
STRESSED = {"red": 1500, "nir": 2000, "nir08": 1800, "swir16": 2200, "scl": 4}
NDVI = {"healthy": 0.818, "stressed": 0.143}
NDMI = {"healthy": 0.2, "stressed": -0.1}


def patched(band, e, n):
    return (STRESSED if in_patch(e, n) else HEALTHY)[band]


SINCE = datetime(2026, 9, 1, tzinfo=timezone.utc)
UNTIL = datetime(2026, 10, 1, tzinfo=timezone.utc)


def run(made, net=None):
    net = net or fake_earth_search(made)
    provider = es.EarthSearchProvider(fetch=net, search_url=SEARCH_URL)
    return provider.fetch_scenes(ring=RING, srid=SRID, pixel_size=10, since=SINCE, until=UNTIL), net


@pytest.fixture(autouse=True)
def _no_retry_pause(monkeypatch):
    monkeypatch.setenv("EARTH_SEARCH_RETRY_DELAY_MS", "0")


def test_dn_to_reflectance_applies_the_boa_offset_only_when_earth_search_has_not():
    asset = {"raster:bands": [{"scale": 0.0001, "offset": -0.1}]}
    applied = {"properties": {"earthsearch:boa_offset_applied": True}, "assets": {"red": asset}}
    raw = {"properties": {"earthsearch:boa_offset_applied": False}, "assets": {"red": asset}}
    assert es.reflectance_fn(applied, "red")(1500) == pytest.approx(0.15)
    assert es.reflectance_fn(raw, "red")(2500) == pytest.approx(0.15)
    assert es.reflectance_fn({"properties": {}, "assets": {}}, "red")(1500) == pytest.approx(0.15)


def test_the_pixel_grid_is_the_set_of_centres_postgis_st_squaregrid_gives(pg):
    with pg.cursor() as cur:
        cur.execute(
            """WITH b AS (SELECT ST_Transform(ST_SetSRID(ST_GeomFromGeoJSON(%s), 4326), %s) AS g)
               SELECT ST_X(ST_Transform(ST_Centroid(c.geom), 4326)), ST_Y(ST_Transform(ST_Centroid(c.geom), 4326))
                 FROM b, ST_SquareGrid(10, b.g) c WHERE ST_Intersects(ST_Centroid(c.geom), b.g)""",
            (json.dumps({"type": "Polygon", "coordinates": [RING]}), SRID))
        rows = cur.fetchall()
    grid = es.pixel_grid(RING, SRID, 10)
    assert len(grid) == len(rows)
    metres = lambda a, b: math.hypot((a[0] - b[0]) * 92700, (a[1] - b[1]) * 111000)  # noqa: E731
    assert [g for g in grid if not any(metres(g, r) < 0.01 for r in rows)] == []


def test_a_pass_becomes_ndvi_ndmi_and_the_stressed_square_lands_where_it_is():
    scenes, _ = run([make_item(id="S2C_A", datetime="2026-09-10T05:55:00Z", ring=RING, value=patched)])
    assert len(scenes) == 1
    s = scenes[0]
    assert s["acquired_on"] == "2026-09-10" and s["image_ids"] == ["S2C_A"]
    assert len(s["pixels"]) == len(es.pixel_grid(RING, SRID, 10))
    stressed = [p for p in s["pixels"] if p[2] < 0.4]
    assert len(stressed) == 64
    for lon, lat, ndvi, ndmi in stressed:
        assert in_patch(*utm.forward(lon, lat, SRID))
        assert ndvi == pytest.approx(NDVI["stressed"], abs=1e-3)
        assert ndmi == pytest.approx(NDMI["stressed"], abs=1e-3)
    healthy = [p for p in s["pixels"] if p[2] >= 0.4]
    assert all(abs(p[2] - NDVI["healthy"]) < 0.001 and abs(p[3] - NDMI["healthy"]) < 0.001 for p in healthy)


def test_a_scene_still_carrying_the_1000_offset_gives_the_same_indices():
    shifted = lambda band, e, n: patched(band, e, n) + (0 if band == "scl" else 1000)  # noqa: E731
    scenes, _ = run([make_item(id="RAW", datetime="2026-09-10T05:55:00Z", ring=RING, value=shifted, applied=False)])
    values = [p[2] for p in scenes[0]["pixels"]]
    assert min(values) == pytest.approx(NDVI["stressed"], abs=1e-3)
    assert max(values) == pytest.approx(NDVI["healthy"], abs=1e-3)


def test_cloud_pixels_are_masked_never_read_as_dead_crop():
    # Scene classification 9 (high-probability cloud) over the northern half.
    cloudy = lambda band, e, n: 9 if band == "scl" and n > CY else patched(band, e, n)  # noqa: E731
    scenes, _ = run([make_item(id="C", datetime="2026-09-10T05:55:00Z", ring=RING, value=cloudy)])
    pixels = scenes[0]["pixels"]
    assert 0 < len(pixels) < len(es.pixel_grid(RING, SRID, 10)) * 0.6
    # SCL is 20 m, so the mask edge is the 20 m pixel row containing CY.
    assert all(utm.forward(lon, lat, SRID)[1] < CY + 20 for lon, lat, *_ in pixels)


def test_two_tiles_of_one_pass_mosaic_into_one_scene_the_edge_is_not_cloud():
    east_only = lambda band, e, n: 0 if e < CX else patched(band, e, n)  # noqa: E731
    scenes, _ = run([
        make_item(id="A", datetime="2026-09-10T05:55:00Z", ring=RING, value=east_only),
        make_item(id="B", datetime="2026-09-10T05:55:03Z", ring=RING, value=patched),
    ])
    assert len(scenes) == 1
    assert sorted(scenes[0]["image_ids"]) == ["A", "B"]
    assert len(scenes[0]["pixels"]) == len(es.pixel_grid(RING, SRID, 10))


def test_passes_on_different_days_come_back_oldest_first():
    scenes, _ = run([
        make_item(id="LATE", datetime="2026-09-20T05:55:00Z", ring=RING, value=patched),
        make_item(id="EARLY", datetime="2026-09-05T05:55:00Z", ring=RING, value=patched),
    ])
    assert [s["acquired_on"] for s in scenes] == ["2026-09-05", "2026-09-20"]


def test_the_search_asks_for_parcel_window_cloud_ceiling_and_follows_next_links():
    a = make_item(id="P1", datetime="2026-09-05T05:55:00Z", ring=RING, value=patched)
    b = make_item(id="P2", datetime="2026-09-15T05:55:00Z", ring=RING, value=patched)
    bodies = []

    def search(body):
        bodies.append(body)
        if body.get("next"):
            return {"features": [b["item"]], "links": []}
        return {"features": [a["item"]],
                "links": [{"rel": "next", "href": SEARCH_URL, "method": "POST", "body": {"next": "tok"}, "merge": True}]}

    net = FakeNet({**a["files"], **b["files"]}, {SEARCH_URL: search})
    scenes, _ = run([], net)
    assert [s["image_ids"][0] for s in scenes] == ["P1", "P2"]
    assert bodies[0]["collections"] == ["sentinel-2-l2a"]
    assert bodies[0]["intersects"] == {"type": "Polygon", "coordinates": [RING]}
    assert bodies[0]["datetime"] == "2026-09-01T00:00:00.000Z/2026-10-01T00:00:00.000Z"
    assert bodies[0]["query"] == {"eo:cloud_cover": {"lt": 80}}
    assert bodies[1]["next"] == "tok" and bodies[1]["collections"] == ["sentinel-2-l2a"]


def test_a_failing_catalogue_or_file_is_a_provider_error():
    down = es.EarthSearchProvider(fetch=lambda url, **kw: Response(503, b""), search_url=SEARCH_URL)
    with pytest.raises(ProviderError):
        down.fetch_scenes(ring=RING, srid=SRID, pixel_size=10, since=SINCE, until=UNTIL)

    made = make_item(id="GONE", datetime="2026-09-10T05:55:00Z", ring=RING, value=patched)
    net = FakeNet({}, {SEARCH_URL: {"features": [made["item"]], "links": []}})
    with pytest.raises(ProviderError, match="reading pass 2026-09-10: HTTP 404"):
        run([], net)


def test_a_momentary_dns_failure_on_the_search_is_retried():
    net = fake_earth_search([make_item(id="DNS", datetime="2026-09-10T05:55:00Z", ring=RING, value=patched)])
    blips = {"n": 1}

    def flaky(url, **kw):
        if url == SEARCH_URL and blips["n"] > 0:
            blips["n"] -= 1
            raise OSError("getaddrinfo failed")
        return net(url, **kw)

    scenes, _ = run([], flaky)
    assert len(scenes) == 1 and blips["n"] == 0


def test_a_search_that_stays_unreachable_names_it_a_4xx_is_not_retried():
    calls = {"n": 0}

    def dead(url, **kw):
        calls["n"] += 1
        raise OSError("getaddrinfo failed")

    with pytest.raises(ProviderError, match="Earth Search unreachable"):
        run([], dead)
    assert calls["n"] == 2

    calls["n"] = 0

    def bad(url, **kw):
        calls["n"] += 1
        return Response(400, b"")

    with pytest.raises(ProviderError, match="HTTP 400"):
        run([], bad)
    assert calls["n"] == 1


def test_no_passes_in_the_window_is_an_empty_list():
    scenes, _ = run([])
    assert scenes == []
