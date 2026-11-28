"""mandi_prices: daily wholesale-market quotes imported from AMIS.pk

One row per AMIS commodity, market and day - the raw evidence behind every
market_prices row the importer derives. A re-import of the same day replaces the
day's figures (AMIS corrects quotes during the day) instead of adding a second row.

crop_id is the crop the commodity is pooled into, or NULL for a quote kept only
as evidence. Prices stay in AMIS's own unit, rupees per 100 kg; the 40 kg figure
is derived when it is read.

Revision ID: 0007
Revises: 0006
Create Date: 2026-10-14
"""
from __future__ import annotations

from alembic import op
import sqlalchemy as sa

revision = "0007"
down_revision = "0006"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "mandi_prices",
        sa.Column("id", sa.BigInteger(), sa.Identity(always=True), nullable=False),
        sa.Column("source", sa.Text(), nullable=False),
        sa.Column("commodity_id", sa.Integer(), nullable=False),
        sa.Column("commodity_name", sa.Text(), nullable=False),
        sa.Column("crop_id", sa.Text(), nullable=True),
        sa.Column("market_id", sa.Integer(), nullable=False),
        sa.Column("market_name", sa.Text(), nullable=False),
        sa.Column("province", sa.Text(), nullable=False),
        sa.Column("price_date", sa.Date(), nullable=False),
        sa.Column("min_pkr_per_100kg", sa.Float(), nullable=True),
        sa.Column("max_pkr_per_100kg", sa.Float(), nullable=True),
        sa.Column("fqp_pkr_per_100kg", sa.Float(), nullable=False),
        sa.Column("fetched_at", sa.DateTime(timezone=True), server_default=sa.func.now(),
                  nullable=False),
        sa.CheckConstraint("fqp_pkr_per_100kg > 0", name=op.f("ck_mandi_prices_fqp_positive")),
        sa.ForeignKeyConstraint(["crop_id"], ["crops.id"], name=op.f("fk_mandi_prices_crop_id_crops")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_mandi_prices")),
        sa.UniqueConstraint("source", "commodity_id", "market_id", "price_date",
                            name=op.f("uq_mandi_prices_source_commodity_id_market_id_price_date")),
    )
    op.create_index("ix_mandi_prices_crop_id_price_date", "mandi_prices", ["crop_id", "price_date"])


def downgrade() -> None:
    op.drop_table("mandi_prices")
