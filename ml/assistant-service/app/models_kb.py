"""Schemas for the assistant's knowledge base: search, documents, one passage."""
from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, Field

Country = str  # ISO 3166-1 alpha-2, checked by pattern where it is accepted


class KbSearchRequest(BaseModel):
    query: str = Field(min_length=2, max_length=500,
                       description="The question as the user asked it, in English or Urdu.")
    rewrites: list[str] | None = Field(None, max_length=4, description=(
        "Other phrasings of the question, e.g. the gateway's English and Urdu rewrite of a Roman "
        "Urdu question. Each is searched like the question and the rankings are merged."))
    crops: list[str] | None = Field(
        None, max_length=10,
        description="Only passages about one of these crop ids (GET /crops). Omit for any crop.")
    lang: Literal["en", "ur"] | None = Field(None, description="Only passages in this language.")
    doc_types: list[str] | None = Field(
        None, max_length=10, description="Only these document types (GET /kb/documents lists them).")
    countries: list[Country] = Field(
        default_factory=lambda: ["PK", "ZZ"], min_length=1, max_length=5,
        description=("Whose guidance to search. Default Pakistan plus ZZ, international guides (FAO, "
                     "WHO) written for no one country. Country guides from elsewhere (IN: PAU Ludhiana, "
                     "BISA) name varieties and pesticides not approved here, so only when asked."))
    mode: Literal["text", "vector", "hybrid"] = Field("hybrid", description=(
        "text: words (English stemmed, Urdu as written). vector: meaning, across languages - an "
        "Urdu or Roman Urdu question finds English passages. hybrid: both, merged by rank."))
    limit: int = Field(6, ge=1, le=20)


class KbCitation(BaseModel):
    document: str = Field(description="The document's slug.")
    title: str
    publisher: str
    country: str
    edition: str | None = None
    doc_type: str
    page_start: int | None = Field(None, description="Null for a row of a table source.")
    page_end: int | None = None
    section: str | None = None


class KbMatch(BaseModel):
    text_rank: int | None = Field(None, description="Place in the full-text ranking; null if not found by words.")
    vector_rank: int | None = Field(None, description="Place in the meaning ranking; null if not found by meaning.")
    crop_rank: int | None = Field(None, description=(
        "Place in the meaning ranking within the crops the question names (hybrid only)."))
    similarity: float | None = Field(None, description="Cosine similarity of question and passage.")


class KbHit(BaseModel):
    id: str
    score: float = Field(description=(
        "Full-text rank (text), cosine similarity (vector) or fused rank score (hybrid, or any "
        "mode with rewrites); only comparable within one response."))
    lang: Literal["en", "ur"]
    crops: list[str]
    content: str
    citation: KbCitation
    meta: dict = Field(default_factory=dict, description=(
        "Source-specific facts. Pest-table rows carry chemical_status: 'check' means the named "
        "chemicals are not verified as registered for this crop in Pakistan."))
    match: KbMatch | None = Field(None, description="How the passage was found (search only).")
    # English twins (docs/assistant-contracts.md section 7). Added fields; `id`, `content` and
    # `citation` stay the original passage's, so a citation always points at the source page.
    twin_group_id: str | None = Field(None, description=(
        "The original passage's id, shared with its English twin (a translation) if it has one."))
    doc_id: str | None = Field(None, description="The document's slug (as citation.document).")
    page: int | None = Field(None, description="The first page of the passage; null for a table row.")
    authority: Literal["PK", "ZZ", "foreign"] | None = Field(None, description=(
        "Whose guidance: Pakistan, international (FAO, WHO), or another country's."))
    topics: list[str] = Field(default_factory=list, description="Topic ids (sowing_time, fertilizer, ...).")
    urdu_text: str | None = Field(None, description="The passage in Urdu, when the original is Urdu.")
    english_text: str | None = Field(None, description=(
        "The passage in English: the original's text, or its twin's translation; null if neither."))
    topic: str | None = Field(None, description=(
        "For a broad question searched topic by topic: the topic this passage answers."))


class KbSearchResponse(BaseModel):
    query: str
    rewrites: list[str] = Field(default_factory=list, description="The rewrites searched, deduplicated.")
    terms: list[str] = Field(description="The words searched for, after dropping filler words.")
    crops_named: list[str] = Field(default_factory=list, description=(
        "Crop ids the question names (English, Urdu or Roman Urdu), when no crops filter was given. "
        "Hybrid ranks their passages higher; it does not filter by them."))
    mode: Literal["text", "vector", "hybrid"] = Field(description=(
        "The mode actually used: text when the embedding model is unavailable."))
    results: list[KbHit]
    warnings: list[str] = Field(description=(
        "What the answer cannot rest on: no match, foreign guidance in the results, and sources "
        "on the topic that are not searchable yet. Pass these on; do not answer past them."))


class KbDocument(BaseModel):
    slug: str
    title: str
    title_ur: str | None = None
    publisher: str
    country: str
    region: str | None = None
    language: Literal["en", "ur"]
    edition: str | None = None
    doc_type: str
    crops: list[str]
    metadata_from: str
    source_file: str
    pages_total: int | None = None
    pages_indexed: int | None = None
    pages_missing: dict[str, str] = Field(description="Reason -> page ranges, e.g. {'image': '1-23'}.")
    skip_reason: str | None = None
    chunks: int


class KbDocuments(BaseModel):
    documents: list[KbDocument]
    pages_total: int
    pages_indexed: int
    chunks: int


class KbChunk(KbHit):
    score: float = 0.0
