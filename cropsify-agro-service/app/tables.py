"""PostgreSQL table definitions for the agro knowledge base (SQLAlchemy Core).

The invariants tests/test_api.py asserts are enforced here as constraints too, so
a bad admin edit is rejected when it is written instead of breaking the service
on its next reload. alembic/versions/ holds the matching migrations.
"""
from __future__ import annotations

from sqlalchemy import (JSON, BigInteger, Boolean, CheckConstraint, Column, Computed, Date,
                        DateTime, Float, ForeignKey, Identity, Index, Integer, MetaData,
                        PrimaryKeyConstraint, REAL, Table, Text, UniqueConstraint, func, text)
from sqlalchemy.dialects.postgresql import ARRAY, JSONB, TSVECTOR

metadata = MetaData(naming_convention={
    "pk": "pk_%(table_name)s",
    "fk": "fk_%(table_name)s_%(column_0_N_name)s_%(referred_table_name)s",
    "uq": "uq_%(table_name)s_%(column_0_N_name)s",
    "ck": "ck_%(table_name)s_%(constraint_name)s",
})

STAGES = ("initial", "development", "mid_season", "late_season")
ZONE_LAYERS = ("national", "punjab")
AUDIT_ACTIONS = ("create", "update", "delete", "restore", "import", "train", "activate")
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
    # A retired crop stays in the database - for calendar history, version history and
    # as_of reads - but the loader leaves it out of every current read.
    Column("active", Boolean, nullable=False, server_default=text("true")),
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
    Column("valid_from", DateTime(timezone=True), nullable=False),
    Column("valid_to", DateTime(timezone=True), nullable=False),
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
    Column("valid_from", DateTime(timezone=True), nullable=False),
    Column("valid_to", DateTime(timezone=True)),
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
    CheckConstraint("action IN (" + ", ".join(f"'{a}'" for a in AUDIT_ACTIONS) + ")", name="action"),
    Index("ix_kb_audit_table_name_record_id", "table_name", "record_id"),
)


# --------------------------------------------------------------------------- #
# The recommendation pipeline (migration 0005)
# --------------------------------------------------------------------------- #

# The yield model's training data, curated by admins: a reported yield for a crop in
# one year, nationally (province NULL), for a province, or for a district of it.
yield_observations = Table(
    "yield_observations", metadata,
    Column("id", BigInteger, Identity(always=True), primary_key=True),
    Column("crop_id", Text, ForeignKey("crops.id"), nullable=False),
    Column("province", Text),
    Column("district_name", Text, ForeignKey("districts.name")),
    Column("year", Integer, nullable=False),
    Column("yield_kg_per_acre", Float, nullable=False),
    Column("source", Text, nullable=False),
    Column("notes", Text),
    # false keeps the row (and its audit trail) but leaves it out of training.
    Column("active", Boolean, nullable=False, server_default=text("true")),
    Column("created_at", DateTime(timezone=True), nullable=False, server_default=func.now()),
    Column("updated_at", DateTime(timezone=True), nullable=False, server_default=func.now()),
    CheckConstraint("year BETWEEN 1950 AND 2100", name="year_range"),
    CheckConstraint("yield_kg_per_acre > 0", name="yield_positive"),
    CheckConstraint("district_name IS NULL OR province IS NOT NULL", name="district_needs_province"),
    Index("ix_yield_observations_crop_id", "crop_id"),
    # Plus uq_yield_observations_key on (crop_id, coalesce(province, ''),
    # coalesce(district_name, ''), year, source) - an expression index, in the migration.
)

# Price per 40 kg and input cost per acre, in force from effective_from until a later
# row for the same crop and province. province NULL is the national figure.
market_prices = Table(
    "market_prices", metadata,
    Column("id", BigInteger, Identity(always=True), primary_key=True),
    Column("crop_id", Text, ForeignKey("crops.id"), nullable=False),
    Column("province", Text),
    Column("price_pkr_per_40kg", Float, nullable=False),
    Column("input_cost_pkr_per_acre", Float, nullable=False),
    Column("effective_from", Date, nullable=False),
    Column("source", Text, nullable=False),
    Column("notes", Text),
    Column("created_at", DateTime(timezone=True), nullable=False, server_default=func.now()),
    Column("updated_at", DateTime(timezone=True), nullable=False, server_default=func.now()),
    CheckConstraint("price_pkr_per_40kg > 0", name="price_positive"),
    CheckConstraint("input_cost_pkr_per_acre >= 0", name="cost_non_negative"),
    # Plus uq_market_prices_key on (crop_id, coalesce(province, ''), effective_from).
)

# Daily wholesale-market quotes from AMIS.pk (migration 0007): the evidence behind the
# market_prices rows the importer derives. Rupees per 100 kg, AMIS's own unit.
# crop_id NULL keeps a quote that no crop is pooled from.
mandi_prices = Table(
    "mandi_prices", metadata,
    Column("id", BigInteger, Identity(always=True), primary_key=True),
    Column("source", Text, nullable=False),
    Column("commodity_id", Integer, nullable=False),
    Column("commodity_name", Text, nullable=False),
    Column("crop_id", Text, ForeignKey("crops.id")),
    Column("market_id", Integer, nullable=False),
    Column("market_name", Text, nullable=False),
    Column("province", Text, nullable=False),
    Column("price_date", Date, nullable=False),
    Column("min_pkr_per_100kg", Float),
    Column("max_pkr_per_100kg", Float),
    Column("fqp_pkr_per_100kg", Float, nullable=False),
    Column("fetched_at", DateTime(timezone=True), nullable=False, server_default=func.now()),
    CheckConstraint("fqp_pkr_per_100kg > 0", name="fqp_positive"),
    UniqueConstraint("source", "commodity_id", "market_id", "price_date"),
    Index("ix_mandi_prices_crop_id_price_date", "crop_id", "price_date"),
)

