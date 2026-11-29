"""The assistant's knowledge base: documents, passages with embeddings, the load log

Moved from the agro service (its migrations 0008 and 0009) when the assistant became
its own microservice with its own database. One row per source document, one per
passage searched from it. Passages carry a generated tsvector - English stemmed, Urdu
as written, section heading weighted above the body - and a multilingual embedding
(intfloat/multilingual-e5-small, 384 floats) stored as real[]: the database image has
no pgvector, and at a few thousand passages the service compares them in memory.
kb_loads records what each load of the build changed.

Revision ID: 0001
Revises:
Create Date: 2026-11-29
"""
from __future__ import annotations

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision = "0001"
down_revision = None
branch_labels = None
depends_on = None

# A copy, not an import: a migration must keep meaning what it meant when it ran.
TSV_EXPRESSION = (
    "setweight(to_tsvector(CASE lang WHEN 'en' THEN 'english'::regconfig ELSE 'simple'::regconfig END, "
    "coalesce(section, '')), 'A') || "
    "setweight(to_tsvector(CASE lang WHEN 'en' THEN 'english'::regconfig ELSE 'simple'::regconfig END, "
    "content), 'B')"
)


def upgrade() -> None:
    op.create_table(
        "kb_documents",
        sa.Column("slug", sa.Text(), nullable=False),
        sa.Column("title", sa.Text(), nullable=False),
        sa.Column("title_ur", sa.Text(), nullable=True),
        sa.Column("publisher", sa.Text(), nullable=False),
        sa.Column("country", sa.Text(), nullable=False),
        sa.Column("region", sa.Text(), nullable=True),
        sa.Column("language", sa.Text(), nullable=False),
        sa.Column("edition", sa.Text(), nullable=True),
        sa.Column("doc_type", sa.Text(), nullable=False),
        sa.Column("crops", postgresql.ARRAY(sa.Text()), server_default="{}", nullable=False),
        sa.Column("metadata_from", sa.Text(), nullable=False),
        sa.Column("source_file", sa.Text(), nullable=False),
        sa.Column("sha256", sa.Text(), nullable=False),
        sa.Column("pages_total", sa.Integer(), nullable=True),
        sa.Column("pages_indexed", sa.Integer(), nullable=True),
        sa.Column("pages_missing", postgresql.JSONB(), server_default=sa.text("'{}'::jsonb"),
                  nullable=False),
        sa.Column("skip_reason", sa.Text(), nullable=True),
        sa.Column("loaded_at", sa.DateTime(timezone=True), server_default=sa.func.now(),
                  nullable=False),
        sa.CheckConstraint("country ~ '^[A-Z]{2}$'", name=op.f("ck_kb_documents_country")),
        sa.CheckConstraint("language IN ('en', 'ur')", name=op.f("ck_kb_documents_language")),
        sa.PrimaryKeyConstraint("slug", name=op.f("pk_kb_documents")),
    )
    op.create_table(
        "kb_chunks",
        sa.Column("id", sa.Text(), nullable=False),
        sa.Column("document_slug", sa.Text(), nullable=False),
        sa.Column("seq", sa.Integer(), nullable=False),
        sa.Column("page_start", sa.Integer(), nullable=True),
        sa.Column("page_end", sa.Integer(), nullable=True),
        sa.Column("section", sa.Text(), nullable=True),
        sa.Column("lang", sa.Text(), nullable=False),
        sa.Column("crops", postgresql.ARRAY(sa.Text()), server_default="{}", nullable=False),
        sa.Column("content", sa.Text(), nullable=False),
        sa.Column("content_hash", sa.Text(), nullable=False),
        sa.Column("meta", postgresql.JSONB(), server_default=sa.text("'{}'::jsonb"), nullable=False),
        sa.Column("tsv", postgresql.TSVECTOR(), sa.Computed(TSV_EXPRESSION, persisted=True),
                  nullable=True),
        sa.Column("embedding", postgresql.ARRAY(sa.REAL()), nullable=True),
        sa.Column("embedding_model", sa.Text(), nullable=True),
        sa.CheckConstraint("lang IN ('en', 'ur')", name=op.f("ck_kb_chunks_lang")),
        sa.CheckConstraint("(embedding IS NULL) = (embedding_model IS NULL)",
                           name=op.f("ck_kb_chunks_embedding_model")),
        sa.ForeignKeyConstraint(["document_slug"], ["kb_documents.slug"], ondelete="CASCADE",
                                name=op.f("fk_kb_chunks_document_slug_kb_documents")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_kb_chunks")),
        sa.UniqueConstraint("document_slug", "seq", name=op.f("uq_kb_chunks_document_slug_seq")),
    )
    op.create_index("ix_kb_chunks_tsv", "kb_chunks", ["tsv"], postgresql_using="gin")
    op.create_index("ix_kb_chunks_crops", "kb_chunks", ["crops"], postgresql_using="gin")
    op.create_table(
        "kb_loads",
        sa.Column("id", sa.BigInteger(), sa.Identity(always=True), nullable=False),
        sa.Column("action", sa.Text(), nullable=False),
        sa.Column("document_slug", sa.Text(), nullable=False),
        sa.Column("before", postgresql.JSONB(none_as_null=True), nullable=True),
        sa.Column("after", postgresql.JSONB(none_as_null=True), nullable=True),
        sa.Column("at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
        sa.CheckConstraint("action IN ('import', 'delete')", name=op.f("ck_kb_loads_action")),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_kb_loads")),
    )


def downgrade() -> None:
    op.drop_table("kb_loads")
    op.drop_table("kb_chunks")
    op.drop_table("kb_documents")
