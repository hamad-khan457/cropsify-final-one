"""WGS 84 <-> UTM: round trips, and agreement with PostGIS ST_Transform."""
from __future__ import annotations

import pytest

from app.pipeline import utm

# Points across Pakistan's three UTM zones, including one near a zone edge.
POINTS = [
    (73.1544, 33.6487, 32643),   # Islamabad (University parcel)
    (71.5248, 30.1708, 32642),   # Multan (stadium parcel)
    (67.0099, 24.8607, 32642),   # Karachi
    (62.0000, 25.1000, 32641),   # Gwadar side
    (72.0010, 32.0000, 32643),   # just inside zone 43
    (71.9500, 32.0000, 32643),   # just outside zone 43, read in its neighbour's grid
]


def test_srid_for_pakistan():
    assert utm.srid_for(73.15, 33.65) == 32643
    assert utm.srid_for(71.52, 30.17) == 32642
    assert utm.srid_for(62.5, 25.1) == 32641


def test_zone_of_rejects_non_utm():
    with pytest.raises(ValueError):
        utm.zone_of(4326)


@pytest.mark.parametrize("lon,lat,srid", POINTS)
def test_round_trip_is_within_a_millimetre(lon, lat, srid):
    """The series is truncated at n^3, so a round trip drifts by a fraction of a
    millimetre (measured ~0.3 mm here) — 1e-8 degrees is about 1 mm."""
    e, n = utm.forward(lon, lat, srid)
    lon2, lat2 = utm.inverse(e, n, srid)
    assert lon2 == pytest.approx(lon, abs=1e-8)
    assert lat2 == pytest.approx(lat, abs=1e-8)


@pytest.mark.parametrize("lon,lat,srid", POINTS)
def test_forward_agrees_with_postgis(pg, lon, lat, srid):
    with pg.cursor() as cur:
        cur.execute(
            "SELECT ST_X(g), ST_Y(g) FROM ST_Transform(ST_SetSRID(ST_MakePoint(%s, %s), 4326), %s) g",
            (lon, lat, srid),
        )
        px, py = cur.fetchone()
    e, n = utm.forward(lon, lat, srid)
    # Centimetres is what a 10 m pixel needs; the series does far better.
    assert e == pytest.approx(px, abs=0.01)
    assert n == pytest.approx(py, abs=0.01)
