"""The assistant's language model: a chain of providers per purpose, or OpenRouter / Ollama.

Every provider speaks the OpenAI chat-completions protocol, so one streaming client serves all:

    ASSISTANT_<PURPOSE>_CHAIN  per purpose (rewrite, answer, translate, agent), comma-separated
                             `provider:model` links tried in order while no text has been
                             written: gemini (GEMINI_API_KEY), groq (GROQ_API_KEY), openrouter
                             (OPENROUTER_API_KEY), ollama. A link whose key is empty is skipped.
    no chain for a purpose   the older settings below, unchanged:
    LLM_PROVIDER=openrouter  OPENROUTER_API_KEY, ASSISTANT_MODEL (default openrouter/auto),
                             ASSISTANT_FALLBACK_MODEL tried once if the first model fails
                             before any text arrives, ASSISTANT_REWRITE_MODEL for the cheap
                             search-rewrite call (default the fallback, else the main model)
    LLM_PROVIDER=ollama      OLLAMA_URL, OLLAMA_MODEL (default qwen2.5:7b) in the `ollama`
                             container (compose profile `llm`); falls back to OpenRouter
                             when it fails and a key is set
    LLM_PROVIDER=fake        deterministic answers built from what it was given (tests); wins
                             over any chain
    LLM_PROVIDER=bridge      no external model and no key: every request is written as JSON to
                             LLM_BRIDGE_DIR and the reply is read from a file written next to it
                             (by a person, or a Claude Code subagent acting as the model:
                             scripts/llm_bridge.py). For testing the farm agent without API
                             credits; never for production. Wins over any chain.

Tool calling (the farm agent, purpose "agent"): `tools` / `tool_choice` are sent as the
OpenAI protocol defines them; the calls the model makes come back joined and parsed in
`Completion.tool_calls`, each {"id", "name", "arguments", "raw_arguments", "parse_error",
"extra_content"}. `extra_content` is opaque (Gemini 3 puts its thought signature there) and must
be sent back with the call in the next round.

Only what the caller puts in `messages` leaves the service: the question, retrieved
passages and farm figures - never a user's CNIC, phone or email. No key is ever logged
or returned.
"""
from __future__ import annotations

import json
import logging
import os
import re
import time
import uuid
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from pathlib import Path

import httpx

from app import config
from app.request_id import HEADER as REQUEST_ID_HEADER, current as current_request_id

log = logging.getLogger(__name__)

PURPOSES = ("rewrite", "answer", "translate", "agent")
# Groq sits behind Cloudflare, which answers Python's default User-Agent with HTTP 403
# "error code: 1010". Sent to every provider.
USER_AGENT = "cropsify-assistant/1.0"
# Tests replace this with an httpx.MockTransport: no test reaches a real provider.
_TRANSPORT: httpx.BaseTransport | None = None


class LlmError(RuntimeError):
    """A failed call. `status` is what the API answers with; `retryable` whether another
    model may be tried (nothing has been shown to the user yet).

    For offline scripts, without parsing log lines: `provider_status` is the HTTP
    status the provider answered (None for a timeout, a network error or an error event),
    `detail` the start of its error body (never a key), `link` the "provider:model" that
    failed - for the last link tried when a whole chain failed."""

    def __init__(self, message: str, *, status: int = 502, code: str = "LLM_FAILED",
                 retryable: bool = False, provider_status: int | None = None, detail: str = "",
                 link: str | None = None):
        super().__init__(message)
        self.status, self.code, self.retryable = status, code, retryable
        self.provider_status, self.detail, self.link = provider_status, detail, link


@dataclass
class Completion:
    text: str = ""
    model: str | None = None
    usage: dict = field(default_factory=lambda: {"prompt": None, "completion": None})
    latency_ms: int | None = None
    finish_reason: str | None = None    # "stop", "tool_calls", or "length" when max_tokens cut it off
    tool_calls: list[dict] = field(default_factory=list)   # see the module docstring


