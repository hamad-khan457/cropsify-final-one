"""stage-1 fixes: PB-XIV zone data and crop rotation rules

1. PB-XIV "High rainfall" had parent AEZ-VI (Wet Mountains) - a national zone it
   shares no district with - and claimed Rawalpindi and Attock, which PB-XIII
   (Groundnut - medium rainfall) also lists. Its 1780 mm figure describes the
   Murree tract, so PB-XIV becomes Murree + Islamabad under AEZ-V (Barani Lands);
   Rawalpindi and Attock stay in PB-XIII. Applied only while the rows still hold
   the original values, so an admin's own reassignment is never overwritten, and
   each change is recorded in kb_audit as admin 'migration:0006'.

2. rotation_rules (previous crop -> next crop: blocked / discouraged / beneficial).
   An already-seeded knowledge base gets the starter set from data/rotation_rules.json
   here; a fresh database gets it from scripts/seed_from_json.py.

Revision ID: 0006
Revises: 0005
Create Date: 2026-09-14
"""
from __future__ import annotations

import json
from pathlib import Path

from alembic import op
import sqlalchemy as sa

revision = "0006"
down_revision = "0005"
branch_labels = None
depends_on = None

MIGRATION_ADMIN = "migration:0006"
RULES_FILE = Path(__file__).resolve().parents[2] / "data" / "rotation_rules.json"

PB_XIV = "PB-XIV"
OLD_PARENT, NEW_PARENT = "AEZ-VI", "AEZ-V"
OLD_DISTRICTS = ["Rawalpindi", "Attock", "Islamabad"]
NEW_DISTRICTS = ["Murree", "Islamabad"]


def _audit(conn, table: str, record_id: str, before: dict, after: dict) -> None:
    conn.execute(sa.text(
        "INSERT INTO kb_audit (admin_user_id, action, table_name, record_id, before, after) "
        "VALUES (:admin, 'update', :table, :record, CAST(:before AS jsonb), CAST(:after AS jsonb))"),
        {"admin": MIGRATION_ADMIN, "table": table, "record": record_id,
         "before": json.dumps(before), "after": json.dumps(after)})


def _pb_xiv_districts(conn) -> list[str]:
    return list(conn.execute(sa.text(
        "SELECT district_name FROM zone_districts WHERE zone_layer = 'punjab' AND zone_id = :z "
        "ORDER BY position"), {"z": PB_XIV}).scalars())


def _set_pb_xiv(conn, *, parent_from: str, parent_to: str,
                districts_from: list[str], districts_to: list[str]) -> None:
    parent = conn.scalar(sa.text("SELECT parent_national_zone FROM punjab_zones WHERE id = :z"),
                        {"z": PB_XIV})
    if parent == parent_from:
        conn.execute(sa.text("UPDATE punjab_zones SET parent_national_zone = :p WHERE id = :z"),
                     {"p": parent_to, "z": PB_XIV})
        _audit(conn, "punjab_zones", PB_XIV, {"parent_national_zone": parent_from},
               {"parent_national_zone": parent_to})

    current = _pb_xiv_districts(conn)
    known = set(conn.execute(sa.text("SELECT name FROM districts WHERE name = ANY(:names)"),
                             {"names": districts_to}).scalars())
    if sorted(current) == sorted(districts_from) and known == set(districts_to):
        conn.execute(sa.text("DELETE FROM zone_districts WHERE zone_layer = 'punjab' AND zone_id = :z"),
                     {"z": PB_XIV})
        for position, name in enumerate(districts_to):
            conn.execute(sa.text(
                "INSERT INTO zone_districts (zone_id, zone_layer, district_name, position) "
                "VALUES (:z, 'punjab', :d, :p)"), {"z": PB_XIV, "d": name, "p": position})
        _audit(conn, "zone_districts", f"punjab:{PB_XIV}", {"districts": current},
               {"districts": districts_to})


def upgrade() -> None:
    op.create_table(
        "rotation_rules",
        sa.Column("id", sa.Integer(), sa.Identity(always=True), nullable=False),
        sa.Column("previous_crop_id", sa.Text(), nullable=False),
        sa.Column("next_crop_id", sa.Text(), nullable=False),
        sa.Column("verdict", sa.Text(), nullable=False),
        sa.Column("reason", sa.Text(), nullable=False),
        sa.Column("source", sa.Text(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.CheckConstraint("verdict IN ('blocked', 'discouraged', 'beneficial')",
                           name=op.f("ck_rotation_rules_verdict")),
        sa.ForeignKeyConstraint(["previous_crop_id"], ["crops.id"],
                                name=op.f("fk_rotation_rules_previous_crop_id_crops")),
        sa.ForeignKeyConstraint(["next_crop_id"], ["crops.id"],
                                name=op.f("fk_rotation_rules_next_crop_id_crops")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_rotation_rules")),
        sa.UniqueConstraint("previous_crop_id", "next_crop_id",
                            name=op.f("uq_rotation_rules_previous_crop_id_next_crop_id")),
    )

    conn = op.get_bind()
    if not conn.scalar(sa.text("SELECT count(*) FROM crops")):
        return   # empty knowledge base: the seed script loads the corrected files

    _set_pb_xiv(conn, parent_from=OLD_PARENT, parent_to=NEW_PARENT,
                districts_from=OLD_DISTRICTS, districts_to=NEW_DISTRICTS)

    known = set(conn.execute(sa.text("SELECT id FROM crops")).scalars())
    rules = [r for r in json.loads(RULES_FILE.read_text(encoding="utf-8"))["rules"]
             if r["previous_crop_id"] in known and r["next_crop_id"] in known]
    if rules:
        conn.execute(sa.text(
            "INSERT INTO rotation_rules (previous_crop_id, next_crop_id, verdict, reason, source) "
            "VALUES (:previous_crop_id, :next_crop_id, :verdict, :reason, :source)"), rules)


def downgrade() -> None:
    conn = op.get_bind()
    if conn.scalar(sa.text("SELECT count(*) FROM crops")):
        _set_pb_xiv(conn, parent_from=NEW_PARENT, parent_to=OLD_PARENT,
                    districts_from=NEW_DISTRICTS, districts_to=OLD_DISTRICTS)
    op.drop_table("rotation_rules")
