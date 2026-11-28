"""Shared fixtures.

The service never touches a database. PostGIS appears only here, as the reference
the maths is checked against (ST_Transform for the projection, ST_ClusterDBSCAN
for the clustering). Those checks skip, loudly, when PostGIS is unreachable, so the
rest of the suite runs on a machine without Docker.

Connection: TEST_DB_HOST / TEST_DB_PORT / TEST_DB_NAME / TEST_DB_USER /
TEST_DB_PASSWORD, defaulting to the Docker database on 127.0.0.1:5433.
"""
from __future__ import annotations

import os

import pytest
from fastapi.testclient import TestClient

from app import config
from app.main import app

TOKEN = "test_satellite_token"


@pytest.fixture(scope="session")
def pg():
    psycopg = pytest.importorskip("psycopg")
    try:
        conn = psycopg.connect(
            host=os.getenv("TEST_DB_HOST", "127.0.0.1"),
            port=int(os.getenv("TEST_DB_PORT", "5433")),
            dbname=os.getenv("TEST_DB_NAME", "cropsify_db"),
            user=os.getenv("TEST_DB_USER", "postgres"),
            password=os.getenv("TEST_DB_PASSWORD", ""),
            connect_timeout=5,
        )
    except Exception as exc:  # noqa: BLE001 - any driver error means "no PostGIS here"
        pytest.skip(f"PostGIS not reachable for the parity checks: {exc}")
    yield conn
    conn.close()


@pytest.fixture()
def client(monkeypatch):
    monkeypatch.setattr(config, "SERVICE_TOKEN", TOKEN)
    return TestClient(app)


@pytest.fixture()
def auth():
    return {"X-Service-Token": TOKEN}