def _written(out: Completion) -> bool:
    """Something reached the caller (text, or the start of a tool call): no other model may
    be tried, because its answer would not continue this one."""
    return bool(out.text) or bool(out.tool_calls)


class _ToolCallJoiner:
    """Joins streamed `delta.tool_calls` pieces. OpenAI, Groq and OpenRouter send the id and the
    name in the first piece of each call and the arguments in pieces after it, keyed by `index`;
    Gemini sends each call whole and may leave `index` out."""

    def __init__(self):
        self.slots: list[dict] = []

    def add(self, pieces: list) -> bool:
        added = False
        for n, piece in enumerate(pieces or []):
            if not isinstance(piece, dict):
                continue
            slot = self._slot(piece, n)
            fn = piece.get("function") or {}
            if piece.get("id"):
                slot["id"] = piece["id"]
            if fn.get("name") and not slot["name"]:     # sent once, in the call's first piece
                slot["name"] = fn["name"]
            if isinstance(fn.get("arguments"), str):
                slot["arguments"] += fn["arguments"]
            elif isinstance(fn.get("arguments"), dict):      # some providers send an object
                slot["arguments"] += json.dumps(fn["arguments"], ensure_ascii=False)
            if piece.get("extra_content"):
                slot["extra_content"] = piece["extra_content"]
            added = True
        return added

    def _slot(self, piece: dict, n: int) -> dict:
        index = piece.get("index")
        if index is None:
            known = next((s for s in self.slots if piece.get("id") and s["id"] == piece["id"]), None)
            if known:
                return known
            index = len(self.slots) if piece.get("id") or not self.slots else len(self.slots) - 1
        while len(self.slots) <= index:
            self.slots.append({"id": "", "name": "", "arguments": "", "extra_content": None})
        return self.slots[index]

    def calls(self) -> list[dict]:
        return [finish_tool_call(s, i) for i, s in enumerate(self.slots) if s["name"] or s["arguments"]]


def finish_tool_call(slot: dict, i: int = 0) -> dict:
    """One joined call with its arguments parsed. Arguments that are not a JSON object are kept
    raw with `parse_error` set, so the caller can ask the model to repair them."""
    raw = slot.get("arguments")
    if isinstance(raw, dict):
        raw = json.dumps(raw, ensure_ascii=False)
    raw = raw or ""
    try:
        parsed = json.loads(raw) if raw.strip() else {}
    except ValueError:
        parsed = None
    ok = isinstance(parsed, dict)
    return {"id": slot.get("id") or f"call_{i + 1}", "name": (slot.get("name") or "").strip(),
            "arguments": parsed if ok else {}, "raw_arguments": raw, "parse_error": not ok,
            "extra_content": slot.get("extra_content")}


# Reasoning ("thinking") models write their thinking from the same max_tokens as the answer.
# They get this many tokens more, so the thinking cannot leave the answer cut off mid-sentence
# (Gemini 3.5 Flash-Lite did, in a third of the answer-quality check). Only a ceiling: tokens
# not used are not paid for.
REASONING_ALLOWANCE = 2048
# OpenRouter models that refused `reasoning: {enabled: false}` ("Reasoning is mandatory for
# this endpoint"), learnt from the refusal: they are sent low-effort reasoning from then on.
_REASONING_REQUIRED: set[tuple[str, str]] = set()
_REASONING_MANDATORY = "reasoning is mandatory"


@dataclass(frozen=True)
class _Attempt:
    provider: str       # gemini | groq | openrouter | ollama
    model: str
    chained: bool = False   # from an ASSISTANT_*_CHAIN: named "provider:model"

    @property
    def name(self) -> str:
        """How the model is reported in Completion.model and the logs."""
        if self.chained:
            return f"{self.provider}:{self.model}"
        return self.model if self.provider == "openrouter" else f"ollama/{self.model}"


def provider() -> str:
    known = {"openrouter", "ollama", "fake", "bridge"}
    return config.LLM_PROVIDER if config.LLM_PROVIDER in known else "openrouter"


