"""The assistant's knowledge base (SRS M9 FE-4): SQLAlchemy Core tables.

kb_documents and kb_chunks are derived data: ml/knowledge/build_kb_corpus.py writes
data/knowledge_base/, scripts/load_knowledge_base.py loads it and replaces a
document's passages when its build changes, writing a kb_loads row for each change.
alembic/versions/ holds the matching migrations.
"""
from __future__ import annotations

from sqlalchemy import (REAL, BigInteger, Boolean, CheckConstraint, Column, Computed, DateTime, ForeignKey,
                        Identity, Index, Integer, MetaData, Table, Text, UniqueConstraint, func, text)
from sqlalchemy.dialects.postgresql import ARRAY, JSONB, TSVECTOR

metadata = MetaData(naming_convention={
    "pk": "pk_%(table_name)s",
    "fk": "fk_%(table_name)s_%(column_0_N_name)s_%(referred_table_name)s",
    "uq": "uq_%(table_name)s_%(column_0_N_name)s",
    "ck": "ck_%(table_name)s_%(constraint_name)s",
})

KB_LANGUAGES = ("en", "ur")

# English passages are stemmed ("aphids" finds "aphid"); Urdu has no stemmer in
# PostgreSQL, so its words are indexed as written, after normalize_urdu. What is indexed
# is index_text (kb_embed.index_text: document title | crop names | heading, then the
# content); the heading weighs more than the rest. Must stay identical to migration 0003.
KB_TSV_EXPRESSION = (
    "setweight(to_tsvector(CASE lang WHEN 'en' THEN 'english'::regconfig ELSE 'simple'::regconfig END, "
    "coalesce(index_heading, section, '')), 'A') || "
    "setweight(to_tsvector(CASE lang WHEN 'en' THEN 'english'::regconfig ELSE 'simple'::regconfig END, "
    "coalesce(index_text, content)), 'B')"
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
    # What full text and the embedding are made from (migration 0003), written by the
    # loader; index_hash names index_text, and a shipped vector is used only where it matches.
    Column("index_heading", Text),
    Column("index_text", Text),
    Column("index_hash", Text),
    Column("tsv", TSVECTOR, Computed(KB_TSV_EXPRESSION, persisted=True)),
    # Unit-length multilingual vector (app/services/kb_embed.py) and the model that made it;
    # a different model re-embeds on the next load.
    Column("embedding", ARRAY(REAL)),
    Column("embedding_model", Text),
    # English twins (migration 0002): a twin is the English translation of a Urdu passage,
    # stored as its own row with the original's document, seq and pages. twin_group_id is
    # the original's id on both rows; search counts a group once.
    Column("twin_group_id", Text),
    Column("is_translation", Boolean, nullable=False, server_default=text("false")),
    Column("translation_model", Text),
    Column("verified", Boolean, nullable=False, server_default=text("false")),
    Column("topics", ARRAY(Text), nullable=False, server_default="{}"),
    CheckConstraint("lang IN ('en', 'ur')", name="lang"),
    CheckConstraint("(embedding IS NULL) = (embedding_model IS NULL)", name="embedding_model"),
    UniqueConstraint("document_slug", "seq", "is_translation"),
    Index("ix_kb_chunks_tsv", "tsv", postgresql_using="gin"),
    Index("ix_kb_chunks_crops", "crops", postgresql_using="gin"),
    Index("ix_kb_chunks_twin_group_id", "twin_group_id"),
)

# What each load changed: a document loaded (its build changed) or removed, with the
# passage counts and file hash before and after. Append-only.
kb_loads = Table(
    "kb_loads", metadata,
    Column("id", BigInteger, Identity(always=True), primary_key=True),
    Column("action", Text, nullable=False),
    Column("document_slug", Text, nullable=False),
    Column("before", JSONB(none_as_null=True)),
    Column("after", JSONB(none_as_null=True)),
    Column("at", DateTime(timezone=True), nullable=False, server_default=func.now()),
    CheckConstraint("action IN ('import', 'delete')", name="action"),
)
