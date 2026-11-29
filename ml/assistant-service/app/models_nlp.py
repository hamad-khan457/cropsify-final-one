"""Schemas for the assistant's language and intent classifier (app/services/nlp.py)."""
from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, Field

Intent = Literal["kb_question", "farm_status", "finance", "market_price", "diagnosis", "greeting",
                 "out_of_scope"]


class NlpClassifyRequest(BaseModel):
    text: str = Field(min_length=1, max_length=1000, description="One chat message, as typed.")


class NlpAlternative(BaseModel):
    intent: Intent
    confidence: float


class NlpModelInfo(BaseModel):
    rows: int = Field(description="Labelled examples it was trained on.")
    trained_at: str


class NlpClassifyResponse(BaseModel):
    intent: Intent
    confidence: float = Field(description="The model's probability for `intent`, 0-1.")
    low_confidence: bool = Field(description=(
        "Below 0.5: do not route on `intent`; treat the message as a knowledge-base question."))
    lang: Literal["ur", "roman_ur", "en"] = Field(description=(
        "ur: Urdu script (by the share of Arabic-script letters). roman_ur vs en: learnt."))
    features: Literal["text+embedding", "text"] = Field(description=(
        "text when the embedding model is unavailable: the weaker fallback classifier answered."))
    alternatives: list[NlpAlternative] = Field(description="The next two intents, most likely first.")
    crops: list[str] = Field(default_factory=list, description=(
        "Crop ids the message names, in English, Urdu or Roman Urdu (kb_crops)."))
    model: NlpModelInfo
