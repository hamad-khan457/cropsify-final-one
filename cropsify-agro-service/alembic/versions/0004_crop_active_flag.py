"""crops.active: retire a crop without deleting it

A retired crop drops out of current reads (/crops, /filter and everything built
on the loaded Store) but its row, calendar history and version history stay, so
older plans and as_of reads still resolve it.

Revision ID: 0004
Revises: 0003
Create Date: 2026-09-13
"""
from __future__ import annotations

from alembic import op
import sqlalchemy as sa

revision = "0004"
down_revision = "0003"
branch_labels = None
depends_on = None

# Frozen copies of the crops columns before and after this revision.
CROP_COLUMNS_0003 = ("id", "name_en", "name_ur", "scientific_name", "category", "season",
                     "perennial", "stage_days", "total_growing_period_days", "kc",
                     "rooting_depth_m", "depletion_fraction_p", "water_requirement_mm",
                     "yield_response_factor_ky", "temperature_c", "soil_ph",
                     "soil_texture_preferred", "salinity_threshold_ec_ds_m", "notes", "sources")
CROP_COLUMNS_0004 = CROP_COLUMNS_0003 + ("active",)


def history_function(columns: tuple[str, ...]) -> str:
    column_list = ", ".join(columns)
    old_values = ", ".join(f"OLD.{c}" for c in columns)
    return f"""
        CREATE OR REPLACE FUNCTION crops_record_history() RETURNS trigger
        LANGUAGE plpgsql AS $$
        DECLARE
            version_start timestamptz;
        BEGIN
            IF TG_OP = 'UPDATE' AND NEW IS NOT DISTINCT FROM OLD THEN
                RETURN NULL;
            END IF;
            -- The outgoing version became current when the version before it was
            -- closed, or at the seed baseline if the crop never changed before.
            -- clock_timestamp(), not now(): see migration 0003.
            SELECT max(valid_to) INTO version_start FROM crops_history WHERE id = OLD.id;
            INSERT INTO crops_history ({column_list}, valid_from, valid_to, operation)
            VALUES ({old_values}, coalesce(version_start, TIMESTAMPTZ '2000-01-01 00:00:00+00'),
                    clock_timestamp(), TG_OP);
            RETURN NULL;
        END
        $$
    """


def upgrade() -> None:
    op.add_column("crops", sa.Column("active", sa.Boolean(), server_default=sa.text("true"),
                                     nullable=False))
    # Every existing history row was an active version; the trigger fills it from here on.
    op.add_column("crops_history", sa.Column("active", sa.Boolean(), server_default=sa.text("true"),
                                             nullable=False))
    op.alter_column("crops_history", "active", server_default=None)
    op.execute(history_function(CROP_COLUMNS_0004))


def downgrade() -> None:
    op.execute(history_function(CROP_COLUMNS_0003))
    op.drop_column("crops_history", "active")
    op.drop_column("crops", "active")
