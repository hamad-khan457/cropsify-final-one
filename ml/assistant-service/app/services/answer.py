"""The RAG pipeline: rewrite, hybrid search, grounded prompt, model, rules in code.

    knowledge   rewrite the question into English and Urdu search queries (the earlier
                turns resolve "and its fertilizer?") - or, with ASSISTANT_REWRITE_V2,
                understand it: one English query, the crop id and the topic ids
                (contracts section 5) - search the knowledge base in
                process, answer from the numbered passages only (in the reply
                language's text: English twins for en / roman_ur), then: citations kept
                as snapshots of the original page, an uncited answer flagged, the
                safety line appended to anything about spraying. Streamed - or, with
                ASSISTANT_NUMBER_CHECK, generated whole, every number checked against
                the cited passages (number_check), and then sent as the same events.
                When no model can answer, the top passages are the answer, cited.
    figures     the farm's own figures (sent by the Node API), phrased by the model;
                if it states a number that is not among them, the figures themselves
                are the answer.

Routing, canned replies, the guided diagnosis and storing the turns stay in the Node
API, which owns the conversation and the user's records.
"""
from __future__ import annotations

import inspect
import logging
import re
from collections.abc import Iterator

from app import config
from app.crops import crop_ids
from app.db import get_engine
from app.services import kb_crops, kb_search, llm, number_check, prompts

log = logging.getLogger(__name__)

PASSAGES = 6
BROAD_PASSAGES = kb_search.MAX_BROAD   # a broad question: the best of each topic, two for heavy ones
ANSWER_MAX_TOKENS = 1200   # a full step-by-step guide runs past the default 700
BROAD_MAX_TOKENS = 1800
KEEP_AFTER_DROP = 0.5      # the number check drops sentences only while at least half the answer stays
REWRITE_HISTORY = 4
REWRITE_V2_MAX_TOKENS = 400   # the query, ids and a two- or three-sentence hypothetical passage


class KnowledgeUnavailable(RuntimeError):
    pass


def rewrite_or_raise(question: str, history: list[dict], crop_hint: str | None) -> list[str] | None:
    """The English and Urdu search phrasings of this turn (None if the model's JSON is
    unusable); a model that cannot be reached raises llm.LlmError."""
    messages = _rewrite_messages(prompts.rewrite_prompt(crop_hint=crop_hint), question, history)
    out = llm.chat(messages, purpose="rewrite", as_json=True, max_tokens=120, temperature=0)
    return prompts.parse_rewrite(out.text)


def rewrite(question: str, history: list[dict], crop_hint: str | None) -> list[str] | None:
    """The English and Urdu search phrasings of this turn, or None if the call fails."""
    try:
        return rewrite_or_raise(question, history, crop_hint)
    except llm.LlmError as err:
        log.error("rewrite failed, searching the question as asked: %s", err)
        return None


def _rewrite_messages(system: str, question: str, history: list[dict]) -> list[dict]:
    return [{"role": "system", "content": system},
            *({"role": m["role"], "content": m["content"][:500]} for m in history[-REWRITE_HISTORY:]),
            {"role": "user", "content": question}]


def understand_or_raise(question: str, history: list[dict], crop_hint: str | None,
                        named_crop: str | None = None) -> dict | None:
    """Rewrite v2: {"en", "crop", "topics", "is_broad", "hypothetical"} for this turn, validated
    (prompts.parse_rewrite_v2). Unusable JSON is asked for once more, then None (search the
    question as asked); a model that cannot be reached raises llm.LlmError.

    `hypothetical` is for HyDE only (ASSISTANT_USE_HYDE): it must never reach the answer
    prompt, the response or anything the Node API stores. `model` is the provider:model
    that understood it (for the evaluation cache; the search does not use it)."""
    ids = crop_ids()
    messages = _rewrite_messages(prompts.rewrite_prompt_v2(crop_ids=ids, crop_hint=crop_hint, named_crop=named_crop),
                                 question, history)
    for attempt in (1, 2):
        out = llm.chat(messages, purpose="rewrite", as_json=True, max_tokens=REWRITE_V2_MAX_TOKENS,
                       temperature=0)
        understood = prompts.parse_rewrite_v2(out.text, crop_ids=ids)
        if understood:
            return {**understood, "model": out.model}
        log.warning("rewrite v2 attempt %d from %s was not usable JSON", attempt, out.model)
        messages = [*messages, {"role": "assistant", "content": (out.text or "")[:1000]},
                    {"role": "user", "content": prompts.REWRITE_V2_RETRY}]
    return None


