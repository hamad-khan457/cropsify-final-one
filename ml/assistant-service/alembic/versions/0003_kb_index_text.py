"""Index each passage with its document title, crop names and heading

Full text and the embedding are now made from index_text - "<document title> | <crop
names> | <section heading>" and then the content, a Urdu passage through normalize_urdu -
which the loader writes (app/services/kb_embed.index_text). `content` stays as it is: it
is what the model reads and what is cited. tsv is a generated column, so it is dropped
and made again from the new columns; until the next load fills them it falls back to
section and content, as before.

index_hash names index_text. The loader reloads a document whose index_hash changed and
takes a shipped vector only where the hash matches, so vectors made from different text
are never mixed.

Revision ID: 0003
Revises: 0002
Create Date: 2026-12-03
"""
from __future__ import annotations

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision = "0003"
down_revision = "0002"
branch_labels = None
depends_on = None

# Copies, not imports: a migration must keep meaning what it meant when it ran.
_CONFIG = "CASE lang WHEN 'en' THEN 'english'::regconfig ELSE 'simple'::regconfig END"
TSV_INDEXED = (f"setweight(to_tsvector({_CONFIG}, coalesce(index_heading, section, '')), 'A') || "
               f"setweight(to_tsvector({_CONFIG}, coalesce(index_text, content)), 'B')")
TSV_0001 = (f"setweight(to_tsvector({_CONFIG}, coalesce(section, '')), 'A') || "
            f"setweight(to_tsvector({_CONFIG}, content), 'B')")


def _replace_tsv(expression: str) -> None:
    op.drop_index("ix_kb_chunks_tsv", table_name="kb_chunks")
    op.drop_column("kb_chunks", "tsv")
    op.add_column("kb_chunks", sa.Column("tsv", postgresql.TSVECTOR(),
                                         sa.Computed(expression, persisted=True), nullable=True))
    op.create_index("ix_kb_chunks_tsv", "kb_chunks", ["tsv"], postgresql_using="gin")


def upgrade() -> None:
    for column in ("index_heading", "index_text", "index_hash"):
        op.add_column("kb_chunks", sa.Column(column, sa.Text(), nullable=True))
    _replace_tsv(TSV_INDEXED)


def downgrade() -> None:
    _replace_tsv(TSV_0001)
    for column in ("index_hash", "index_text", "index_heading"):
        op.drop_column("kb_chunks", column)
