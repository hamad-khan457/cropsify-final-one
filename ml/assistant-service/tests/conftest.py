"""Test settings and the database fixtures shared by every test module.

Settings are applied before app.config is imported:
- the app's startup would otherwise load the real embedding model in every module;
  tests install their own encoder (test_kb.py) or load the model where they need it;
- the language model is the deterministic fake, so no test makes a paid call.

Database tests run against a throwaway schema (ASSISTANT_KB_TEST_SCHEMA, default
assistant_kb_test) in this service's database, reset and migrated once per module.
Create it once as a superuser (postgres/init does it on a fresh volume):

    CREATE SCHEMA assistant_kb_test AUTHORIZATION assistant_kb;
"""
from __future__ import annotations

import os

os.environ.setdefault("KB_EMBED_WARMUP", "0")
os.environ["LLM_PROVIDER"] = "fake"
# A container configured for real use has these set; the tests start from the defaults.
for _name in ("ASSISTANT_REWRITE_CHAIN", "ASSISTANT_ANSWER_CHAIN", "ASSISTANT_TRANSLATE_CHAIN", "ASSISTANT_AGENT_CHAIN",
              "ASSISTANT_REWRITE_V2", "ASSISTANT_USE_TWINS", "ASSISTANT_USE_DECOMPOSITION",
              "ASSISTANT_USE_HYDE", "ASSISTANT_NUMBER_CHECK"):
    os.environ.pop(_name, None)

import pytest  # noqa: E402
from alembic import command  # noqa: E402
from alembic.config import Config  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import text  # noqa: E402

from app import config, db  # noqa: E402
from tests.harness import AUTH, ROOT, TEST_SCHEMA, TOKEN  # noqa: E402


def _clear_engine() -> None:
    if db.get_engine.cache_info().currsize:
        db.get_engine().dispose()
    db.get_engine.cache_clear()


def _reset_schema(engine) -> None:
    if TEST_SCHEMA in {"assistant_kb", "public", os.getenv("DATABASE_SCHEMA", "assistant_kb")}:
        pytest.fail(f"refusing to reset '{TEST_SCHEMA}': it is not a test schema", pytrace=False)
    with engine.begin() as conn:
        owned = conn.scalar(text("SELECT pg_get_userbyid(nspowner) = current_user "
                                 "FROM pg_namespace WHERE nspname = :s"), {"s": TEST_SCHEMA})
        if owned is None:
            pytest.fail(f"schema '{TEST_SCHEMA}' does not exist - create it once as a superuser: "
                        f"CREATE SCHEMA {TEST_SCHEMA} AUTHORIZATION assistant_kb;", pytrace=False)
        if not owned:
            pytest.fail(f"schema '{TEST_SCHEMA}' is not owned by the service role", pytrace=False)
        for (name,) in conn.execute(text("SELECT tablename FROM pg_tables WHERE schemaname = :s"),
                                    {"s": TEST_SCHEMA}).all():
            conn.execute(text(f'DROP TABLE IF EXISTS "{TEST_SCHEMA}"."{name}" CASCADE'))


@pytest.fixture(scope="module")
def kb():
    """Engine bound to a freshly migrated test schema."""
    with pytest.MonkeyPatch.context() as mp:
        mp.setattr(config, "DATABASE_SCHEMA", TEST_SCHEMA)
        mp.setattr(config, "SERVICE_TOKEN", TOKEN)
        _clear_engine()
        try:
            engine = db.get_engine()
            _reset_schema(engine)
            alembic_cfg = Config()
            alembic_cfg.set_main_option("script_location", str(ROOT / "alembic"))
            command.upgrade(alembic_cfg, "head")
            yield engine
        finally:
            _clear_engine()
    _clear_engine()


@pytest.fixture(scope="module")
def client(kb):
    from app.main import app
    with TestClient(app, headers=AUTH) as c:
        yield c


@pytest.fixture()
def bare_client(monkeypatch):
    """No database and no token header: for auth and pure endpoints."""
    monkeypatch.setattr(config, "SERVICE_TOKEN", TOKEN)
    from app.main import app
    with TestClient(app) as c:
        yield c
