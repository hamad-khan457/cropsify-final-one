"""version timestamps: valid_from / valid_to become timestamptz

Two edits on the same day now produce two distinguishable versions instead of a
zero-length one. Existing dates become midnight UTC of that day.

Revision ID: 0003
Revises: 0002
Create Date: 2026-09-13
"""
from __future__ import annotations

from alembic import op
import sqlalchemy as sa

revision = "0003"
down_revision = "0002"
branch_labels = None
depends_on = None

VERSIONED_TABLES = ("crop_calendar", "crops_history")

# Frozen copy of the crops columns as of this revision.
CROP_COLUMNS = ("id", "name_en", "name_ur", "scientific_name", "category", "season", "perennial",
                "stage_days", "total_growing_period_days", "kc", "rooting_depth_m",
                "depletion_fraction_p", "water_requirement_mm", "yield_response_factor_ky",
                "temperature_c", "soil_ph", "soil_texture_preferred",
                "salinity_threshold_ec_ds_m", "notes", "sources")


def history_function(columns: tuple[str, ...], *, timestamps: bool) -> str:
    column_list = ", ".join(columns)
    old_values = ", ".join(f"OLD.{c}" for c in columns)
    if timestamps:
        # clock_timestamp(), not now(): now() is the transaction start, so an edit
        # that waited on the row lock could otherwise close a version before it opened.
        kind, baseline, closed_at = "timestamptz", "TIMESTAMPTZ '2000-01-01 00:00:00+00'", "clock_timestamp()"
    else:
        kind, baseline, closed_at = "date", "DATE '2000-01-01'", "current_date"
    return f"""
        CREATE OR REPLACE FUNCTION crops_record_history() RETURNS trigger
        LANGUAGE plpgsql AS $$
        DECLARE
            version_start {kind};
        BEGIN
            IF TG_OP = 'UPDATE' AND NEW IS NOT DISTINCT FROM OLD THEN
                RETURN NULL;
            END IF;
            -- The outgoing version became current when the version before it was
            -- closed, or at the seed baseline if the crop never changed before.
            SELECT max(valid_to) INTO version_start FROM crops_history WHERE id = OLD.id;
            INSERT INTO crops_history ({column_list}, valid_from, valid_to, operation)
            VALUES ({old_values}, coalesce(version_start, {baseline}), {closed_at}, TG_OP);
            RETURN NULL;
        END
        $$
    """


def upgrade() -> None:
    for table in VERSIONED_TABLES:
        for column in ("valid_from", "valid_to"):
            op.alter_column(table, column, type_=sa.DateTime(timezone=True),
                            postgresql_using=f"{column}::timestamp AT TIME ZONE 'UTC'")
    op.execute(history_function(CROP_COLUMNS, timestamps=True))


def downgrade() -> None:
    op.execute(history_function(CROP_COLUMNS, timestamps=False))
    for table in VERSIONED_TABLES:
        for column in ("valid_from", "valid_to"):
            op.alter_column(table, column, type_=sa.Date(),
                            postgresql_using=f"({column} AT TIME ZONE 'UTC')::date")
