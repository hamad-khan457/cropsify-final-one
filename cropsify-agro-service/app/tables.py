"""PostgreSQL table definitions for the agro knowledge base (SQLAlchemy Core).

The invariants tests/test_api.py asserts are enforced here as constraints too, so
a bad admin edit is rejected when it is written instead of breaking the service
on its next reload. alembic/versions/ holds the matching migrations.
"""
from __future__ import annotations

from sqlalchemy import (JSON, BigInteger, Boolean, CheckConstraint, Column, Date, DateTime,
                        Float, ForeignKey, Identity, Index, Integer, MetaData,
                        PrimaryKeyConstraint, Table, Text, func, text)
from sqlalchemy.dialects.postgresql import ARRAY, JSONB

metadata = MetaData(naming_convention={
    "pk": "pk_%(table_name)s",
    "fk": "fk_%(table_name)s_%(column_0_N_name)s_%(referred_table_name)s",
    "uq": "uq_%(table_name)s_%(column_0_N_name)s",
    "ck": "ck_%(table_name)s_%(constraint_name)s",
})

STAGES = ("initial", "development", "mid_season", "late_season")
ZONE_LAYERS = ("national", "punjab")
AUDIT_ACTIONS = ("create", "update", "delete", "restore")
MONTH_COLUMNS = ("sowing_start_month", "sowing_end_month", "growth_start_month",
                 "growth_end_month", "harvest_start_month", "harvest_end_month")
FORTNIGHT_COLUMNS = ("sowing_start_fortnight", "sowing_end_fortnight",
                     "harvest_start_fortnight", "harvest_end_fortnight")


def _ordered_range(obj: str) -> str:
    """min <= typical <= max for a {min, typical, max} JSONB object."""
    return (f"({obj}->>'min')::int <= ({obj}->>'typical')::int "
            f"AND ({obj}->>'typical')::int <= ({obj}->>'max')::int")


# `IS TRUE` makes a missing key (NULL) fail the check rather than slip through it.
STAGE_SUM_CHECK = ("(" + " + ".join(f"(stage_days->'{s}'->>'typical')::int" for s in STAGES)
                   + " = (total_growing_period_days->>'typical')::int) IS TRUE")
STAGE_RANGES_CHECK = ("(" + " AND ".join(_ordered_range(f"stage_days->'{s}'") for s in STAGES)
                      + ") IS TRUE")
TOTAL_RANGE_CHECK = f"({_ordered_range('total_growing_period_days')}) IS TRUE"
SOIL_PH_CHECK = ("((soil_ph->>'min')::numeric BETWEEN 0 AND 14 "
                 "AND (soil_ph->>'max')::numeric BETWEEN 0 AND 14) IS TRUE")
ZONE_LAYER_CHECK = "zone_layer IN ('national', 'punjab')"


# Provenance block of each original dataset file, served by /api/v1/sources.
# JSON rather than JSONB: it is returned verbatim, key order included.
dataset_meta = Table(
    "dataset_meta", metadata,
    Column("dataset", Text, primary_key=True),
    Column("meta", JSON, nullable=False),
)

crops = Table(
    "crops", metadata,
    Column("id", Text, primary_key=True),
    Column("name_en", Text, nullable=False),
    Column("name_ur", Text),
    Column("scientific_name", Text),
    Column("category", Text, nullable=False),
    Column("season", Text, nullable=False),
    Column("perennial", Boolean, nullable=False, server_default=text("false")),
    Column("stage_days", JSONB, nullable=False),
    Column("total_growing_period_days", JSONB, nullable=False),
    Column("kc", JSONB, nullable=False),
    Column("rooting_depth_m", JSONB, nullable=False),
    Column("depletion_fraction_p", Float, nullable=False),
    Column("water_requirement_mm", JSONB, nullable=False),
    Column("yield_response_factor_ky", Float),
    Column("temperature_c", JSONB, nullable=False),
    Column("soil_ph", JSONB, nullable=False),
    Column("soil_texture_preferred", ARRAY(Text), nullable=False, server_default=text("'{}'")),
    Column("salinity_threshold_ec_ds_m", Float),
    Column("notes", Text),
    Column("sources", ARRAY(Text), nullable=False, server_default=text("'{}'")),
    CheckConstraint(STAGE_SUM_CHECK, name="stage_days_sum_to_total"),
    CheckConstraint(STAGE_RANGES_CHECK, name="stage_ranges_ordered"),
    CheckConstraint(TOTAL_RANGE_CHECK, name="total_range_ordered"),
    CheckConstraint(SOIL_PH_CHECK, name="soil_ph_range"),
)

# Previous versions of crops, written by a trigger (migration 0002) on UPDATE and
# DELETE. crops.id stays the live row; a version was current on [valid_from, valid_to).
# Append-only, like kb_audit.
crops_history = Table(
    "crops_history", metadata,
    Column("history_id", BigInteger, Identity(always=True), primary_key=True),
    *(Column(c.name, c.type, nullable=c.nullable) for c in crops.columns),
    Column("valid_from", Date, nullable=False),
    Column("valid_to", Date, nullable=False),
    Column("operation", Text, nullable=False),
    Column("recorded_at", DateTime(timezone=True), nullable=False, server_default=func.now()),
    CheckConstraint("operation IN ('UPDATE', 'DELETE')", name="operation"),
    Index("ix_crops_history_id_valid_to", "id", "valid_to"),
)

