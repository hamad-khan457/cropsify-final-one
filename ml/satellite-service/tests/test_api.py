"""The HTTP contract: health, the service token, and POST /api/v1/cluster."""
from __future__ import annotations

from fastapi.testclient import TestClient

from app import config
from app.main import app
from tests.test_dbscan import SRID, block, pixels_at


def _body(pixels, **extra):
    return {"pixels": pixels, "srid": SRID, "pixel_size_m": 10, **extra}


def test_health_is_open_and_names_the_model(client):
    res = client.get("/health")
    assert res.status_code == 200
    body = res.json()
    assert body["status"] == "ok"
    assert body["service"] == "cropsify-satellite-service"
    assert body["model_version"] == "dbscan-py-v1"


def test_cluster_returns_a_patch_with_a_lon_lat_centroid(client, auth):
    res = client.post("/api/v1/cluster", json=_body(pixels_at(block(0, 0, 3, 3))), headers=auth)
    assert res.status_code == 200
    body = res.json()
    assert body["model"] == "dbscan-py-v1"
    assert len(body["clusters"]) == 1
    c = body["clusters"][0]
    assert c["pixel_count"] == 9
    assert set(c["centroid"]) == {"lat", "lng"}
    assert body["noise"] == 0


def test_null_ndmi_is_accepted(client, auth):
    pixels = pixels_at(block(0, 0, 3, 3), ndmi=None)
    res = client.post("/api/v1/cluster", json=_body(pixels), headers=auth)
    assert res.status_code == 200
    assert res.json()["clusters"][0]["mean_ndmi"] is None


def test_missing_token_is_refused(client):
    assert client.post("/api/v1/cluster", json=_body([])).status_code == 401


def test_wrong_token_is_refused(client):
    res = client.post("/api/v1/cluster", json=_body([]), headers={"X-Service-Token": "nope"})
    assert res.status_code == 401


def test_an_unset_token_disables_the_api(monkeypatch):
    """No configured token must mean reject, never accept anything."""
    monkeypatch.setattr(config, "SERVICE_TOKEN", "")
    res = TestClient(app).post("/api/v1/cluster", json=_body([]), headers={"X-Service-Token": ""})
    assert res.status_code == 401


def test_a_non_utm_srid_is_rejected(client, auth):
    res = client.post("/api/v1/cluster", json={"pixels": [], "srid": 4326, "pixel_size_m": 10}, headers=auth)
    assert res.status_code == 422


def test_a_malformed_pixel_is_rejected(client, auth):
    res = client.post("/api/v1/cluster", json=_body([[73.1, 33.6]]), headers=auth)
    assert res.status_code == 422


def test_an_out_of_range_coordinate_is_rejected(client, auth):
    res = client.post("/api/v1/cluster", json=_body([[300000, 3720000, 0.2, 0.0]]), headers=auth)
    assert res.status_code == 422
