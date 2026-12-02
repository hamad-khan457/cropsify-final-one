"""The assistant's language model: OpenRouter by default, a self-hosted Ollama optionally.

Both speak the OpenAI chat-completions protocol, so one streaming client serves both:

    LLM_PROVIDER=openrouter  OPENROUTER_API_KEY, ASSISTANT_MODEL (default openrouter/auto),
                             ASSISTANT_FALLBACK_MODEL tried once if the first model fails
                             before any text arrives, ASSISTANT_REWRITE_MODEL for the cheap
                             search-rewrite call (default the fallback, else the main model)
    LLM_PROVIDER=ollama      OLLAMA_URL, OLLAMA_MODEL (default qwen2.5:7b) in the `ollama`
                             container (compose profile `llm`); falls back to OpenRouter
                             when it fails and a key is set
    LLM_PROVIDER=fake        deterministic answers built from what it was given (tests)

Only what the caller puts in `messages` leaves the service: the question, retrieved
passages and farm figures - never a user's CNIC, phone or email. The key is never
logged or returned.
"""
from __future__ import annotations

import json
import logging
import re
import time
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field

import httpx

from app import config
from app.request_id import HEADER as REQUEST_ID_HEADER, current as current_request_id

log = logging.getLogger(__name__)


class LlmError(RuntimeError):
    """A failed call. `status` is what the API answers with; `retryable` whether another
    model may be tried (nothing has been shown to the user yet)."""

    def __init__(self, message: str, *, status: int = 502, code: str = "LLM_FAILED",
                 retryable: bool = False):
        super().__init__(message)
        self.status, self.code, self.retryable = status, code, retryable


@dataclass
class Completion:
    text: str = ""
    model: str | None = None
    usage: dict = field(default_factory=lambda: {"prompt": None, "completion": None})
    latency_ms: int | None = None


@dataclass(frozen=True)
class _Attempt:
    provider: str       # openrouter | ollama
    model: str


def provider() -> str:
    return config.LLM_PROVIDER if config.LLM_PROVIDER in {"openrouter", "ollama", "fake"} else "openrouter"


def _has_key() -> bool:
    return bool(config.OPENROUTER_API_KEY.strip())


def configured() -> bool:
    p = provider()
    return p in {"fake", "ollama"} or _has_key()


def status() -> dict:
    """For /health: which model would answer, never the key."""
    p = provider()
    model = {"fake": "fake", "ollama": config.OLLAMA_MODEL}.get(p, config.ASSISTANT_MODEL)
    return {"provider": p, "configured": configured(), "model": model,
            "fallback": "openrouter" if p == "ollama" and _has_key() else (config.ASSISTANT_FALLBACK_MODEL or None)}


def _openrouter_chain(purpose: str) -> list[_Attempt]:
    main = config.ASSISTANT_MODEL or "openrouter/auto"
    fallback = config.ASSISTANT_FALLBACK_MODEL or None
    if purpose == "rewrite":
        first, second = config.ASSISTANT_REWRITE_MODEL or fallback or main, main
    else:
        first, second = main, fallback
    models = [first] + ([second] if second and second != first else [])
    return [_Attempt("openrouter", m) for m in models]


def _chain(purpose: str) -> list[_Attempt]:
    if provider() == "ollama":
        return [_Attempt("ollama", config.OLLAMA_MODEL)] + (_openrouter_chain(purpose)[:1] if _has_key() else [])
    return _openrouter_chain(purpose)


# ---------------------------------------------------------------------------
# The fake: answers from what it was given, so tests can assert on the pipeline
# ---------------------------------------------------------------------------

Responder = Callable[[list[dict], bool], str]
_fake_responder: Responder | None = None


def set_fake_responder(fn: Responder | None) -> None:
    """Replace the fake's answer (tests). `fn(messages, json)` returns a string. With none
    set, the fake cites the first passage it was shown, or says it has none."""
    global _fake_responder
    _fake_responder = fn


def _default_fake(messages: list[dict], as_json: bool) -> str:
    last = messages[-1]["content"] if messages else ""
    if as_json:
        return json.dumps({"en": last, "ur": last}, ensure_ascii=False)
    system = next((m["content"] for m in messages if m["role"] == "system"), "")
    return ("According to the guide, follow the recommended practice [1]." if "[1]" in system
            else "The knowledge base does not cover this.")


def _fake_stream(messages: list[dict], as_json: bool, out: Completion) -> Iterator[str]:
    text = (_fake_responder or _default_fake)(messages, as_json)
    out.model, out.usage, out.latency_ms = "fake", {"prompt": 0, "completion": 0}, 0
    for piece in re.findall(r"\S+\s*", text):
        out.text += piece
        yield piece


