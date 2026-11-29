"""Constants and helpers shared by the test modules (fixtures live in conftest.py)."""
from __future__ import annotations

import os
from pathlib import Path

from sqlalchemy import func, select

from app import tables as t

ROOT = Path(__file__).resolve().parents[1]
TEST_SCHEMA = os.getenv("ASSISTANT_KB_TEST_SCHEMA", "assistant_kb_test")
TOKEN = "test-service-token"
AUTH = {"X-Service-Token": TOKEN}
API = "/api/v1"


def last_audit_id(kb) -> int:
    with kb.connect() as conn:
        return conn.scalar(select(func.coalesce(func.max(t.kb_loads.c.id), 0)))


def audit_rows_since(kb, audit_id: int) -> list:
    with kb.connect() as conn:
        return conn.execute(select(t.kb_loads).where(t.kb_loads.c.id > audit_id)
                            .order_by(t.kb_loads.c.id)).all()