national_zones = Table(
    "national_zones", metadata,
    Column("id", Text, primary_key=True),
    Column("number", Integer, nullable=False, unique=True),
    Column("name", Text, nullable=False),
    Column("provinces", ARRAY(Text), nullable=False),
    Column("annual_rainfall_mm", JSONB, nullable=False),
    Column("climate", Text, nullable=False),
    Column("temperature_c", JSONB, nullable=False),
    Column("dominant_soils", ARRAY(Text), nullable=False),
    Column("irrigation", Text, nullable=False),
    Column("assured_irrigation", Text, nullable=False),
    Column("constraints", ARRAY(Text), nullable=False),
)

punjab_zones = Table(
    "punjab_zones", metadata,
    Column("id", Text, primary_key=True),
    Column("number", Integer, nullable=False, unique=True),
    Column("roman", Text, nullable=False),
    Column("name", Text, nullable=False),
    Column("parent_national_zone", Text, ForeignKey("national_zones.id"), nullable=False),
    Column("district_assignment", Text, nullable=False),
    Column("annual_rainfall_mm", JSONB, nullable=False),
    Column("rainfall_reported_as_published", Boolean, nullable=False),
    Column("temperature_c", JSONB, nullable=False),
    Column("soil_texture", JSONB, nullable=False),
    Column("dominant_soil", Text, nullable=False),
    Column("electrical_conductivity_ds_m", JSONB(none_as_null=True)),
)

districts = Table(
    "districts", metadata,
    Column("name", Text, primary_key=True),
    Column("province", Text, nullable=False),
    Column("lat", Float, nullable=False),
    Column("lon", Float, nullable=False),
)

# Replaces the `districts` arrays inside the zone files. `position` keeps each
# zone's published list order.
zone_districts = Table(
    "zone_districts", metadata,
    Column("zone_id", Text, nullable=False),
    Column("zone_layer", Text, nullable=False),
    Column("district_name", Text, ForeignKey("districts.name"), nullable=False),
    Column("position", Integer, nullable=False),
    PrimaryKeyConstraint("zone_layer", "zone_id", "district_name"),
    CheckConstraint(ZONE_LAYER_CHECK, name="zone_layer"),
)

# Replaces both `suitable_crops` and `dominant_crops`: a dominant crop is also
# suitable. `position` / `dominant_position` keep the two published list orders.
zone_crops = Table(
    "zone_crops", metadata,
    Column("zone_id", Text, nullable=False),
    Column("zone_layer", Text, nullable=False),
    Column("crop_id", Text, ForeignKey("crops.id"), nullable=False),
    Column("is_dominant", Boolean, nullable=False, server_default=text("false")),
    Column("position", Integer, nullable=False),
    Column("dominant_position", Integer),
    PrimaryKeyConstraint("zone_layer", "zone_id", "crop_id"),
    CheckConstraint(ZONE_LAYER_CHECK, name="zone_layer"),
    CheckConstraint("is_dominant = (dominant_position IS NOT NULL)", name="dominant_position_set"),
)

# Flattened so an admin form can bind each field directly; the loader
# reassembles the nested sowing / growth / harvest shape the API returns.
crop_calendar = Table(
    "crop_calendar", metadata,
    Column("id", Integer, primary_key=True, autoincrement=True),
    Column("crop_id", Text, ForeignKey("crops.id"), nullable=False),
    Column("province", Text, nullable=False),
    Column("season", Text, nullable=False),
    Column("variant", Text),
    Column("sowing_start_month", Integer, nullable=False),
    Column("sowing_start_fortnight", Integer, nullable=False),
    Column("sowing_end_month", Integer, nullable=False),
    Column("sowing_end_fortnight", Integer, nullable=False),
    Column("growth_start_month", Integer, nullable=False),
    Column("growth_end_month", Integer, nullable=False),
    Column("harvest_start_month", Integer, nullable=False),
    Column("harvest_start_fortnight", Integer, nullable=False),
    Column("harvest_end_month", Integer, nullable=False),
    Column("harvest_end_fortnight", Integer, nullable=False),
    Column("sowing_label", Text, nullable=False),
    Column("harvest_label", Text, nullable=False),
    Column("source", Text, nullable=False),
    Column("confidence", Text, nullable=False),
    Column("valid_from", Date, nullable=False),
    Column("valid_to", Date),
    # Every version of one entry shares the first version's id (a trigger fills it in
    # on insert); the partial unique index allows one current version per lineage.
    Column("lineage_id", Integer, ForeignKey("crop_calendar.id"), nullable=False),
    *(CheckConstraint(f"{c} BETWEEN 1 AND 12", name=f"{c}_range") for c in MONTH_COLUMNS),
    *(CheckConstraint(f"{c} IN (1, 2)", name=f"{c}_range") for c in FORTNIGHT_COLUMNS),
    Index("ix_crop_calendar_crop_id", "crop_id"),
    Index("uq_crop_calendar_current_lineage", "lineage_id", unique=True,
          postgresql_where=text("valid_to IS NULL")),
)

# Append-only (a trigger in the migration rejects UPDATE, DELETE and TRUNCATE).
kb_audit = Table(
    "kb_audit", metadata,
    Column("id", BigInteger, Identity(always=True), primary_key=True),
    Column("admin_user_id", Text, nullable=False),
    Column("action", Text, nullable=False),
    Column("table_name", Text, nullable=False),
    Column("record_id", Text, nullable=False),
    Column("before", JSONB(none_as_null=True)),
    Column("after", JSONB(none_as_null=True)),
    Column("at", DateTime(timezone=True), nullable=False, server_default=func.now()),
    CheckConstraint("action IN ('create', 'update', 'delete', 'restore')", name="action"),
    Index("ix_kb_audit_table_name_record_id", "table_name", "record_id"),
)
