"""Schemas for the assistant's knowledge base: search, documents, one passage."""
from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, Field

Country = str  # ISO 3166-1 alpha-2, checked by pattern where it is accepted


class KbSearchRequest(BaseModel):
    query: str = Field(min_length=2, max_length=500,
                       description="The question as the user asked it, in English or Urdu.")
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


class KbHit(BaseModel):
    id: str
    score: float = Field(description="Full-text rank; only comparable within one response.")
    lang: Literal["en", "ur"]
    crops: list[str]
    content: str
    citation: KbCitation
    meta: dict = Field(default_factory=dict, description=(
        "Source-specific facts. Pest-table rows carry chemical_status: 'check' means the named "
        "chemicals are not verified as registered for this crop in Pakistan."))


class KbSearchResponse(BaseModel):
    query: str
    terms: list[str] = Field(description="The words searched for, after dropping filler words.")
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
