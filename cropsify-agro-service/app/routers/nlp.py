"""The assistant's language and intent classifier (SRS M9 FE-1).

Read-only and stateless: one message in, its language and intent out. Like /kb, it
takes no token - the service is reachable only from the Node gateway.
"""
from __future__ import annotations

from fastapi import APIRouter, HTTPException

from app.models_nlp import NlpClassifyRequest, NlpClassifyResponse
from app.services import nlp

router = APIRouter(prefix="/nlp", tags=["assistant nlp"])


@router.post("/classify", response_model=NlpClassifyResponse,
             summary="A chat message's language (ur / roman_ur / en) and intent, with confidence")
def classify(req: NlpClassifyRequest):
    if not req.text.strip():
        raise HTTPException(422, "text is empty")
    return nlp.classify(req.text)
