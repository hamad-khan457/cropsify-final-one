"""knowledge base schema: crops, zones, districts, calendar, audit log

Revision ID: 0001
Revises:
Create Date: 2026-09-13
"""
from __future__ import annotations

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision = "0001"
down_revision = None
branch_labels = None
depends_on = None

# Frozen copies of the check expressions in app/tables.py as of this revision.
STAGES = ("initial", "development", "mid_season", "late_season")
MONTH_COLUMNS = ("sowing_start_month", "sowing_end_month", "growth_start_month",
                 "growth_end_month", "harvest_start_month", "harvest_end_month")
FORTNIGHT_COLUMNS = ("sowing_start_fortnight", "sowing_end_fortnight",
                     "harvest_start_fortnight", "harvest_end_fortnight")


def _ordered_range(obj: str) -> str:
    return (f"({obj}->>'min')::int <= ({obj}->>'typical')::int "
            f"AND ({obj}->>'typical')::int <= ({obj}->>'max')::int")


STAGE_SUM_CHECK = ("(" + " + ".join(f"(stage_days->'{s}'->>'typical')::int" for s in STAGES)
                   + " = (total_growing_period_days->>'typical')::int) IS TRUE")
STAGE_RANGES_CHECK = ("(" + " AND ".join(_ordered_range(f"stage_days->'{s}'") for s in STAGES)
                      + ") IS TRUE")
TOTAL_RANGE_CHECK = f"({_ordered_range('total_growing_period_days')}) IS TRUE"
SOIL_PH_CHECK = ("((soil_ph->>'min')::numeric BETWEEN 0 AND 14 "
                 "AND (soil_ph->>'max')::numeric BETWEEN 0 AND 14) IS TRUE")
ZONE_LAYER_CHECK = "zone_layer IN ('national', 'punjab')"

TEXT_ARRAY = postgresql.ARRAY(sa.Text())
EMPTY_ARRAY = sa.text("'{}'")