def _has_key() -> bool:
    return bool(config.OPENROUTER_API_KEY.strip())


def _key(provider_name: str) -> str:
    return {"gemini": config.GEMINI_API_KEY, "groq": config.GROQ_API_KEY,
            "openrouter": config.OPENROUTER_API_KEY}.get(provider_name, "").strip()


def _usable(attempt: _Attempt) -> bool:
    return attempt.provider == "ollama" or bool(_key(attempt.provider))


# ---------------------------------------------------------------------------
# Which models to try, in order
# ---------------------------------------------------------------------------

CHAIN_PROVIDERS = {"gemini", "groq", "openrouter", "ollama"}


def _chain_setting(purpose: str) -> str:
    name = purpose if purpose in PURPOSES else "answer"
    return (getattr(config, f"ASSISTANT_{name.upper()}_CHAIN", "") or "").strip()


def parse_chain(value: str) -> list[_Attempt]:
    """`gemini:gemini-3.5-flash-lite,groq:openai/gpt-oss-120b` -> the links, in order. The
    provider is before the first colon (Ollama tags keep theirs); unknown providers are
    dropped with a warning."""
    links = []
    for part in (value or "").split(","):
        part = part.strip()
        if not part:
            continue
        name, _, model = part.partition(":")
        name, model = name.strip().lower(), model.strip()
        if name not in CHAIN_PROVIDERS or not model:
            log.warning("ignoring model chain link %r: expected provider:model with provider one of %s",
                        part, ", ".join(sorted(CHAIN_PROVIDERS)))
            continue
        attempt = _Attempt(name, model, chained=True)
        if attempt not in links:
            links.append(attempt)
    return links


def _openrouter_chain(purpose: str) -> list[_Attempt]:
    main = config.ASSISTANT_MODEL or "openrouter/auto"
    fallback = config.ASSISTANT_FALLBACK_MODEL or None
    if purpose == "rewrite":
        first, second = config.ASSISTANT_REWRITE_MODEL or fallback or main, main
    else:
        first, second = main, fallback
    models = [first] + ([second] if second and second != first else [])
    return [_Attempt("openrouter", m) for m in models]


def _legacy_chain(purpose: str) -> list[_Attempt]:
    if provider() == "ollama":
        return [_Attempt("ollama", config.OLLAMA_MODEL)] + (_openrouter_chain(purpose)[:1] if _has_key() else [])
    return _openrouter_chain(purpose)


def _configured_chain(purpose: str) -> list[_Attempt] | None:
    """The purpose's ASSISTANT_*_CHAIN links (with or without keys), or None when it is unset."""
    setting = _chain_setting(purpose)
    return parse_chain(setting) if setting else None


def _chain(purpose: str) -> list[_Attempt]:
    """The links that can be tried for this purpose: keyless providers left out."""
    links = _configured_chain(purpose)
    if links is None:
        return [a for a in _legacy_chain(purpose) if _usable(a)]
    usable = [a for a in links if _usable(a)]
    skipped = [a.name for a in links if not _usable(a)]
    if skipped:
        log.debug("%s chain: no key for %s, skipped", purpose, ", ".join(skipped))
    return usable


def configured(purpose: str = "answer") -> bool:
    if provider() in ("fake", "bridge"):
        return True
    if _configured_chain(purpose) is not None:
        return bool(_chain(purpose))
    p = provider()
    return p == "ollama" or _has_key()


def status() -> dict:
    """For /health: which model would answer, never a key. `chains` lists, for each purpose
    with a chain set, the links that have a key (in order) and those skipped for lack of one."""
    p = provider()
    if p in ("fake", "bridge"):
        return {"provider": p, "configured": True, "model": _bridge_model() if p == "bridge" else "fake",
                "fallback": None}
    chains = {}
    for purpose in PURPOSES:
        links = _configured_chain(purpose)
        if links is not None:
            chains[purpose] = {"links": [a.name for a in links if _usable(a)],
                               "skipped": [a.name for a in links if not _usable(a)]}
    if "answer" in chains:
        usable = _chain("answer")
        first = (usable or _configured_chain("answer") or [None])[0]
        out = {"provider": first.provider if first else "none", "configured": bool(usable),
               "model": first.name if first else None,
               "fallback": usable[1].name if len(usable) > 1 else None}
    else:
        model = config.OLLAMA_MODEL if p == "ollama" else config.ASSISTANT_MODEL
        out = {"provider": p, "configured": configured(), "model": model,
               "fallback": "openrouter" if p == "ollama" and _has_key() else (config.ASSISTANT_FALLBACK_MODEL or None)}
    if chains:
        out["chains"] = chains
    return out


