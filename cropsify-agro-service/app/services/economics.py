"""Reads the recommendation pipeline needs on every request: the active yield model
and the market price in force for each crop.

Neither is cached. Both are single indexed queries, and reading them per request
means an admin's retrain, model switch or price edit is live immediately - unlike
the knowledge base, which is served from the TTL-cached Store.
"""
from __future__ import annotations

from collections.abc import Sequence
from datetime import date

from sqlalchemy import or_, select
from sqlalchemy.engine import Connection

from app import tables as t


def active_model(conn: Connection) -> dict | None:
    row = conn.execute(select(t.yield_models).where(t.yield_models.c.is_active)).mappings().one_or_none()
    return dict(row) if row else None


def current_prices(conn: Connection, crop_ids: Sequence[str], province: str | None,
                   on: date, exclude_source: str | None = None) -> dict[str, dict]:
    """crop_id -> the price row in force on `on`.

    A price for the parcel's province beats the national price (province NULL);
    within either, the latest effective_from on or before `on` wins. Rows whose
    source is `exclude_source` are ignored - the AMIS importer reads the input cost
    an admin entered, not the copy of it the importer itself wrote.
    """
    if not crop_ids:
        return {}
    mp = t.market_prices
    scope = (or_(mp.c.province.is_(None), mp.c.province == province) if province
             else mp.c.province.is_(None))
    conditions = [mp.c.crop_id.in_(list(crop_ids)), mp.c.effective_from <= on, scope]
    if exclude_source is not None:
        conditions.append(mp.c.source != exclude_source)
    rows = conn.execute(select(mp).where(*conditions)
                        .order_by(mp.c.effective_from.desc(), mp.c.id.desc())).mappings().all()
    best: dict[str, dict] = {}
    for r in rows:   # newest first
        current = best.get(r["crop_id"])
        if current is None or (current["province"] is None and r["province"] is not None):
            best[r["crop_id"]] = dict(r)
    return best
