"""kb_chunks.embedding: a multilingual vector per passage, for meaning-based search

A passage's embedding (intfloat/multilingual-e5-small, 384 floats, unit length) lets an
Urdu or Roman Urdu question find an English passage and the other way round - which
full-text search cannot. Stored as real[] rather than a pgvector column: the database
image (postgis/postgis:16-3.4-alpine) does not ship pgvector, and at a few thousand
passages the service holds them all in memory and compares them by brute force.

embedding_model names the model that produced the vector, so changing the model
re-embeds every passage on the next load instead of mixing two vector spaces.

Revision ID: 0009
Revises: 0008
Create Date: 2026-11-28
"""
from __future__ import annotations

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision = "0009"
down_revision = "0008"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("kb_chunks", sa.Column("embedding", postgresql.ARRAY(sa.REAL()), nullable=True))
    op.add_column("kb_chunks", sa.Column("embedding_model", sa.Text(), nullable=True))
    op.create_check_constraint(
        op.f("ck_kb_chunks_embedding_model"), "kb_chunks",
        "(embedding IS NULL) = (embedding_model IS NULL)")


def downgrade() -> None:
    op.drop_constraint(op.f("ck_kb_chunks_embedding_model"), "kb_chunks", type_="check")
    op.drop_column("kb_chunks", "embedding_model")
    op.drop_column("kb_chunks", "embedding")