# ---------------------------------------------------------------------------
# The fake: answers from what it was given, so tests can assert on the pipeline
# ---------------------------------------------------------------------------

Responder = Callable[[list[dict], bool], "str | dict"]
_fake_responder: Responder | None = None
# Every request the fake received ({"messages", "tools", "tool_choice", "purpose"}), so tests
# can assert on what would have been sent. Cleared by set_fake_responder.
fake_requests: list[dict] = []


def set_fake_responder(fn: Responder | None) -> None:
    """Replace the fake's answer (tests). `fn(messages, json)` returns a string, or a dict
    {"text": ..., "tool_calls": [{"name", "arguments" (dict or JSON string), "id"?}]} to make
    tool calls. With none set, the fake cites the first passage it was shown, or says it has none."""
    global _fake_responder
    _fake_responder = fn
    fake_requests.clear()


def _default_fake(messages: list[dict], as_json: bool) -> str:
    last = messages[-1]["content"] if messages else ""
    if as_json:
        return json.dumps({"en": last, "ur": last}, ensure_ascii=False)
    system = next((m["content"] for m in messages if m["role"] == "system"), "")
    return ("According to the guide, follow the recommended practice [1]." if "[1]" in system
            else "The knowledge base does not cover this.")


def _fake_stream(messages: list[dict], as_json: bool, out: Completion, *, tools=None, tool_choice=None,
                 purpose: str = "answer") -> Iterator[str]:
    fake_requests.append({"messages": messages, "tools": tools, "tool_choice": tool_choice, "purpose": purpose})
    reply = (_fake_responder or _default_fake)(messages, as_json)
    out.model, out.usage, out.latency_ms = "fake", {"prompt": 0, "completion": 0}, 0
    calls = []
    if isinstance(reply, dict):
        calls = reply.get("tool_calls") or []
        reply = reply.get("text") or ""
    out.tool_calls = [finish_tool_call(c, i) for i, c in enumerate(calls)]
    out.finish_reason = "tool_calls" if out.tool_calls else "stop"
    for piece in re.findall(r"\S+\s*", reply):
        out.text += piece
        yield piece


# ---------------------------------------------------------------------------
# The bridge: the model is whoever answers the request files (LLM_PROVIDER=bridge)
# ---------------------------------------------------------------------------

def _bridge_dir() -> Path:
    return Path(os.getenv("LLM_BRIDGE_DIR", "/tmp/llm-bridge"))


def _bridge_model() -> str:
    return f"bridge:{os.getenv('LLM_BRIDGE_MODEL', 'subagent')}"