def upgrade() -> None:
    op.create_table(
        "dataset_meta",
        sa.Column("dataset", sa.Text(), nullable=False),
        sa.Column("meta", sa.JSON(), nullable=False),
        sa.PrimaryKeyConstraint("dataset", name=op.f("pk_dataset_meta")),
    )

    op.create_table(
        "crops",
        sa.Column("id", sa.Text(), nullable=False),
        sa.Column("name_en", sa.Text(), nullable=False),
        sa.Column("name_ur", sa.Text(), nullable=True),
        sa.Column("scientific_name", sa.Text(), nullable=True),
        sa.Column("category", sa.Text(), nullable=False),
        sa.Column("season", sa.Text(), nullable=False),
        sa.Column("perennial", sa.Boolean(), server_default=sa.text("false"), nullable=False),
        sa.Column("stage_days", postgresql.JSONB(), nullable=False),
        sa.Column("total_growing_period_days", postgresql.JSONB(), nullable=False),
        sa.Column("kc", postgresql.JSONB(), nullable=False),
        sa.Column("rooting_depth_m", postgresql.JSONB(), nullable=False),
        sa.Column("depletion_fraction_p", sa.Float(), nullable=False),
        sa.Column("water_requirement_mm", postgresql.JSONB(), nullable=False),
        sa.Column("yield_response_factor_ky", sa.Float(), nullable=True),
        sa.Column("temperature_c", postgresql.JSONB(), nullable=False),
        sa.Column("soil_ph", postgresql.JSONB(), nullable=False),
        sa.Column("soil_texture_preferred", TEXT_ARRAY, server_default=EMPTY_ARRAY, nullable=False),
        sa.Column("salinity_threshold_ec_ds_m", sa.Float(), nullable=True),
        sa.Column("notes", sa.Text(), nullable=True),
        sa.Column("sources", TEXT_ARRAY, server_default=EMPTY_ARRAY, nullable=False),
        sa.CheckConstraint(STAGE_SUM_CHECK, name=op.f("ck_crops_stage_days_sum_to_total")),
        sa.CheckConstraint(STAGE_RANGES_CHECK, name=op.f("ck_crops_stage_ranges_ordered")),
        sa.CheckConstraint(TOTAL_RANGE_CHECK, name=op.f("ck_crops_total_range_ordered")),
        sa.CheckConstraint(SOIL_PH_CHECK, name=op.f("ck_crops_soil_ph_range")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_crops")),
    )

    op.create_table(
        "national_zones",
        sa.Column("id", sa.Text(), nullable=False),
        sa.Column("number", sa.Integer(), nullable=False),
        sa.Column("name", sa.Text(), nullable=False),
        sa.Column("provinces", TEXT_ARRAY, nullable=False),
        sa.Column("annual_rainfall_mm", postgresql.JSONB(), nullable=False),
        sa.Column("climate", sa.Text(), nullable=False),
        sa.Column("temperature_c", postgresql.JSONB(), nullable=False),
        sa.Column("dominant_soils", TEXT_ARRAY, nullable=False),
        sa.Column("irrigation", sa.Text(), nullable=False),
        sa.Column("assured_irrigation", sa.Text(), nullable=False),
        sa.Column("constraints", TEXT_ARRAY, nullable=False),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_national_zones")),
        sa.UniqueConstraint("number", name=op.f("uq_national_zones_number")),
    )

    op.create_table(
        "punjab_zones",
        sa.Column("id", sa.Text(), nullable=False),
        sa.Column("number", sa.Integer(), nullable=False),
        sa.Column("roman", sa.Text(), nullable=False),
        sa.Column("name", sa.Text(), nullable=False),
        sa.Column("parent_national_zone", sa.Text(), nullable=False),
        sa.Column("district_assignment", sa.Text(), nullable=False),
        sa.Column("annual_rainfall_mm", postgresql.JSONB(), nullable=False),
        sa.Column("rainfall_reported_as_published", sa.Boolean(), nullable=False),
        sa.Column("temperature_c", postgresql.JSONB(), nullable=False),
        sa.Column("soil_texture", postgresql.JSONB(), nullable=False),
        sa.Column("dominant_soil", sa.Text(), nullable=False),
        sa.Column("electrical_conductivity_ds_m", postgresql.JSONB(none_as_null=True), nullable=True),
        sa.ForeignKeyConstraint(["parent_national_zone"], ["national_zones.id"],
                                name=op.f("fk_punjab_zones_parent_national_zone_national_zones")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_punjab_zones")),
        sa.UniqueConstraint("number", name=op.f("uq_punjab_zones_number")),
    )

    op.create_table(
        "districts",
        sa.Column("name", sa.Text(), nullable=False),
        sa.Column("province", sa.Text(), nullable=False),
        sa.Column("lat", sa.Float(), nullable=False),
        sa.Column("lon", sa.Float(), nullable=False),
        sa.PrimaryKeyConstraint("name", name=op.f("pk_districts")),
    )

    op.create_table(
        "zone_districts",
        sa.Column("zone_id", sa.Text(), nullable=False),
        sa.Column("zone_layer", sa.Text(), nullable=False),
        sa.Column("district_name", sa.Text(), nullable=False),
        sa.Column("position", sa.Integer(), nullable=False),
        sa.CheckConstraint(ZONE_LAYER_CHECK, name=op.f("ck_zone_districts_zone_layer")),
        sa.ForeignKeyConstraint(["district_name"], ["districts.name"],
                                name=op.f("fk_zone_districts_district_name_districts")),
        sa.PrimaryKeyConstraint("zone_layer", "zone_id", "district_name",
                                name=op.f("pk_zone_districts")),
    )

    op.create_table(
        "zone_crops",
        sa.Column("zone_id", sa.Text(), nullable=False),
        sa.Column("zone_layer", sa.Text(), nullable=False),
        sa.Column("crop_id", sa.Text(), nullable=False),
        sa.Column("is_dominant", sa.Boolean(), server_default=sa.text("false"), nullable=False),
        sa.Column("position", sa.Integer(), nullable=False),
        sa.Column("dominant_position", sa.Integer(), nullable=True),
        sa.CheckConstraint(ZONE_LAYER_CHECK, name=op.f("ck_zone_crops_zone_layer")),
        sa.CheckConstraint("is_dominant = (dominant_position IS NOT NULL)",
                           name=op.f("ck_zone_crops_dominant_position_set")),
        sa.ForeignKeyConstraint(["crop_id"], ["crops.id"], name=op.f("fk_zone_crops_crop_id_crops")),
        sa.PrimaryKeyConstraint("zone_layer", "zone_id", "crop_id", name=op.f("pk_zone_crops")),
    )

    op.create_table(
        "crop_calendar",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("crop_id", sa.Text(), nullable=False),
        sa.Column("province", sa.Text(), nullable=False),
        sa.Column("season", sa.Text(), nullable=False),
        sa.Column("variant", sa.Text(), nullable=True),
        sa.Column("sowing_start_month", sa.Integer(), nullable=False),
        sa.Column("sowing_start_fortnight", sa.Integer(), nullable=False),
        sa.Column("sowing_end_month", sa.Integer(), nullable=False),
        sa.Column("sowing_end_fortnight", sa.Integer(), nullable=False),
        sa.Column("growth_start_month", sa.Integer(), nullable=False),
        sa.Column("growth_end_month", sa.Integer(), nullable=False),
        sa.Column("harvest_start_month", sa.Integer(), nullable=False),
        sa.Column("harvest_start_fortnight", sa.Integer(), nullable=False),
        sa.Column("harvest_end_month", sa.Integer(), nullable=False),
        sa.Column("harvest_end_fortnight", sa.Integer(), nullable=False),
        sa.Column("sowing_label", sa.Text(), nullable=False),
        sa.Column("harvest_label", sa.Text(), nullable=False),
        sa.Column("source", sa.Text(), nullable=False),
        sa.Column("confidence", sa.Text(), nullable=False),
        sa.Column("valid_from", sa.Date(), nullable=False),
        sa.Column("valid_to", sa.Date(), nullable=True),
        *(sa.CheckConstraint(f"{c} BETWEEN 1 AND 12", name=op.f(f"ck_crop_calendar_{c}_range"))
          for c in MONTH_COLUMNS),
        *(sa.CheckConstraint(f"{c} IN (1, 2)", name=op.f(f"ck_crop_calendar_{c}_range"))
          for c in FORTNIGHT_COLUMNS),
        sa.ForeignKeyConstraint(["crop_id"], ["crops.id"], name=op.f("fk_crop_calendar_crop_id_crops")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_crop_calendar")),
    )
    op.create_index("ix_crop_calendar_crop_id", "crop_calendar", ["crop_id"])

    op.create_table(
        "kb_audit",
        sa.Column("id", sa.BigInteger(), sa.Identity(always=True), nullable=False),
        sa.Column("admin_user_id", sa.Text(), nullable=False),
        sa.Column("action", sa.Text(), nullable=False),
        sa.Column("table_name", sa.Text(), nullable=False),
        sa.Column("record_id", sa.Text(), nullable=False),
        sa.Column("before", postgresql.JSONB(none_as_null=True), nullable=True),
        sa.Column("after", postgresql.JSONB(none_as_null=True), nullable=True),
        sa.Column("at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.CheckConstraint("action IN ('create', 'update', 'delete', 'restore')",
                           name=op.f("ck_kb_audit_action")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_kb_audit")),
    )
    op.create_index("ix_kb_audit_table_name_record_id", "kb_audit", ["table_name", "record_id"])

    # NFR-S5: the audit log is append-only for every role that goes through SQL.
    op.execute("""
        CREATE FUNCTION kb_audit_reject_change() RETURNS trigger
        LANGUAGE plpgsql AS $$
        BEGIN
            RAISE EXCEPTION USING MESSAGE = 'kb_audit is append-only; ' || TG_OP || ' rejected';
        END
        $$
    """)
    op.execute("""
        CREATE TRIGGER kb_audit_no_update_delete BEFORE UPDATE OR DELETE ON kb_audit
        FOR EACH ROW EXECUTE FUNCTION kb_audit_reject_change()
    """)
    op.execute("""
        CREATE TRIGGER kb_audit_no_truncate BEFORE TRUNCATE ON kb_audit
        FOR EACH STATEMENT EXECUTE FUNCTION kb_audit_reject_change()
    """)


def downgrade() -> None:
    for table in ("kb_audit", "crop_calendar", "zone_crops", "zone_districts", "districts",
                  "punjab_zones", "national_zones", "crops", "dataset_meta"):
        op.drop_table(table)
    op.execute("DROP FUNCTION kb_audit_reject_change()")
