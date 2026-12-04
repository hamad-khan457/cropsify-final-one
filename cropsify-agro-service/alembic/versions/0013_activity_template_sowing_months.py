"""activity_templates.sowing_months: which season a guide was written for

A crop such as maize, potato or sunflower is sown twice a year, but each guide
covers one season: its dates and advice (frost irrigation in December, spring
sowing in January) are wrong for the other. The lookup now passes over a guide
whose sowing months miss the plan's sowing window, and the plan keeps its
generic schedule instead.

The column is filled from data/activity_templates.json for rows that have no
months yet, so an admin's value is never overwritten and a replay changes nothing.

Revision ID: 0013
Revises: 0012
Create Date: 2026-12-04
"""
from __future__ import annotations

import json
from pathlib import Path

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision = "0013"
down_revision = "0012"
branch_labels = None
depends_on = None

TEMPLATES_FILE = Path(__file__).resolve().parents[2] / "data" / "activity_templates.json"


def upgrade() -> None:
    op.add_column("activity_templates",
                  sa.Column("sowing_months", postgresql.ARRAY(sa.Integer()), nullable=True))
    op.create_check_constraint(
        op.f("ck_activity_templates_sowing_months"), "activity_templates",
        "sowing_months IS NULL OR (cardinality(sowing_months) > 0 "
        "AND sowing_months <@ ARRAY[1,2,3,4,5,6,7,8,9,10,11,12])")

    conn = op.get_bind()
    for tpl in json.loads(TEMPLATES_FILE.read_text(encoding="utf-8"))["templates"]:
        if tpl.get("sowing_months"):
            conn.execute(sa.text(
                "UPDATE activity_templates SET sowing_months = :months "
                "WHERE id = :id AND sowing_months IS NULL"),
                {"id": tpl["id"], "months": tpl["sowing_months"]})


def downgrade() -> None:
    op.drop_constraint(op.f("ck_activity_templates_sowing_months"), "activity_templates")
    op.drop_column("activity_templates", "sowing_months")
