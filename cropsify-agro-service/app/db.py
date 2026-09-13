"""SQLAlchemy engine and session factory for the agro knowledge base."""
from __future__ import annotations

import re
from functools import lru_cache

from sqlalchemy import create_engine
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session, sessionmaker

from app import config

_PLAIN_IDENTIFIER = re.compile(r"^[a-z_][a-z0-9_]*$")


def database_url() -> str:
    url = config.DATABASE_URL
    if not url:
        raise RuntimeError(
            "DATABASE_URL is not set - point it at the agro knowledge-base PostgreSQL database")
    # Docker-style URLs carry no driver name; this service talks psycopg 3.
    for prefix in ("postgres://", "postgresql://"):
        if url.startswith(prefix):
            return "postgresql+psycopg://" + url[len(prefix):]
    return url


def database_schema() -> str:
    schema = config.DATABASE_SCHEMA
    if not _PLAIN_IDENTIFIER.match(schema):
        raise RuntimeError(f"DATABASE_SCHEMA {schema!r} must be a plain lower-case identifier")
    return schema


def connect_args() -> dict[str, str]:
    # The knowledge base shares the platform's PostgreSQL instance. Pinning
    # search_path to its own schema keeps every unqualified table name - and
    # Alembic's version table - inside that schema, away from the backend's.
    return {"options": f"-c search_path={database_schema()}"}


@lru_cache(maxsize=1)
def get_engine() -> Engine:
    return create_engine(database_url(), pool_pre_ping=True, connect_args=connect_args())


@lru_cache(maxsize=1)
def get_session_factory() -> sessionmaker[Session]:
    return sessionmaker(bind=get_engine(), expire_on_commit=False)