def understand(question: str, history: list[dict], crop_hint: str | None,
               named_crop: str | None = None) -> dict | None:
    """Rewrite v2, or None if the call fails or its JSON stays unusable."""
    try:
        return understand_or_raise(question, history, crop_hint, named_crop)
    except llm.LlmError as err:
        log.error("rewrite v2 failed, searching the question as asked: %s", err)
        return None


def v2_search_kwargs(understood: dict, question: str, scan_crops: list[str] | None = None) -> dict:
    """The v2 understanding as kb_search.search keyword arguments (contracts section 12):

    - rewrites: the English query (the search adds the glossary's Urdu keywords itself);
    - a photo scan's crops: the hard `crops` filter;
    - otherwise prefer_crops, a ranking preference (kb_search.preferred_crops): the crops the
      farmer's question names win; when it names none, the model's crop and the crops its
      English rewrite names, with those sharing its guides (rice);
    - topics (not "general"), is_broad, and the hypothetical passage only with
      ASSISTANT_USE_HYDE=1."""
    kwargs: dict = {"rewrites": [understood["en"]]}
    if scan_crops:
        kwargs["crops"] = list(scan_crops)
    else:
        crop = understood.get("crop")
        prefer = kb_search.preferred_crops([crop] if crop else [], [question, understood["en"]])
        if prefer:
            kwargs["prefer_crops"] = prefer
    topics = [t for t in understood.get("topics") or [] if t != prompts.GENERAL_TOPIC]
    if topics:
        kwargs["topics"] = topics
    if understood.get("is_broad"):
        kwargs["is_broad"] = True
    if understood.get("hypothetical") and config.flag("ASSISTANT_USE_HYDE"):
        kwargs["hypothetical"] = understood["hypothetical"]
    return kwargs


def v2_search_args(understood: dict, scan_crops: list[str] | None = None) -> tuple[list[str], list[str] | None]:
    """Deprecated - the Gate 1 mapping (the model's crop as a hard filter), kept only until
    scripts/eval_retrieval.py calls v2_search_kwargs. Remove then."""
    if scan_crops:
        return [understood["en"]], list(scan_crops)
    crop = understood.get("crop")
    return [understood["en"]], ([crop, *kb_crops.ALSO.get(crop, ())] if crop else None)


def _search_accepts() -> frozenset[str]:
    return frozenset(inspect.signature(kb_search.search).parameters)