# Every trained yield model: fitted parameters, validation metrics, who trained it.
# /recommend uses the single active one.
yield_models = Table(
    "yield_models", metadata,
    Column("id", Integer, Identity(always=True), primary_key=True),
    Column("algorithm", Text, nullable=False),
    Column("params", JSONB, nullable=False),
    Column("metrics", JSONB, nullable=False),
    Column("training_rows", Integer, nullable=False),
    Column("trained_by", Text, nullable=False),
    Column("trained_at", DateTime(timezone=True), nullable=False, server_default=func.now()),
    Column("is_active", Boolean, nullable=False, server_default=text("false")),
    Column("activated_at", DateTime(timezone=True)),
    Column("notes", Text),
    Index("uq_yield_models_single_active", "is_active", unique=True,
          postgresql_where=text("is_active")),
)

# Crop rotation (migration 0006): what the previous crop on a parcel does to the next.
# blocked removes the crop after last season's crop; discouraged / beneficial adjust the score.
rotation_rules = Table(
    "rotation_rules", metadata,
    Column("id", Integer, Identity(always=True), primary_key=True),
    Column("previous_crop_id", Text, ForeignKey("crops.id"), nullable=False),
    Column("next_crop_id", Text, ForeignKey("crops.id"), nullable=False),
    Column("verdict", Text, nullable=False),
    Column("reason", Text, nullable=False),
    Column("source", Text, nullable=False),
    Column("created_at", DateTime(timezone=True), nullable=False, server_default=func.now()),
    Column("updated_at", DateTime(timezone=True), nullable=False, server_default=func.now()),
    CheckConstraint("verdict IN ('blocked', 'discouraged', 'beneficial')", name="verdict"),
    UniqueConstraint("previous_crop_id", "next_crop_id"),
)


# --------------------------------------------------------------------------- #
# The assistant's knowledge base (SRS M9 FE-4): source documents and the passages
# searched from them. Built by ml/knowledge/build_kb_corpus.py into
# data/knowledge_base/, loaded by scripts/load_knowledge_base.py. Derived data: the
# loader replaces a document's chunks when its build changes, with a kb_audit row.
# --------------------------------------------------------------------------- #

KB_LANGUAGES = ("en", "ur")

# English passages are stemmed ("aphids" finds "aphid"); Urdu has no stemmer in
# PostgreSQL, so its words are indexed as written. The section heading weighs more
# than the body. Must stay identical to migration 0008.
KB_TSV_EXPRESSION = (
    "setweight(to_tsvector(CASE lang WHEN 'en' THEN 'english'::regconfig ELSE 'simple'::regconfig END, "
    "coalesce(section, '')), 'A') || "
    "setweight(to_tsvector(CASE lang WHEN 'en' THEN 'english'::regconfig ELSE 'simple'::regconfig END, "
    "content), 'B')"
)

kb_documents = Table(
    "kb_documents", metadata,
    Column("slug", Text, primary_key=True),
    Column("title", Text, nullable=False),
    Column("title_ur", Text),
    Column("publisher", Text, nullable=False),
    Column("country", Text, nullable=False),
    Column("region", Text),
    Column("language", Text, nullable=False),
    Column("edition", Text),
    Column("doc_type", Text, nullable=False),
    Column("crops", ARRAY(Text), nullable=False, server_default="{}"),
    Column("metadata_from", Text, nullable=False),
    Column("source_file", Text, nullable=False),
    Column("sha256", Text, nullable=False),
    Column("pages_total", Integer),
    Column("pages_indexed", Integer),
    Column("pages_missing", JSONB, nullable=False, server_default=text("'{}'::jsonb")),
    Column("skip_reason", Text),
    Column("loaded_at", DateTime(timezone=True), nullable=False, server_default=func.now()),
    CheckConstraint("country ~ '^[A-Z]{2}$'", name="country"),
    CheckConstraint("language IN ('en', 'ur')", name="language"),
)

kb_chunks = Table(
    "kb_chunks", metadata,
    Column("id", Text, primary_key=True),
    Column("document_slug", Text, ForeignKey("kb_documents.slug", ondelete="CASCADE"),
           nullable=False),
    Column("seq", Integer, nullable=False),
    Column("page_start", Integer),
    Column("page_end", Integer),
    Column("section", Text),
    Column("lang", Text, nullable=False),
    Column("crops", ARRAY(Text), nullable=False, server_default="{}"),
    Column("content", Text, nullable=False),
    Column("content_hash", Text, nullable=False),
    Column("meta", JSONB, nullable=False, server_default=text("'{}'::jsonb")),
    Column("tsv", TSVECTOR, Computed(KB_TSV_EXPRESSION, persisted=True)),
    # Unit-length multilingual vector (app/services/kb_embed.py) and the model that made it;
    # a different model re-embeds on the next load. Migration 0009.
    Column("embedding", ARRAY(REAL)),
    Column("embedding_model", Text),
    CheckConstraint("lang IN ('en', 'ur')", name="lang"),
    CheckConstraint("(embedding IS NULL) = (embedding_model IS NULL)", name="embedding_model"),
    UniqueConstraint("document_slug", "seq"),
    Index("ix_kb_chunks_tsv", "tsv", postgresql_using="gin"),
    Index("ix_kb_chunks_crops", "crops", postgresql_using="gin"),
)
