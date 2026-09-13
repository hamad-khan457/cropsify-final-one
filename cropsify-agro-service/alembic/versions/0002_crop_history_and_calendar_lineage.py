"""crop version history and calendar entry lineage

Revision ID: 0002
Revises: 0001
Create Date: 2026-09-13
"""
from __future__ import annotations

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision = "0002"
down_revision = "0001"
branch_labels = None
depends_on = None

# Frozen copy of the crops columns as of this revision (name, type, nullable).
CROP_COLUMNS = (
    ("id", sa.Text(), False),
    ("name_en", sa.Text(), False),
    ("name_ur", sa.Text(), True),
    ("scientific_name", sa.Text(), True),
    ("category", sa.Text(), False),
    ("season", sa.Text(), False),
    ("perennial", sa.Boolean(), False),
    ("stage_days", postgresql.JSONB(), False),
    ("total_growing_period_days", postgresql.JSONB(), False),
    ("kc", postgresql.JSONB(), False),
    ("rooting_depth_m", postgresql.JSONB(), False),
    ("depletion_fraction_p", sa.Float(), False),
    ("water_requirement_mm", postgresql.JSONB(), False),
    ("yield_response_factor_ky", sa.Float(), True),
    ("temperature_c", postgresql.JSONB(), False),
    ("soil_ph", postgresql.JSONB(), False),
    ("soil_texture_preferred", postgresql.ARRAY(sa.Text()), False),
    ("salinity_threshold_ec_ds_m", sa.Float(), True),
    ("notes", sa.Text(), True),
    ("sources", postgresql.ARRAY(sa.Text()), False),
)
CROP_COLUMN_NAMES = ", ".join(name for name, _, _ in CROP_COLUMNS)
OLD_CROP_VALUES = ", ".join(f"OLD.{name}" for name, _, _ in CROP_COLUMNS)

# Seeded data is the baseline version (scripts/seed_from_json.py SEED_VALID_FROM).
SEED_VALID_FROM = "2000-01-01"

REJECT_CHANGE_V1 = """
    CREATE OR REPLACE FUNCTION kb_audit_reject_change() RETURNS trigger
    LANGUAGE plpgsql AS $$
    BEGIN
        RAISE EXCEPTION USING MESSAGE = 'kb_audit is append-only; ' || TG_OP || ' rejected';
    END
    $$
"""
# Now shared by kb_audit and crops_history, so the message names the table.
REJECT_CHANGE_V2 = """
    CREATE OR REPLACE FUNCTION kb_audit_reject_change() RETURNS trigger
    LANGUAGE plpgsql AS $$
    BEGIN
        RAISE EXCEPTION USING MESSAGE = TG_TABLE_NAME || ' is append-only; ' || TG_OP || ' rejected';
    END
    $$
"""


def upgrade() -> None:
    # --- crops: previous versions, written by a trigger ------------------------
    op.create_table(
        "crops_history",
        sa.Column("history_id", sa.BigInteger(), sa.Identity(always=True), nullable=False),
        *(sa.Column(name, type_, nullable=nullable) for name, type_, nullable in CROP_COLUMNS),
        sa.Column("valid_from", sa.Date(), nullable=False),
        sa.Column("valid_to", sa.Date(), nullable=False),
        sa.Column("operation", sa.Text(), nullable=False),
        sa.Column("recorded_at", sa.DateTime(timezone=True), server_default=sa.func.now(),
                  nullable=False),
        sa.CheckConstraint("operation IN ('UPDATE', 'DELETE')",
                           name=op.f("ck_crops_history_operation")),
        sa.PrimaryKeyConstraint("history_id", name=op.f("pk_crops_history")),
    )
    op.create_index("ix_crops_history_id_valid_to", "crops_history", ["id", "valid_to"])

    op.execute(f"""
        CREATE FUNCTION crops_record_history() RETURNS trigger
        LANGUAGE plpgsql AS $$
        DECLARE
            version_start date;
        BEGIN
            IF TG_OP = 'UPDATE' AND NEW IS NOT DISTINCT FROM OLD THEN
                RETURN NULL;
            END IF;
            -- The outgoing version became current when the version before it was
            -- closed, or at the seed baseline if the crop never changed before.
            SELECT max(valid_to) INTO version_start FROM crops_history WHERE id = OLD.id;
            INSERT INTO crops_history ({CROP_COLUMN_NAMES}, valid_from, valid_to, operation)
            VALUES ({OLD_CROP_VALUES}, coalesce(version_start, DATE '{SEED_VALID_FROM}'),
                    current_date, TG_OP);
            RETURN NULL;
        END
        $$
    """)
    op.execute("""
        CREATE TRIGGER crops_history_on_change AFTER UPDATE OR DELETE ON crops
        FOR EACH ROW EXECUTE FUNCTION crops_record_history()
    """)

    op.execute(REJECT_CHANGE_V2)
    op.execute("""
        CREATE TRIGGER crops_history_no_update_delete BEFORE UPDATE OR DELETE ON crops_history
        FOR EACH ROW EXECUTE FUNCTION kb_audit_reject_change()
    """)
    op.execute("""
        CREATE TRIGGER crops_history_no_truncate BEFORE TRUNCATE ON crops_history
        FOR EACH STATEMENT EXECUTE FUNCTION kb_audit_reject_change()
    """)

    # --- crop_calendar: every version of one entry shares a lineage ------------
    op.add_column("crop_calendar", sa.Column("lineage_id", sa.Integer(), nullable=True))
    op.execute("UPDATE crop_calendar SET lineage_id = id")
    op.alter_column("crop_calendar", "lineage_id", nullable=False)
    op.create_foreign_key(op.f("fk_crop_calendar_lineage_id_crop_calendar"),
                          "crop_calendar", "crop_calendar", ["lineage_id"], ["id"])
    op.create_index("uq_crop_calendar_current_lineage", "crop_calendar", ["lineage_id"],
                    unique=True, postgresql_where=sa.text("valid_to IS NULL"))
    # A new entry starts its own lineage; a new version passes its lineage explicitly.
    op.execute("""
        CREATE FUNCTION crop_calendar_default_lineage() RETURNS trigger
        LANGUAGE plpgsql AS $$
        BEGIN
            NEW.lineage_id := coalesce(NEW.lineage_id, NEW.id);
            RETURN NEW;
        END
        $$
    """)
    op.execute("""
        CREATE TRIGGER crop_calendar_lineage BEFORE INSERT ON crop_calendar
        FOR EACH ROW EXECUTE FUNCTION crop_calendar_default_lineage()
    """)


def downgrade() -> None:
    op.execute("DROP TRIGGER crop_calendar_lineage ON crop_calendar")
    op.execute("DROP FUNCTION crop_calendar_default_lineage()")
    op.drop_index("uq_crop_calendar_current_lineage", table_name="crop_calendar")
    op.drop_constraint(op.f("fk_crop_calendar_lineage_id_crop_calendar"), "crop_calendar",
                       type_="foreignkey")
    op.drop_column("crop_calendar", "lineage_id")

    op.execute("DROP TRIGGER crops_history_on_change ON crops")
    op.execute("DROP FUNCTION crops_record_history()")
    op.drop_table("crops_history")
    op.execute(REJECT_CHANGE_V1)
