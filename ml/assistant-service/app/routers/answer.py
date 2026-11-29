"""Answers: grounded in the knowledge base (streamed), or in the farm's own figures.

POST /answer/knowledge answers as server-sent events:

    event: token   data: {"text": "..."}            the answer as it is written
    event: done    data: KnowledgeAnswer            the whole answer, after the rules
    event: error   data: {"message", "code", "status"}   the model failed mid-answer

The rewrite and search run before the stream opens, so a knowledge base that is down
is a plain 503. A language model that is not configured is a 503 before the stream too.
"""
from __future__ import annotations

import json
import logging

from fastapi import APIRouter, HTTPException
from fastapi.responses import StreamingResponse

from app.models_answer import FiguresAnswer, FiguresRequest, KnowledgeAnswer, KnowledgeRequest
from app.services import answer as svc
from app.services import llm

router = APIRouter(prefix="/answer", tags=["answers"])
log = logging.getLogger(__name__)


def _llm_http_error(err: llm.LlmError) -> HTTPException:
    return HTTPException(err.status, {"message": str(err), "code": err.code})


def _event(name: str, data: dict) -> str:
    return f"event: {name}\ndata: {json.dumps(data, ensure_ascii=False)}\n\n"


def _require_llm() -> None:
    if not llm.configured():
        raise HTTPException(503, {"message": "The assistant is not configured yet.",
                                  "code": "LLM_NOT_CONFIGURED"})


@router.post("/knowledge", summary="A cited answer from the knowledge base, streamed as SSE",
             responses={200: {"content": {"text/event-stream": {}},
                              "description": "token events, then done (KnowledgeAnswer) or error"}})
def knowledge(req: KnowledgeRequest):
    _require_llm()
    turn = svc.KnowledgeTurn(req)
    try:
        turn.prepare()
    except svc.KnowledgeUnavailable as exc:
        raise HTTPException(503, {"message": str(exc), "code": "KB_UNAVAILABLE"}) from exc

    def events():
        try:
            for piece in turn.tokens():
                yield _event("token", {"text": piece})
        except llm.LlmError as err:
            yield _event("error", {"message": str(err), "code": err.code, "status": err.status})
            return
        except Exception:  # noqa: BLE001 - the stream is open: report, do not crash it
            log.exception("knowledge answer failed")
            yield _event("error", {"message": "The assistant could not answer.", "code": "ANSWER_FAILED",
                                   "status": 500})
            return
        yield _event("done", KnowledgeAnswer(**turn.result).model_dump())

    return StreamingResponse(events(), media_type="text/event-stream",
                             headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"})


@router.post("/figures", response_model=FiguresAnswer,
             summary="The farm's own figures phrased in the reply language, every number checked")
def figures(req: FiguresRequest):
    _require_llm()
    try:
        return svc.figures(req)
    except llm.LlmError as err:
        raise _llm_http_error(err) from err
