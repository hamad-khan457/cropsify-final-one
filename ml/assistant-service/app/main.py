"""Cropsify assistant service (SRS Module 9): the NLP and RAG microservice.

One job: answer a farmer's chat message.
  - /nlp/classify      the message's language (ur / roman_ur / en) and intent
  - /kb/*              hybrid search over the agriculture knowledge base (words + meaning)
  - /answer/knowledge  rewrite -> search -> grounded, cited answer, streamed
  - /answer/figures    the farm's own figures in the farmer's language, numbers checked
  - /agent/step        one round of the autonomous farm agent: its next tool calls, checked

It owns its own database (cropsify_assistant: the knowledge base) and the language
model connection (OpenRouter, or a self-hosted Ollama). The Node API, its only caller,
owns users, conversations and farm records; every /api/v1 call needs its service token.
"""
from __future__ import annotations

import logging
import threading
from contextlib import asynccontextmanager

from fastapi import Depends, FastAPI

from app import config
from app.auth import require_service_token
from app.request_id import RequestIdMiddleware, configure_logging
from app.routers import agent, answer, health, kb, nlp
from app.services import kb_embed, kb_rerank, kb_search, llm

configure_logging()
log = logging.getLogger(config.SERVICE_NAME)


@asynccontextmanager
async def lifespan(app: FastAPI):
    status = llm.status()
    log.info("%s %s ready - language model %s (%s)%s", config.SERVICE_NAME, config.SERVICE_VERSION,
             status["model"], status["provider"], "" if status["configured"] else ", NOT CONFIGURED")
    if not config.SERVICE_TOKEN:
        log.warning("ASSISTANT_SERVICE_TOKEN is not set: every /api/v1 call will be refused")
    # Load the embedding model now, off the request path, not on the first question
    # (a search arriving meanwhile waits for it).
    if config.KB_EMBED_WARMUP:
        threading.Thread(target=_warm_embeddings, name="kb-embed-warmup", daemon=True).start()
    yield


def _warm_embeddings() -> None:
    try:
        kb_embed.encoder()
    except kb_embed.EmbeddingsUnavailable:
        pass  # logged by kb_embed; search stays full-text
    if config.flag(kb_search.RERANK_FLAG):
        try:
            kb_rerank.reranker()
        except kb_rerank.RerankUnavailable:
            pass  # logged by kb_rerank; search keeps the fused order


app = FastAPI(
    title="Cropsify Assistant Service",
    description=__doc__,
    version=config.SERVICE_VERSION,
    lifespan=lifespan,
    docs_url="/docs",
    redoc_url=None,
)
app.add_middleware(RequestIdMiddleware)

app.include_router(health.router)
protected = [Depends(require_service_token)]
for module in (nlp, kb, answer, agent):
    app.include_router(module.router, prefix=config.API_PREFIX, dependencies=protected)