def search(query: str, rewrites: list[str] | None, crops: list[str] | None = None, **extra) -> dict:
    """kb_search.search in process. `extra` (prefer_crops, topics, is_broad, hypothetical)
    is passed only as far as the search accepts it, so this works with a search that
    predates those arguments."""
    accepted = _search_accepts()
    unknown = sorted(k for k in extra if k not in accepted)
    if unknown:
        log.debug("search does not take %s yet; left out", ", ".join(unknown))
    extra = {k: v for k, v in extra.items() if k in accepted}
    limit = BROAD_PASSAGES if extra.get("is_broad") else PASSAGES
    try:
        with get_engine().connect() as conn:
            return kb_search.search(conn, query, rewrites=rewrites, crops=crops or None, limit=limit, **extra)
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
        # Rewrite v2: crop, topics and is_broad for the steps after search. The hypothetical
        # passage is kept apart, for HyDE only, and never put in the prompt or the result.
        self.understanding: dict | None = None
        self._hypothetical: str = ""
        self.is_broad = False
        self.result: dict | None = None
        # Read once per answer, so one answer never mixes two settings.
        self.finish_reason: str | None = None      # the model's, for the evaluation
        self.prompt_v2 = config.flag("ASSISTANT_PROMPT_V2")
        self.roman_from_urdu = config.flag("ASSISTANT_ROMAN_FROM_URDU")

    def prepare(self) -> None:
        req = self.req
        history = [t.model_dump() for t in req.history]
        # A photo scan names the crop ("healthy wheat") that "what about this crop?" does
        # not: the rewrite is told it and the search keeps to that crop's passages.
        scan_crops = kb_crops.detect(req.scan.label) if req.scan else []
        search_crops, extra = scan_crops, {}
        if req.search_for:
            query, rewrites = req.search_for.query, req.search_for.rewrites
        else:
            scan = req.scan
            query = f"{scan.disease or scan.label} {req.question}" if scan else req.question
            hint = scan_crops[0] if scan_crops else req.crop_hint
            if config.ASSISTANT_REWRITE_V2:
                rewrites, search_crops, extra = self._understand(query, history, hint, scan_crops)
            else:
                rewrites = rewrite(query, history, hint)
        found = search(query, rewrites, search_crops, **extra)
        self.hits = found.get("results") or []
        self.warnings = list(found.get("warnings") or [])
        self.rewrites = rewrites or []
        self.crops_named = found.get("crops_named") or []
        self._history = history

    def _understand(self, query: str, history: list[dict], hint: str | None,
                    scan_crops: list[str]) -> tuple[list[str] | None, list[str], dict]:
        # A crop the farmer's own words name (the glossary reads کماد, gandum, bajra) beats the
        # model's reading of them; a photo's crop beats both.
        named = kb_crops.detect(self.req.question)
        understood = understand(query, history, hint, None if scan_crops else (named[0] if named else None))
        if not understood:
            return None, scan_crops, {}
        if scan_crops:                       # the photo decides the crop; crop_hint only hints
            understood["crop"] = scan_crops[0]
        elif named and understood.get("crop") not in named:
            understood["crop"] = named[0]
        kwargs = v2_search_kwargs(understood, self.req.question, scan_crops)
        self._hypothetical = understood.pop("hypothetical", "")
        self.understanding = understood
        self.is_broad = bool(understood.get("is_broad"))
        rewrites = kwargs.pop("rewrites")
        return rewrites, kwargs.pop("crops", []), kwargs

    # ── the answer ─────────────────────────────────────────────────────────────

    def _messages(self, extra_system: str = "") -> list[dict]:
        req = self.req
        system = prompts.knowledge_prompt(
            lang=req.lang, hits=self.hits, warnings=self.warnings, diagnosis=req.symptoms,
            likely=req.likely, scan=req.scan.model_dump() if req.scan else None, is_broad=self.is_broad,
            v2=self.prompt_v2, roman_from_urdu=self.roman_from_urdu)
        return [{"role": "system", "content": system + extra_system}, *prompts.answer_history(self._history),
                {"role": "user", "content": req.question}]

    def tokens(self) -> Iterator[str]:
        req = self.req
        max_tokens = BROAD_MAX_TOKENS if self.is_broad else ANSWER_MAX_TOKENS
        out = llm.Completion()
        extra_warnings: list[str] = []
        try:
            if config.flag("ASSISTANT_NUMBER_CHECK"):
                # Nothing is sent until the numbers are checked; then the same token events.
                out, extra_warnings = self._checked(max_tokens)
                yield from _pieces(out.text.strip())
            else:
                yield from llm.stream(self._messages(), out, max_tokens=max_tokens)
        except llm.LlmError as err:
            if out.text:                     # part of the answer is on screen: report the error
                raise
            log.error("every model failed (%s): answering with the passages themselves", err)
            yield from self._extracts()
            return

        self.finish_reason = out.finish_reason
        cited = prompts.cited_numbers(out.text, len(self.hits))
        citations = [prompts.citation_of(self.hits[n - 1], n, req.lang, roman_from_urdu=self.roman_from_urdu)
                     for n in cited]
        warnings = [*self.warnings, *extra_warnings]
        if self.hits and not cited:
            warnings.append(prompts.UNCITED_WARNING)
        content = out.text.strip()
        content = yield from self._with_safety(content, cited)
        self.result = {"content": content, "citations": citations, "warnings": warnings,
                       "rewrites": self.rewrites, "crops_named": self.crops_named,
                       "model": out.model, "usage": out.usage}

    def _with_safety(self, content: str, cited: list[int]):
        """Yields the safety line's addition when spraying is involved; returns the content."""
        # The cited passages' own text: a neighbour joined to one (ASSISTANT_USE_EXPAND) that
        # mentions spraying does not make an answer about transplanting a spraying answer.
        own = (self.hits[n - 1].get("own_content") or self.hits[n - 1]["content"] for n in cited)
        if prompts.mentions_pesticides(content, *own):
            safe = prompts.with_safety(content, self.req.lang, force=True)
            if safe != content:
                yield safe[len(content):]
            return safe
        return content

    def _unsupported(self, text: str) -> list[number_check.Unsupported]:
        cited = prompts.cited_numbers(text, len(self.hits))
        # An answer that cites nothing is checked against everything the model was shown:
        # with an empty source every number would count as made up (Gate 2, the healthy-photo
        # answer). The labels of every shown passage go in too, so naming a plan's season
        # ("2023-24") read from a passage it did not cite is not a false alarm. The farmer's
        # own numbers ("my 5 acres") are not the model's claims either.
        checked = [self.hits[n - 1] for n in cited] or self.hits
        source = "\n\n".join([number_check.source_text(checked),
                              *(prompts.citation_label(h) for h in self.hits), self.req.question])
        return number_check.unsupported(text, source)

    def _checked(self, max_tokens: int) -> tuple[llm.Completion, list[str]]:
        """C4: generate, check every number against the cited passages, regenerate once with a
        stricter instruction, and then drop what is still unsupported (or, if that would leave
        nothing, keep it with a visible warning). A model failure raises llm.LlmError only
        when there is no answer at all."""
        first = llm.chat(self._messages(), max_tokens=max_tokens)
        first.text = prompts.normalize_citations(first.text)
        bad = self._unsupported(first.text)
        if not bad:
            return first, []
        _log_unsupported(1, first.model, bad)
        numbers = list(dict.fromkeys(n for u in bad for n in u.numbers))
        try:
            second = llm.chat(self._messages(prompts.stricter_numbers(numbers)), max_tokens=max_tokens)
        except llm.LlmError as err:
            log.error("number check: the stricter answer failed (%s); keeping the first, checked", err)
            second = None
        if second is not None:
            second.text = prompts.normalize_citations(second.text)
            second.usage = _add_usage(first.usage, second.usage)
            bad2 = self._unsupported(second.text)
            if not bad2:
                return second, []
            _log_unsupported(2, second.model, bad2)
            final, bad = second, bad2
        else:
            final = first
        kept = number_check.drop(final.text, bad)
        # Dropping is for the odd sentence. When it would take most of the answer, what is left
        # is an introduction with nothing after it (Gate 2): keep the answer, say it is unchecked.
        if number_check.has_words(kept) and len(kept) >= KEEP_AFTER_DROP * len(final.text):
            final.text = kept
            return final, [prompts.NUMBERS_REMOVED_WARNING]
        return final, [prompts.NUMBERS_UNCHECKED_WARNING]

    def _extracts(self) -> Iterator[str]:
        """C5: every model failed - the top passages, as short cited extracts, are the answer."""
        req = self.req
        content, cited = prompts.extracts_answer(self.hits, req.lang)
        yield from _pieces(content)
        content = yield from self._with_safety(content, cited)
        self.result = {"content": content,
                       "citations": [prompts.citation_of(self.hits[n - 1], n, req.lang) for n in cited],
                       "warnings": [*self.warnings, prompts.MODELS_FAILED_WARNING],
                       "rewrites": self.rewrites, "crops_named": self.crops_named,
                       "model": None, "usage": {"prompt": None, "completion": None}}


def _pieces(text: str) -> list[str]:
    """A whole text as token events: word by word, joined back exactly."""
    return re.findall(r"\s*\S+\s*", text) if text else []


def _add_usage(a: dict, b: dict) -> dict:
    def add(x, y):
        return x + y if isinstance(x, int) and isinstance(y, int) else (y if x is None else x)
    return {k: add(a.get(k), b.get(k)) for k in ("prompt", "completion")}


def _log_unsupported(attempt: int, model: str | None, bad: list[number_check.Unsupported]) -> None:
    for u in bad:
        log.warning("number check failed (answer %d, %s): %s not in the cited passages - %r",
                    attempt, model, ", ".join(u.numbers), u.sentence[:200])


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
