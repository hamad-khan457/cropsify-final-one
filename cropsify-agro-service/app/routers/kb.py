"""The assistant's knowledge base: search passages, list sources, fetch one passage.

Read-only. Passages are loaded from data/knowledge_base by scripts/load_knowledge_base.py;
nothing here can change one. Like /crops and /prices, these reads take no token: the
service is reachable only from the Node gateway.
"""
from __future__ import annotations

import re

from fastapi import APIRouter, Depends, HTTPException

from app.data_loader import Store, get_store
from app.db import get_engine
from app.models_kb import KbChunk, KbDocuments, KbSearchRequest, KbSearchResponse
from app.services import kb_search as svc

router = APIRouter(prefix="/kb", tags=["knowledge base"])
COUNTRY = re.compile(r"^[A-Z]{2}$")


@router.post("/search", response_model=KbSearchResponse,
             summary="Passages answering a question, each with its source and page")
def search(req: KbSearchRequest, store: Store = Depends(get_store)):
    unknown = sorted(set(req.crops or []) - set(store.crops))
    if unknown:
        raise HTTPException(422, f"unknown crop id(s): {', '.join(unknown)}")
    bad = [c for c in req.countries if not COUNTRY.match(c)]
    if bad:
        raise HTTPException(422, f"countries must be two-letter codes such as PK: {', '.join(bad)}")
    try:
        with get_engine().connect() as conn:
            return svc.search(conn, req.query, rewrites=req.rewrites, crops=req.crops, lang=req.lang,
                              doc_types=req.doc_types, countries=req.countries, mode=req.mode,
                              limit=req.limit)
    except svc.EmptyQuery as exc:
        raise HTTPException(422, str(exc)) from exc


@router.get("/documents", response_model=KbDocuments,
            summary="Every source, with how many of its pages could be read and why not")
def documents():
    with get_engine().connect() as conn:
        return svc.documents(conn)


@router.get("/chunks/{chunk_id}", response_model=KbChunk, summary="One passage, for a citation")
def chunk(chunk_id: str):
    with get_engine().connect() as conn:
        row = svc.chunk(conn, chunk_id)
    if row is None:
        raise HTTPException(404, f"unknown passage '{chunk_id}'")
    return row
