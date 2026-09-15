"""recommendation pipeline: yield training data, market prices, trained yield models

yield_observations is the yield model's training data and market_prices the
economics stage's input; both are edited by admins. yield_models holds each
trained model (parameters + validation metrics); at most one is active.

kb_audit gains the actions these tables need: import, train, activate.

Revision ID: 0005
Revises: 0004
Create Date: 2026-09-14
"""
from __future__ import annotations

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision = "0005"
down_revision = "0004"
branch_labels = None
depends_on = None

AUDIT_ACTIONS_0001 = ("create", "update", "delete", "restore")
AUDIT_ACTIONS_0005 = AUDIT_ACTIONS_0001 + ("import", "train", "activate")


def _action_check(actions: tuple[str, ...]) -> str:
    return "action IN (" + ", ".join(f"'{a}'" for a in actions) + ")"


def _timestamps() -> list[sa.Column]:
    return [sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(),
                      nullable=False),
            sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.func.now(),
                      nullable=False)]


def upgrade() -> None:
    op.create_table(
        "yield_observations",
        sa.Column("id", sa.BigInteger(), sa.Identity(always=True), nullable=False),
        sa.Column("crop_id", sa.Text(), nullable=False),
        sa.Column("province", sa.Text(), nullable=True),
        sa.Column("district_name", sa.Text(), nullable=True),
        sa.Column("year", sa.Integer(), nullable=False),
        sa.Column("yield_kg_per_acre", sa.Float(), nullable=False),
        sa.Column("source", sa.Text(), nullable=False),
        sa.Column("notes", sa.Text(), nullable=True),
        sa.Column("active", sa.Boolean(), server_default=sa.text("true"), nullable=False),
        *_timestamps(),
        sa.CheckConstraint("year BETWEEN 1950 AND 2100", name=op.f("ck_yield_observations_year_range")),
        sa.CheckConstraint("yield_kg_per_acre > 0", name=op.f("ck_yield_observations_yield_positive")),
        sa.CheckConstraint("district_name IS NULL OR province IS NOT NULL",
                           name=op.f("ck_yield_observations_district_needs_province")),
        sa.ForeignKeyConstraint(["crop_id"], ["crops.id"],
                                name=op.f("fk_yield_observations_crop_id_crops")),
        sa.ForeignKeyConstraint(["district_name"], ["districts.name"],
                                name=op.f("fk_yield_observations_district_name_districts")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_yield_observations")),
    )
    op.create_index("ix_yield_observations_crop_id", "yield_observations", ["crop_id"])
    # One figure per crop, place, year and source - a re-imported file collides instead of doubling.
    op.execute("CREATE UNIQUE INDEX uq_yield_observations_key ON yield_observations "
               "(crop_id, coalesce(province, ''), coalesce(district_name, ''), year, source)")

    op.create_table(
        "market_prices",
        sa.Column("id", sa.BigInteger(), sa.Identity(always=True), nullable=False),
        sa.Column("crop_id", sa.Text(), nullable=False),
        sa.Column("province", sa.Text(), nullable=True),
        sa.Column("price_pkr_per_40kg", sa.Float(), nullable=False),
        sa.Column("input_cost_pkr_per_acre", sa.Float(), nullable=False),
        sa.Column("effective_from", sa.Date(), nullable=False),
        sa.Column("source", sa.Text(), nullable=False),
        sa.Column("notes", sa.Text(), nullable=True),
        *_timestamps(),
        sa.CheckConstraint("price_pkr_per_40kg > 0", name=op.f("ck_market_prices_price_positive")),
        sa.CheckConstraint("input_cost_pkr_per_acre >= 0",
                           name=op.f("ck_market_prices_cost_non_negative")),
        sa.ForeignKeyConstraint(["crop_id"], ["crops.id"], name=op.f("fk_market_prices_crop_id_crops")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_market_prices")),
    )
    op.execute("CREATE UNIQUE INDEX uq_market_prices_key ON market_prices "
               "(crop_id, coalesce(province, ''), effective_from)")

    op.create_table(
        "yield_models",
        sa.Column("id", sa.Integer(), sa.Identity(always=True), nullable=False),
        sa.Column("algorithm", sa.Text(), nullable=False),
        sa.Column("params", postgresql.JSONB(), nullable=False),
        sa.Column("metrics", postgresql.JSONB(), nullable=False),
        sa.Column("training_rows", sa.Integer(), nullable=False),
        sa.Column("trained_by", sa.Text(), nullable=False),
        sa.Column("trained_at", sa.DateTime(timezone=True), server_default=sa.func.now(),
                  nullable=False),
        sa.Column("is_active", sa.Boolean(), server_default=sa.text("false"), nullable=False),
        sa.Column("activated_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("notes", sa.Text(), nullable=True),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_yield_models")),
    )
    op.create_index("uq_yield_models_single_active", "yield_models", ["is_active"], unique=True,
                    postgresql_where=sa.text("is_active"))

    op.drop_constraint(op.f("ck_kb_audit_action"), "kb_audit", type_="check")
    op.create_check_constraint(op.f("ck_kb_audit_action"), "kb_audit",
                               _action_check(AUDIT_ACTIONS_0005))


def downgrade() -> None:
    # Fails while kb_audit holds import / train / activate rows - the log is append-only.
    op.drop_constraint(op.f("ck_kb_audit_action"), "kb_audit", type_="check")
    op.create_check_constraint(op.f("ck_kb_audit_action"), "kb_audit",
                               _action_check(AUDIT_ACTIONS_0001))
    op.drop_table("yield_models")
    op.drop_table("market_prices")
    op.drop_table("yield_observations")
