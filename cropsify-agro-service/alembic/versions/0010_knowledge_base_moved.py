"""Drop the assistant's knowledge base: it moved to the assistant service

kb_documents and kb_chunks (migrations 0008 and 0009) now live in the assistant
service's own database (cropsify_assistant), which loads them from its own files. They
were derived data - rebuilt from ml/assistant-service/data/knowledge_base on every
load - so nothing is lost here. kb_audit stays: it is the trail of this service's own
admin edits, and its knowledge-base load rows are kept as history.

Revision ID: 0010
Revises: 0009
Create Date: 2026-11-29
"""
from __future__ import annotations

from alembic import op

revision = "0010"
down_revision = "0009"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("DROP TABLE IF EXISTS kb_chunks")
    op.execute("DROP TABLE IF EXISTS kb_documents")


def downgrade() -> None:
    raise NotImplementedError(
        "the knowledge base lives in the assistant service now; downgrading past 0010 would "
        "bring back empty tables nothing loads - restore 0008/0009 from git instead")
