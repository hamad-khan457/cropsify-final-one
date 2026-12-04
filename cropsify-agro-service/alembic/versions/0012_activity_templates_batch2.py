"""activity_templates: second batch of crop guides (Punjab, Sindh, KP)

0011 created the table with the Punjab wheat guide. This adds the guides
researched in December 2026 - 11 Punjab, 2 Sindh and 2 Khyber Pakhtunkhwa - to a
knowledge base that is already seeded; a fresh database gets them from
scripts/seed_from_json.py with the rest of data/activity_templates.json.

Only the ids listed here are added, and a row already present (same id, or the
same crop, province and water regime) is left alone, so an admin's edit is never
overwritten and the migration is safe to replay.

Revision ID: 0012
Revises: 0011
Create Date: 2026-12-04
"""
from __future__ import annotations

import json
from pathlib import Path

from alembic import op
import sqlalchemy as sa

revision = "0012"
down_revision = "0011"
branch_labels = None
depends_on = None

TEMPLATES_FILE = Path(__file__).resolve().parents[2] / "data" / "activity_templates.json"

BATCH = (
    "berseem-punjab-irrigated", "chickpea-punjab-irrigated", "cotton-punjab-irrigated",
    "lentil-punjab-irrigated", "maize-punjab-irrigated", "mungbean-punjab-irrigated",
    "mustard_rapeseed-punjab-irrigated", "potato-punjab-irrigated",
    "rice_basmati-punjab-irrigated", "sugarcane-punjab-irrigated", "sunflower-punjab-irrigated",
    "rice_coarse-sindh-irrigated", "sugarcane-sindh-irrigated",
    "maize-khyber-pakhtunkhwa-irrigated", "sugarcane-khyber-pakhtunkhwa-irrigated",
)

COLUMNS = ("id", "crop_id", "province", "water_regime", "title",
           "reference_season_days", "source", "confidence")


def upgrade() -> None:
    conn = op.get_bind()
    if not conn.scalar(sa.text("SELECT count(*) FROM crops")):
        return   # empty knowledge base: the seed script loads the file

    known = set(conn.execute(sa.text("SELECT id FROM crops")).scalars())
    templates = [tpl for tpl in json.loads(TEMPLATES_FILE.read_text(encoding="utf-8"))["templates"]
                 if tpl["id"] in BATCH and tpl["crop_id"] in known]
    for tpl in templates:
        conn.execute(sa.text(
            "INSERT INTO activity_templates (id, crop_id, province, water_regime, title, "
            "reference_season_days, source, confidence, activities) "
            "VALUES (:id, :crop_id, :province, :water_regime, :title, :reference_season_days, "
            ":source, :confidence, CAST(:activities AS jsonb)) "
            "ON CONFLICT DO NOTHING"),
            {**{k: tpl[k] for k in COLUMNS}, "activities": json.dumps(tpl["activities"])})


def downgrade() -> None:
    op.execute(sa.text("DELETE FROM activity_templates WHERE id = ANY(:ids)")
               .bindparams(ids=list(BATCH)))
