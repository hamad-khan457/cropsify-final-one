"""English twins of Urdu passages, and topic tags

A Urdu passage of a production plan can have an English translation (made offline by
scripts/translate_kb.py, emitted by ml/knowledge/build_kb_corpus.py) stored as its own
row - its "twin" - so English full-text and English embeddings can find it. A twin
shares its original's document, seq and pages: a citation of a twin is a citation of
the original page.

kb_chunks gains:
  twin_group_id     the original passage's id, on the original itself and on its twin;
                    search counts a group once (backfilled to id for existing rows)
  is_translation    true on a twin
  translation_model "provider:model" that translated it (twins only)
  verified          a person checked the translation
  topics            topic ids (docs/assistant-contracts.md section 6), filled by the build

A twin has its original's seq, so (document_slug, seq) is no longer unique; one
original and at most one twin per seq is: (document_slug, seq, is_translation).

Revision ID: 0002
Revises: 0001
Create Date: 2026-12-02
"""
from __future__ import annotations

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

revision = "0002"
down_revision = "0001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("kb_chunks", sa.Column("twin_group_id", sa.Text(), nullable=True))
    op.add_column("kb_chunks", sa.Column("is_translation", sa.Boolean(),
                                         server_default=sa.text("false"), nullable=False))
    op.add_column("kb_chunks", sa.Column("translation_model", sa.Text(), nullable=True))
    op.add_column("kb_chunks", sa.Column("verified", sa.Boolean(),
                                         server_default=sa.text("false"), nullable=False))
    op.add_column("kb_chunks", sa.Column("topics", postgresql.ARRAY(sa.Text()),
                                         server_default="{}", nullable=False))
    op.execute("UPDATE kb_chunks SET twin_group_id = id WHERE twin_group_id IS NULL")
    op.create_index("ix_kb_chunks_twin_group_id", "kb_chunks", ["twin_group_id"])
    op.drop_constraint("uq_kb_chunks_document_slug_seq", "kb_chunks", type_="unique")
    op.create_unique_constraint(op.f("uq_kb_chunks_document_slug_seq_is_translation"), "kb_chunks",
                                ["document_slug", "seq", "is_translation"])


def downgrade() -> None:
    # Twins cannot exist without the columns; the next load of an older build drops them anyway.
    op.execute("DELETE FROM kb_chunks WHERE is_translation")
    op.drop_constraint("uq_kb_chunks_document_slug_seq_is_translation", "kb_chunks", type_="unique")
    op.create_unique_constraint(op.f("uq_kb_chunks_document_slug_seq"), "kb_chunks",
                                ["document_slug", "seq"])
    op.drop_index("ix_kb_chunks_twin_group_id", table_name="kb_chunks")
    for column in ("topics", "verified", "translation_model", "is_translation", "twin_group_id"):
        op.drop_column("kb_chunks", column)
