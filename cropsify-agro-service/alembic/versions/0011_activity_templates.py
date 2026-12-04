"""activity_templates: crop-specific season steps for the seasonal plan

The Node plan generator used one generic schedule for every crop - the same
fertiliser, irrigation, weeding and scouting pattern stretched to the crop's
stage lengths. A template is the crop's own sequence from provincial
production-technology guidance (what, when, how much, and the source), which the
generator follows instead; a crop without one keeps the generic schedule.

An already-seeded knowledge base gets data/activity_templates.json here; a fresh
database gets it from scripts/seed_from_json.py, as 0006 did for rotation rules.

Revision ID: 0011
Revises: 0010
Create Date: 2026-12-04
"""
from __future__ import annotations

import json
from pathlib import Path

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision = "0011"
down_revision = "0010"
branch_labels = None
depends_on = None

TEMPLATES_FILE = Path(__file__).resolve().parents[2] / "data" / "activity_templates.json"


def upgrade() -> None:
    op.create_table(
        "activity_templates",
        sa.Column("id", sa.Text(), nullable=False),
        sa.Column("crop_id", sa.Text(), nullable=False),
        sa.Column("province", sa.Text(), nullable=False),
        sa.Column("water_regime", sa.Text(), nullable=False),
        sa.Column("title", sa.Text(), nullable=False),
        sa.Column("reference_season_days", sa.Integer(), nullable=False),
        sa.Column("source", sa.Text(), nullable=False),
        sa.Column("confidence", sa.Text(), nullable=False),
        sa.Column("activities", postgresql.JSONB(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.CheckConstraint("water_regime IN ('irrigated', 'rainfed')",
                           name=op.f("ck_activity_templates_water_regime")),
        sa.CheckConstraint("confidence IN ('high', 'medium', 'low')",
                           name=op.f("ck_activity_templates_confidence")),
        sa.CheckConstraint("reference_season_days > 0",
                           name=op.f("ck_activity_templates_reference_season_days")),
        sa.CheckConstraint("jsonb_typeof(activities) = 'array' AND jsonb_array_length(activities) > 0",
                           name=op.f("ck_activity_templates_activities_nonempty")),
        sa.ForeignKeyConstraint(["crop_id"], ["crops.id"],
                                name=op.f("fk_activity_templates_crop_id_crops")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_activity_templates")),
        sa.UniqueConstraint("crop_id", "province", "water_regime",
                            name=op.f("uq_activity_templates_crop_id_province_water_regime")),
    )

    conn = op.get_bind()
    if not conn.scalar(sa.text("SELECT count(*) FROM crops")):
        return   # empty knowledge base: the seed script loads the file

    known = set(conn.execute(sa.text("SELECT id FROM crops")).scalars())
    templates = [tpl for tpl in json.loads(TEMPLATES_FILE.read_text(encoding="utf-8"))["templates"]
                 if tpl["crop_id"] in known]
    for tpl in templates:
        conn.execute(sa.text(
            "INSERT INTO activity_templates (id, crop_id, province, water_regime, title, "
            "reference_season_days, source, confidence, activities) "
            "VALUES (:id, :crop_id, :province, :water_regime, :title, :reference_season_days, "
            ":source, :confidence, CAST(:activities AS jsonb))"),
            {**{k: tpl[k] for k in ("id", "crop_id", "province", "water_regime", "title",
                                    "reference_season_days", "source", "confidence")},
             "activities": json.dumps(tpl["activities"])})


def downgrade() -> None:
    op.drop_table("activity_templates")