# ---------------------------------------------------------------------------
# OpenAI-compatible streaming (OpenRouter, Ollama)
# ---------------------------------------------------------------------------

def _endpoint(attempt: _Attempt) -> tuple[str, dict]:
    headers = {"Content-Type": "application/json"}
    rid = current_request_id.get()
    if rid and rid != "-":
        headers[REQUEST_ID_HEADER] = rid
    if attempt.provider == "ollama":
        return f"{config.OLLAMA_URL}/v1/chat/completions", headers
    headers["Authorization"] = f"Bearer {config.OPENROUTER_API_KEY}"
    headers["X-Title"] = "Cropsify"
    return f"{config.OPENROUTER_BASE_URL}/chat/completions", headers


def _body(attempt: _Attempt, messages: list[dict], *, max_tokens: int, temperature: float,
          as_json: bool) -> dict:
    body = {"model": attempt.model, "messages": messages, "max_tokens": max_tokens,
            "temperature": temperature, "stream": True}
    if as_json:
        body["response_format"] = {"type": "json_object"}
    if attempt.provider == "ollama":
        body["stream_options"] = {"include_usage": True}
    elif not config.ASSISTANT_REASONING:
        # Otherwise a reasoning model can use all of max_tokens thinking and return no text.
        body["reasoning"] = {"enabled": False}
    return body


def _stream_once(attempt: _Attempt, messages: list[dict], *, max_tokens: int, temperature: float,
                 as_json: bool, out: Completion) -> Iterator[str]:
    url, headers = _endpoint(attempt)
    body = _body(attempt, messages, max_tokens=max_tokens, temperature=temperature, as_json=as_json)
    started = time.monotonic()
    streamed = False
    try:
        with httpx.Client(timeout=httpx.Timeout(config.LLM_TIMEOUT_S, connect=10.0)) as client, \
                client.stream("POST", url, headers=headers, json=body) as res:
            if res.status_code >= 400:
                detail = res.read().decode("utf-8", "replace")[:300]
                # The body names the problem (quota, unknown model); it never contains the key.
                log.error("%s %s for %s: %s", attempt.provider, res.status_code, attempt.model, detail)
                if res.status_code == 401:
                    raise LlmError("The assistant is misconfigured (language model key rejected).")
                raise LlmError("The assistant's language model failed.", retryable=True)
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
                    raise LlmError(f"The assistant's language model failed: {message}", retryable=not streamed)
                choices = event.get("choices") or [{}]
                piece = ((choices[0] or {}).get("delta") or {}).get("content")
                if piece:
                    streamed = True
                    out.text += piece
                    yield piece
                if event.get("usage"):
                    usage = event["usage"]
    except httpx.HTTPError as exc:          # network failure or timeout
        raise LlmError("The assistant's answer was cut off." if streamed
                       else "The assistant could not reach its language model.",
                       status=502 if streamed else 503, retryable=not streamed) from exc
    out.model = attempt.model if attempt.provider == "openrouter" else f"ollama/{attempt.model}"
    out.usage = {"prompt": (usage or {}).get("prompt_tokens"),
                 "completion": (usage or {}).get("completion_tokens")}
    out.latency_ms = round((time.monotonic() - started) * 1000)


def stream(messages: list[dict], out: Completion, *, purpose: str = "answer", max_tokens: int = 700,
           temperature: float = 0.2, as_json: bool = False) -> Iterator[str]:
    """One chat completion, yielded as it is written; `out` holds the whole text, the
    model that wrote it and the token counts once the iterator is exhausted."""
    if provider() == "fake":
        yield from _fake_stream(messages, as_json, out)
        return
    if not configured():
        raise LlmError("The assistant is not configured (OPENROUTER_API_KEY).", status=503,
                       code="LLM_NOT_CONFIGURED")
    chain = _chain(purpose)
    for i, attempt in enumerate(chain):
        try:
            yield from _stream_once(attempt, messages, max_tokens=max_tokens, temperature=temperature,
                                    as_json=as_json, out=out)
            return
        except LlmError as err:
            # Text already shown to the user cannot be retried on another model.
            if not err.retryable or out.text or i == len(chain) - 1:
                raise
            log.error("falling back from %s:%s to %s:%s", attempt.provider, attempt.model,
                      chain[i + 1].provider, chain[i + 1].model)


def chat(messages: list[dict], **kwargs) -> Completion:
    """The whole completion at once (the rewrite and the figures answer)."""
    out = Completion()
    for _ in stream(messages, out, **kwargs):
        pass
    return out


def check() -> str:
    """For the admin Integrations check: a one-token call; the model's name, never the key."""
    if provider() == "fake":
        return "Fake language model (LLM_PROVIDER=fake)"
    out = chat([{"role": "user", "content": "Reply with OK."}], max_tokens=3)
    return f"Answered by {out.model}"
