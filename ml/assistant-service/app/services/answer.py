"""The RAG pipeline: rewrite, hybrid search, grounded prompt, model, rules in code.

    knowledge   rewrite the question into English and Urdu search queries (the earlier
                turns resolve "and its fertilizer?"), search the knowledge base in
                process, answer from the numbered passages only, then: citations kept
                as snapshots, an uncited answer flagged, the safety line appended to
                anything about spraying. Streamed.
    figures     the farm's own figures (sent by the Node API), phrased by the model;
                if it states a number that is not among them, the figures themselves
                are the answer.

Routing, canned replies, the guided diagnosis and storing the turns stay in the Node
API, which owns the conversation and the user's records.
"""
from __future__ import annotations

import logging
from collections.abc import Iterator

from app.db import get_engine
from app.services import kb_crops, kb_search, llm, prompts

log = logging.getLogger(__name__)

PASSAGES = 6
ANSWER_MAX_TOKENS = 1200   # a full step-by-step guide runs past the default 700
REWRITE_HISTORY = 4


class KnowledgeUnavailable(RuntimeError):
    pass


def rewrite_or_raise(question: str, history: list[dict], crop_hint: str | None) -> list[str] | None:
    """The English and Urdu search phrasings of this turn (None if the model's JSON is
    unusable); a model that cannot be reached raises llm.LlmError."""
    messages = [{"role": "system", "content": prompts.rewrite_prompt(crop_hint=crop_hint)},
                *({"role": m["role"], "content": m["content"][:500]} for m in history[-REWRITE_HISTORY:]),
                {"role": "user", "content": question}]
    out = llm.chat(messages, purpose="rewrite", as_json=True, max_tokens=120, temperature=0)
    return prompts.parse_rewrite(out.text)


def rewrite(question: str, history: list[dict], crop_hint: str | None) -> list[str] | None:
    """The English and Urdu search phrasings of this turn, or None if the call fails."""
    try:
        return rewrite_or_raise(question, history, crop_hint)
    except llm.LlmError as err:
        log.error("rewrite failed, searching the question as asked: %s", err)
        return None


def search(query: str, rewrites: list[str] | None, crops: list[str] | None = None) -> dict:
    try:
        with get_engine().connect() as conn:
            return kb_search.search(conn, query, rewrites=rewrites, crops=crops or None, limit=PASSAGES)
    except kb_search.EmptyQuery:
        return {"results": [], "warnings": [], "crops_named": []}    # only filler words
    except Exception as exc:  # noqa: BLE001 - any database failure is "unavailable"
        log.exception("knowledge base search failed")
        raise KnowledgeUnavailable("The knowledge base is unavailable. Please try again shortly.") from exc


class KnowledgeTurn:
    """One knowledge answer. `prepare()` does the rewrite and search (errors here are
    plain HTTP errors); `tokens()` then streams the answer and leaves the result in
    `result`."""

    def __init__(self, req):
        self.req = req
        self.hits: list[dict] = []
        self.warnings: list[str] = []
        self.rewrites: list[str] = []
        self.crops_named: list[str] = []
        self.result: dict | None = None

    def prepare(self) -> None:
        req = self.req
        history = [t.model_dump() for t in req.history]
        # A photo scan names the crop ("healthy wheat") that "what about this crop?" does
        # not: the rewrite is told it and the search keeps to that crop's passages.
        scan_crops = kb_crops.detect(req.scan.label) if req.scan else []
        if req.search_for:
            query, rewrites = req.search_for.query, req.search_for.rewrites
        else:
            scan = req.scan
            query = f"{scan.disease or scan.label} {req.question}" if scan else req.question
            rewrites = rewrite(query, history, scan_crops[0] if scan_crops else req.crop_hint)
        found = search(query, rewrites, scan_crops)
        self.hits = found.get("results") or []
        self.warnings = list(found.get("warnings") or [])
        self.rewrites = rewrites or []
        self.crops_named = found.get("crops_named") or []
        self._history = history

    def tokens(self) -> Iterator[str]:
        req = self.req
        system = prompts.knowledge_prompt(
            lang=req.lang, hits=self.hits, warnings=self.warnings, diagnosis=req.symptoms,
            likely=req.likely, scan=req.scan.model_dump() if req.scan else None)
        messages = [{"role": "system", "content": system}, *self._history,
                    {"role": "user", "content": req.question}]
        out = llm.Completion()
        yield from llm.stream(messages, out, max_tokens=ANSWER_MAX_TOKENS)

        cited = prompts.cited_numbers(out.text, len(self.hits))
        citations = [prompts.citation_of(self.hits[n - 1], n) for n in cited]
        warnings = list(self.warnings)
        if self.hits and not cited:
            warnings.append(prompts.UNCITED_WARNING)
        content = out.text.strip()
        if prompts.mentions_pesticides(out.text, *(self.hits[n - 1]["content"] for n in cited)):
            safe = prompts.with_safety(content, req.lang, force=True)
            if safe != content:
                yield safe[len(content):]
            content = safe
        self.result = {"content": content, "citations": citations, "warnings": warnings,
                       "rewrites": self.rewrites, "crops_named": self.crops_named,
                       "model": out.model, "usage": out.usage}


def figures(req) -> dict:
    """The farm's figures phrased by the model; replaced by the figures if it changed a number.
    Checked before it is shown, so not streamed."""
    messages = [{"role": "system", "content": prompts.facts_prompt(lang=req.lang, facts=req.facts,
                                                                   topic=req.topic)},
                {"role": "user", "content": req.question}]
    out = llm.chat(messages, max_tokens=400)
    faithful = prompts.numbers_are_from_facts(out.text, req.facts)
    content = out.text.strip() if faithful else "\n".join(f"• {f}" for f in req.facts)
    return {"content": content, "model": out.model, "usage": out.usage,
            "warnings": [] if faithful else [prompts.FIGURES_WARNING]}