def _bridge_reply(messages: list[dict], as_json: bool, *, tools, tool_choice, purpose: str,
                  max_tokens: int) -> str | dict:
    """Write the request as req-<id>.json and wait for res-<id>.json: a string, or
    {"text", "tool_calls": [{"name", "arguments"}]} as the fake responder returns. A reply file
    {"error": "..."} fails the call as a provider error would. Files are written whole (a
    temporary name, then renamed), so neither side reads half a file."""
    folder = _bridge_dir()
    folder.mkdir(parents=True, exist_ok=True)
    rid = f"{time.strftime('%Y%m%d-%H%M%S')}-{uuid.uuid4().hex[:6]}"
    request = {"id": rid, "purpose": purpose, "as_json": as_json, "max_tokens": max_tokens,
               "tool_choice": tool_choice, "tools": tools or [], "messages": messages}
    tmp = folder / f".req-{rid}.tmp"
    tmp.write_text(json.dumps(request, ensure_ascii=False, indent=1), encoding="utf-8")
    tmp.replace(folder / f"req-{rid}.json")
    answer = folder / f"res-{rid}.json"
    deadline = time.monotonic() + float(os.getenv("LLM_BRIDGE_TIMEOUT_S", "900"))
    log.info("bridge: %s request %s waiting for a reply", purpose, rid)
    while not answer.exists():
        if time.monotonic() > deadline:
            raise LlmError("The bridge model did not answer in time.", status=502, retryable=False,
                           link=_bridge_model())
        time.sleep(0.25)
    reply = json.loads(answer.read_text(encoding="utf-8"))
    if isinstance(reply, dict) and reply.get("error"):
        raise LlmError(f"The bridge model failed: {reply['error']}", status=502, link=_bridge_model())
    return reply


def _bridge_stream(messages: list[dict], as_json: bool, out: Completion, *, tools=None, tool_choice=None,
                   purpose: str = "answer", max_tokens: int = 700) -> Iterator[str]:
    started = time.monotonic()
    reply = _bridge_reply(messages, as_json, tools=tools, tool_choice=tool_choice, purpose=purpose,
                          max_tokens=max_tokens)
    calls = []
    if isinstance(reply, dict):
        calls = reply.get("tool_calls") or []
        reply = reply.get("text") or ""
    out.model, out.usage = _bridge_model(), {"prompt": None, "completion": None}
    out.tool_calls = [finish_tool_call(c, i) for i, c in enumerate(calls)] if tools else []
    out.finish_reason = "tool_calls" if out.tool_calls else "stop"
    for piece in re.findall(r"\S+\s*", reply):
        out.text += piece
        yield piece
    out.latency_ms = round((time.monotonic() - started) * 1000)


# ---------------------------------------------------------------------------
# OpenAI-compatible streaming (Gemini, Groq, OpenRouter, Ollama)
# ---------------------------------------------------------------------------

def _endpoint(attempt: _Attempt) -> tuple[str, dict]:
    headers = {"Content-Type": "application/json", "User-Agent": USER_AGENT}
    rid = current_request_id.get()
    if rid and rid != "-":
        headers[REQUEST_ID_HEADER] = rid
    if attempt.provider == "ollama":
        return f"{config.OLLAMA_URL}/v1/chat/completions", headers
    headers["Authorization"] = f"Bearer {_key(attempt.provider)}"
    if attempt.provider == "gemini":
        return f"{config.GEMINI_BASE_URL}/chat/completions", headers
    if attempt.provider == "groq":
        return f"{config.GROQ_BASE_URL}/chat/completions", headers
    headers["X-Title"] = "Cropsify"
    return f"{config.OPENROUTER_BASE_URL}/chat/completions", headers


def _body(attempt: _Attempt, messages: list[dict], *, max_tokens: int, temperature: float,
          as_json: bool, tools: list[dict] | None = None, tool_choice: str | dict | None = None) -> dict:
    body = {"model": attempt.model, "messages": messages, "max_tokens": max_tokens,
            "temperature": temperature, "stream": True}
    if as_json:
        body["response_format"] = {"type": "json_object"}
    if tools:
        body["tools"] = tools
        if tool_choice:
            body["tool_choice"] = tool_choice
    if attempt.provider == "ollama":
        body["stream_options"] = {"include_usage": True}
    elif attempt.provider == "gemini":
        # Gemini streams no token counts unless asked. No reasoning parameter: reasoning_effort
        # "none" is an HTTP 400 there. Gemini 3 models think anyway, from max_tokens.
        body["stream_options"] = {"include_usage": True}
        body["max_tokens"] = max_tokens + REASONING_ALLOWANCE
    elif attempt.provider == "groq":
        if "gpt-oss" in attempt.model and not config.ASSISTANT_REASONING:
            body["reasoning_effort"] = "low"
    elif (attempt.provider, attempt.model) in _REASONING_REQUIRED:
        # It must reason: as little as it allows, kept out of the reply, with room for it.
        body["reasoning"] = {"effort": "low", "exclude": True}
        body["max_tokens"] = max_tokens + REASONING_ALLOWANCE
    elif not config.ASSISTANT_REASONING:
        # Otherwise a reasoning model can use all of max_tokens thinking and return no text.
        body["reasoning"] = {"enabled": False}
    return body


