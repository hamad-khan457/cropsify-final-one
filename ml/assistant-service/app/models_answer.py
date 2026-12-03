"""Schemas for the answer endpoints: a grounded knowledge answer, a figures answer."""
from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, Field

Lang = Literal["en", "ur", "roman_ur"]


class Turn(BaseModel):
    role: Literal["user", "assistant"]
    content: str = Field(max_length=8000)


class ScanResult(BaseModel):
    """The farmer's photo scan, as the Node API read it from its own records."""
    label: str = Field(max_length=200, description="e.g. 'leaf rust on wheat' or 'healthy wheat'.")
    status: str = Field(max_length=40, description="'healthy' or the scan's diagnosis status.")
    disease: str | None = Field(None, max_length=200)
    confidence_pct: int = Field(ge=0, le=100)
    low_confidence: bool = False


class SearchFor(BaseModel):
    """A known search replacing the rewrite: a concluded diagnosis's cause."""
    query: str = Field(min_length=2, max_length=500)
    rewrites: list[str] = Field(default_factory=list, max_length=4)


class KnowledgeRequest(BaseModel):
    question: str = Field(min_length=1, max_length=2000)
    lang: Lang = "en"
    history: list[Turn] = Field(default_factory=list, max_length=16,
                                description="Earlier complete turns of the conversation, oldest first.")
    crop_hint: str | None = Field(None, max_length=40, description="The conversation's crop id, if any.")
    scan: ScanResult | None = None
    symptoms: bool = Field(False, description="The farmer describes symptoms (a diagnosis question).")
    likely: str | None = Field(None, max_length=200,
                               description="The cause the guided diagnosis concluded, in the reply language.")
    search_for: SearchFor | None = None


class Citation(BaseModel):
    """The snapshot the Node API stores with the answer (its stored, camelCase shape)."""
    n: int
    chunkId: str
    document: str
    title: str
    publisher: str | None = None
    country: str
    edition: str | None = None
    pageStart: int | None = None
    pageEnd: int | None = None
    section: str | None = None
    lang: str | None = None
    translated: bool = Field(False, description="The model read the passage's English translation; "
                                                "chunkId and the page are still the Urdu original's.")


class Usage(BaseModel):
    prompt: int | None = None
    completion: int | None = None


class KnowledgeAnswer(BaseModel):
    """The `done` event of POST /answer/knowledge."""
    content: str
    citations: list[Citation]
    warnings: list[str]
    rewrites: list[str]
    crops_named: list[str]
    model: str | None
    usage: Usage


class FiguresRequest(BaseModel):
    question: str = Field(min_length=1, max_length=2000)
    lang: Lang = "en"
    topic: str = Field(min_length=1, max_length=60, description="e.g. 'finances', 'market prices', 'farm'.")
    facts: list[str] = Field(min_length=1, max_length=60,
                             description="The farm's figures, from the Node API's records.")


class FiguresAnswer(BaseModel):
    content: str
    warnings: list[str]
    model: str | None
    usage: Usage
