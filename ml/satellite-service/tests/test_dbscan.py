"""The DBSCAN stress-zone model (strategy step 5).

Hand-built cases pin what a farmer would notice — a patch is a cluster, a speck is
noise, a one-pixel line is noise — and a cross-check runs PostGIS ST_ClusterDBSCAN
on the same points: the two must agree on every noise point and on the partition
of every core point. Border points are not compared: one reachable from two cores
joins whichever reached it first, which is iteration order in any correct DBSCAN.
"""
from __future__ import annotations

import json

import pytest

from app.pipeline import dbscan, utm

SRID = 32643
ORIGIN = (300005.0, 3720005.0)  # a 10 m pixel centre near Rawalpindi


def pixels_at(cells, ndvi=0.2, ndmi=-0.05):
    """Pixels at grid cells (i, j), 10 m apart, as [lon, lat, ndvi, ndmi]."""
    out = []
    for i, j in cells:
        lon, lat = utm.inverse(ORIGIN[0] + i * 10, ORIGIN[1] + j * 10, SRID)
        out.append([lon, lat, ndvi, ndmi])
    return out


def block(i0, j0, w, h):
    return [(i, j) for i in range(i0, i0 + w) for j in range(j0, j0 + h)]


def run(pixels):
    return dbscan.cluster(pixels, srid=SRID, pixel_size=10)


# ---------------------------------------------------------------------------
# What counts as a zone
# ---------------------------------------------------------------------------

def test_two_separate_patches_are_two_clusters():
    r = run(pixels_at(block(0, 0, 3, 3) + block(6, 0, 3, 3)))
    assert [c["pixel_count"] for c in r["clusters"]] == [9, 9]
    assert r["noise"] == 0


def test_corner_touching_pixels_are_one_patch():
    r = run(pixels_at(block(0, 0, 2, 2) + block(2, 2, 2, 2)))
    assert len(r["clusters"]) == 1
    assert r["clusters"][0]["pixel_count"] == 8


def test_a_speck_of_two_pixels_is_noise():
    r = run(pixels_at([(0, 0), (1, 0)]))
    assert r["clusters"] == [] and r["noise"] == 2


def test_a_one_pixel_wide_line_is_noise():
    """A canal bank or a track is a line, not a patch — it must not raise a task."""
    r = run(pixels_at(block(0, 0, 12, 1)))
    assert r["clusters"] == [] and r["noise"] == 12


def test_centroid_is_the_middle_of_the_patch_on_the_ground():
    r = run(pixels_at(block(0, 0, 3, 3)))
    c = r["clusters"][0]["centroid"]
    e, n = utm.forward(c["lng"], c["lat"], SRID)
    assert e == pytest.approx(ORIGIN[0] + 10, abs=0.01)
    assert n == pytest.approx(ORIGIN[1] + 10, abs=0.01)


def test_worst_first_and_a_missing_ndmi_is_skipped():
    mild = pixels_at(block(0, 0, 3, 3), 0.35, 0.05)
    bad = pixels_at(block(10, 0, 3, 3), 0.12, -0.2)
    bad[0][3] = None
    r = run(mild + bad)
    assert r["clusters"][0]["mean_ndvi"] == pytest.approx(0.12)
    assert r["clusters"][0]["mean_ndmi"] == pytest.approx(-0.2)
    assert r["clusters"][1]["mean_ndvi"] == pytest.approx(0.35)


def test_all_ndmi_missing_gives_none_not_zero():
    pts = pixels_at(block(0, 0, 3, 3), ndmi=None)
    assert run(pts)["clusters"][0]["mean_ndmi"] is None


def test_indices_point_back_into_the_request():
    assert sorted(run(pixels_at(block(0, 0, 3, 3)))["clusters"][0]["indices"]) == list(range(9))


def test_reports_its_version_and_parameters():
    r = run(pixels_at(block(0, 0, 3, 3)))
    assert r["model"] == dbscan.MODEL_VERSION == "dbscan-py-v1"
    assert r["params"] == {"eps_m": 15.0, "min_points": 4, "eps_pixels": 1.5}


def test_no_input_no_clusters():
    assert run([]) == {"model": dbscan.MODEL_VERSION,
                       "params": {"eps_m": 15.0, "min_points": 4, "eps_pixels": 1.5},
                       "clusters": [], "noise": 0}


# ---------------------------------------------------------------------------
# Agrees with PostGIS ST_ClusterDBSCAN
# ---------------------------------------------------------------------------

def _rng(seed):
    """Deterministic pseudo-random numbers (the same generator the Node tests used)."""
    state = seed

    def nxt():
        nonlocal state
        state = (state * 1103515245 + 12345) % 2147483648
        return state / 2147483648
    return nxt


def _compare(conn, points, eps=15.0, min_points=4):
    ours = dbscan.dbscan(points, eps, min_points)
    with conn.cursor() as cur:
        cur.execute(
            """SELECT i, ST_ClusterDBSCAN(ST_MakePoint(x, y), eps := %s, minpoints := %s) OVER ()
                 FROM jsonb_to_recordset(%s::jsonb) AS t(i int, x float8, y float8)""",
            (eps, min_points, json.dumps([{"i": i, "x": p[0], "y": p[1]} for i, p in enumerate(points)])),
        )
        theirs = [None] * len(points)
        for i, cid in cur.fetchall():
            theirs[i] = -1 if cid is None else cid

    core = [sum(1 for q in points if (p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 <= eps * eps) >= min_points
            for p in points]

    assert [label == -1 for label in ours] == [label == -1 for label in theirs]  # same noise
    pairs: dict[int, int] = {}
    for i, is_core in enumerate(core):
        if not is_core:
            continue
        if ours[i] in pairs:
            assert pairs[ours[i]] == theirs[i]
        else:
            pairs[ours[i]] = theirs[i]
    assert len(set(pairs.values())) == len(pairs)  # same partition of core points
    return {"clusters": len(pairs), "noise": sum(1 for label in ours if label == -1)}


def test_agrees_with_postgis_on_scattered_points(pg):
    r = _rng(42)
    res = _compare(pg, [[r() * 400, r() * 400] for _ in range(600)])
    assert res["clusters"] > 3 and res["noise"] > 10


def test_agrees_with_postgis_on_a_field_with_holes_specks_and_lines(pg):
    r = _rng(7)
    points = [[i * 10 + 5, j * 10 + 5] for i in range(40) for j in range(40) if r() < 0.45]
    assert _compare(pg, points)["clusters"] > 0