def _reasoning_refused(attempt: _Attempt, err: LlmError) -> bool:
    """An OpenRouter model that refused to answer without reasoning, not yet known to: it is
    then remembered (_REASONING_REQUIRED) and asked again at once."""
    if (attempt.provider != "openrouter" or err.provider_status != 400
            or _REASONING_MANDATORY not in (err.detail or "").lower()
            or (attempt.provider, attempt.model) in _REASONING_REQUIRED):
        return False
    _REASONING_REQUIRED.add((attempt.provider, attempt.model))
    log.warning("%s requires reasoning: asking again with low-effort reasoning", attempt.name)
    return True


def _http_client() -> httpx.Client:
    return httpx.Client(timeout=httpx.Timeout(config.LLM_TIMEOUT_S, connect=10.0), transport=_TRANSPORT)


def _stream_once(attempt: _Attempt, messages: list[dict], *, max_tokens: int, temperature: float,
                 as_json: bool, out: Completion, tools: list[dict] | None = None,
                 tool_choice: str | dict | None = None) -> Iterator[str]:
    url, headers = _endpoint(attempt)
    body = _body(attempt, messages, max_tokens=max_tokens, temperature=temperature, as_json=as_json,
                 tools=tools, tool_choice=tool_choice)
    started = time.monotonic()
    streamed = False
    joiner = _ToolCallJoiner()
    try:
        with _http_client() as client, client.stream("POST", url, headers=headers, json=body) as res:
            if res.status_code >= 400:
                detail = res.read().decode("utf-8", "replace")[:300]
                # The body names the problem (quota, unknown model); it never contains the key.
                if res.status_code in (401, 403):
                    log.error("configuration error: %s answered %s for %s (key or access refused): %s",
                              attempt.provider, res.status_code, attempt.model, detail)
                    # A chain moves on to the next provider; the older single-provider
                    # setup stops, as it always did.
                    raise LlmError("The assistant is misconfigured (language model key rejected).",
                                   retryable=attempt.chained, provider_status=res.status_code,
                                   detail=detail, link=attempt.name)
                log.error("%s %s for %s: %s", attempt.provider, res.status_code, attempt.model, detail)
                raise LlmError("The assistant's language model failed.", retryable=True,
                               provider_status=res.status_code, detail=detail, link=attempt.name)
            usage = None
            for line in res.iter_lines():
                line = line.strip()
                if not line.startswith("data:"):
                    continue                      # ": comments" are keep-alives
                data = line[5:].strip()
                if data == "[DONE]":
                    break
                try:
                    event = json.loads(data)
                except ValueError:
                    continue
                if event.get("error"):
                    message = (event["error"] or {}).get("message", "error")
                    raise LlmError(f"The assistant's language model failed: {message}", retryable=not streamed,
                                   detail=str(message)[:300], link=attempt.name)
                choices = event.get("choices") or [{}]
                if (choices[0] or {}).get("finish_reason"):
                    out.finish_reason = choices[0]["finish_reason"]
                delta = (choices[0] or {}).get("delta") or {}
                piece = delta.get("content")
                if piece:
                    streamed = True
                    out.text += piece
                    yield piece
                if delta.get("tool_calls") and joiner.add(delta["tool_calls"]):
                    # A started call counts as written: another model would not continue it.
                    streamed = True
                    out.tool_calls = joiner.calls()
                # Groq puts the counts of a stream under x_groq in its last chunk.
                found = event.get("usage") or (event.get("x_groq") or {}).get("usage")
                if found:
                    usage = found
    except httpx.HTTPError as exc:          # network failure or timeout
        raise LlmError("The assistant's answer was cut off." if streamed
                       else "The assistant could not reach its language model.",
                       status=502 if streamed else 503, retryable=not streamed,
                       detail=type(exc).__name__, link=attempt.name) from exc
    out.tool_calls = joiner.calls()
    bad = [c["name"] or "?" for c in out.tool_calls if c["parse_error"]]
    if bad:
        log.warning("%s sent tool-call arguments that are not a JSON object: %s", attempt.name, ", ".join(bad))
    out.model = attempt.name
    out.usage = {"prompt": (usage or {}).get("prompt_tokens"),
                 "completion": (usage or {}).get("completion_tokens")}
    if out.finish_reason == "length":
        log.warning("%s stopped at its token limit: the text is cut off (%s completion tokens)",
                    attempt.name, out.usage["completion"])
    out.latency_ms = round((time.monotonic() - started) * 1000)


def stream(messages: list[dict], out: Completion, *, purpose: str = "answer", max_tokens: int = 700,
           temperature: float = 0.2, as_json: bool = False, tools: list[dict] | None = None,
           tool_choice: str | dict | None = None) -> Iterator[str]:
    """One chat completion, yielded as it is written; `out` holds the whole text, the
    model that wrote it ("provider:model" for a chain), the tool calls it made (when `tools`
    were given) and the token counts once the iterator is exhausted. `purpose` picks the
    chain: rewrite, answer, translate or agent."""
    if provider() == "fake":
        yield from _fake_stream(messages, as_json, out, tools=tools, tool_choice=tool_choice, purpose=purpose)
        return
    if provider() == "bridge":
        yield from _bridge_stream(messages, as_json, out, tools=tools, tool_choice=tool_choice, purpose=purpose,
                                  max_tokens=max_tokens)
        return
    chain = _chain(purpose)
    if not chain:
        setting = f"ASSISTANT_{(purpose if purpose in PURPOSES else 'answer').upper()}_CHAIN"
        needs = (f"a key for a provider in {setting}" if _configured_chain(purpose) is not None
                 else "OPENROUTER_API_KEY")
        raise LlmError(f"The assistant is not configured ({needs}).", status=503, code="LLM_NOT_CONFIGURED")
    for i, attempt in enumerate(chain):
        try:
            try:
                yield from _stream_once(attempt, messages, max_tokens=max_tokens, temperature=temperature,
                                        as_json=as_json, out=out, tools=tools, tool_choice=tool_choice)
            except LlmError as err:
                if _written(out) or not _reasoning_refused(attempt, err):
                    raise
                yield from _stream_once(attempt, messages, max_tokens=max_tokens, temperature=temperature,
                                        as_json=as_json, out=out, tools=tools, tool_choice=tool_choice)
        except LlmError as err:
            # Text already shown to the user (or a started tool call) cannot be retried on another model.
            if not err.retryable or _written(out) or i == len(chain) - 1:
                raise
            log.error("falling back from %s:%s to %s:%s", attempt.provider, attempt.model,
                      chain[i + 1].provider, chain[i + 1].model)
            continue
        log.info("%s answered by %s in %s ms", purpose, out.model or attempt.name, out.latency_ms)
        return


def chat(messages: list[dict], **kwargs) -> Completion:
    """The whole completion at once (the rewrite, the figures answer, offline translation:
    `chat(messages, purpose="translate", temperature=0, max_tokens=...)`)."""
    out = Completion()
    for _ in stream(messages, out, **kwargs):
        pass
    return out


def check() -> str:
    """For the admin Integrations check: a one-token call; the model's name, never the key."""
    if provider() == "fake":
        return "Fake language model (LLM_PROVIDER=fake)"
    if provider() == "bridge":
        return f"Bridge model (LLM_PROVIDER=bridge, {_bridge_model()})"
    out = chat([{"role": "user", "content": "Reply with OK."}], max_tokens=3)
    return f"Answered by {out.model}"
