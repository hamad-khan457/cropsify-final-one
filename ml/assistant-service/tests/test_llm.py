"""The model client's provider chains (app.services.llm), against an httpx.MockTransport.

No test reaches a network: every request goes to the mock, which answers per host with a
stream, an HTTP error or a timeout, and records what it was sent (URL, headers, body).
"""
from __future__ import annotations

import json
import logging

import httpx
import pytest

from app import config
from app.services import llm

GEMINI = "gemini:gemini-3.5-flash-lite"
GROQ = "groq:openai/gpt-oss-120b"
OPENROUTER = "openrouter:openrouter/free"
KEYS = {"GEMINI_API_KEY": "gem-secret", "GROQ_API_KEY": "groq-secret", "OPENROUTER_API_KEY": "or-secret"}
HI = [{"role": "user", "content": "hi"}]


def sse(*pieces: str, error: str | None = None, tail: dict | None = None) -> bytes:
    events = [{"choices": [{"delta": {"content": p}}]} for p in pieces]
    if tail:
        events.append(tail)
    if error:
        events.append({"error": {"message": error}})
    body = "".join(f"data: {json.dumps(e)}\n\n" for e in events)
    return (body + ("" if error else "data: [DONE]\n\n")).encode()


def host_of(provider: str) -> str:
    return {"gemini": "generativelanguage.googleapis.com", "groq": "api.groq.com",
            "openrouter": "openrouter.ai", "ollama": "ollama"}[provider]


class Mock:
    """Answers each provider's host as told: a list of pieces to stream, an int status,
    an exception to raise, or a callable(request) -> httpx.Response."""

    def __init__(self):
        self.seen: list[httpx.Request] = []
        self.by_host: dict[str, object] = {}

    def on(self, provider: str, behaviour) -> None:
        self.by_host[host_of(provider)] = behaviour

    def __call__(self, request: httpx.Request) -> httpx.Response:
        self.seen.append(request)
        behaviour = self.by_host.get(request.url.host, ["ok"])
        if isinstance(behaviour, Exception):
            raise behaviour
        if callable(behaviour):
            return behaviour(request)
        if isinstance(behaviour, int):
            return httpx.Response(behaviour, text=f"status {behaviour}")
        return httpx.Response(200, content=sse(*behaviour), headers={"content-type": "text/event-stream"})

    @property
    def hosts(self) -> list[str]:
        return [r.url.host for r in self.seen]

    def body(self, i: int = 0) -> dict:
        return json.loads(self.seen[i].content)


@pytest.fixture()
def mock(monkeypatch):
    m = Mock()
    monkeypatch.setattr(llm, "_TRANSPORT", httpx.MockTransport(m))
    monkeypatch.setattr(config, "LLM_PROVIDER", "openrouter")
    monkeypatch.setattr(config, "ASSISTANT_REASONING", False)
    monkeypatch.setattr(config, "ASSISTANT_MODEL", "main/model")
    monkeypatch.setattr(config, "ASSISTANT_FALLBACK_MODEL", "cheap/model")
    monkeypatch.setattr(config, "ASSISTANT_REWRITE_MODEL", "")
    monkeypatch.setattr(config, "OLLAMA_URL", "http://ollama:11434")
    for purpose in llm.PURPOSES:
        monkeypatch.setattr(config, f"ASSISTANT_{purpose.upper()}_CHAIN", "")
    for name, value in KEYS.items():
        monkeypatch.setattr(config, name, value)
    return m


@pytest.fixture()
def chains(mock, monkeypatch):
    monkeypatch.setattr(config, "ASSISTANT_ANSWER_CHAIN", f"{GEMINI},{GROQ},{OPENROUTER}")
    monkeypatch.setattr(config, "ASSISTANT_REWRITE_CHAIN", f"{GROQ},{GEMINI}")
    monkeypatch.setattr(config, "ASSISTANT_TRANSLATE_CHAIN", f"{GEMINI},{GROQ}")
    return mock


def test_a_chain_is_read_in_order_and_bad_links_are_dropped():
    links = llm.parse_chain(f" {GEMINI}, ollama:qwen2.5:7b ,nobody:x, groq: ,{GEMINI},{OPENROUTER}")
    assert [a.name for a in links] == [GEMINI, "ollama:qwen2.5:7b", OPENROUTER]
    assert links[1].model == "qwen2.5:7b"
    assert llm.parse_chain("") == []


def test_the_first_link_answers_and_is_named_provider_model(chains):
    out = llm.chat(HI)
    assert out.text == "ok" and out.model == GEMINI
    assert chains.hosts == ["generativelanguage.googleapis.com"]
    request = chains.seen[0]
    assert str(request.url) == "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
    assert request.headers["Authorization"] == "Bearer gem-secret"
    assert chains.body()["model"] == "gemini-3.5-flash-lite" and chains.body()["stream"] is True


@pytest.mark.parametrize("failure", [429, 500, 503, httpx.ReadTimeout("slow"), httpx.ConnectError("down")],
                         ids=["429", "500", "503", "timeout", "network"])
def test_a_link_failing_before_any_text_moves_on_to_the_next(chains, failure):
    chains.on("gemini", failure)
    out = llm.chat(HI)
    assert out.model == GROQ and out.text == "ok"
    assert chains.hosts == ["generativelanguage.googleapis.com", "api.groq.com"]


def test_every_link_failing_raises_the_last_error(chains):
    for p in ("gemini", "groq", "openrouter"):
        chains.on(p, 503)
    with pytest.raises(llm.LlmError) as err:
        llm.chat(HI)
    assert err.value.retryable and len(chains.seen) == 3


def test_text_already_streamed_is_never_retried_on_the_next_link(chains):
    chains.on("gemini", lambda r: httpx.Response(200, content=sse("Sow in ", error="overloaded")))
    with pytest.raises(llm.LlmError, match="overloaded"):
        llm.chat(HI)
    assert chains.hosts == ["generativelanguage.googleapis.com"]

    def cut_off(request):
        def body():
            yield sse("Sow in ")[:-len(b"data: [DONE]\n\n")]
            raise httpx.ReadError("connection reset")
        return httpx.Response(200, content=body())
    chains.seen.clear()
    chains.on("gemini", cut_off)
    out = llm.Completion()
    with pytest.raises(llm.LlmError) as err:
        list(llm.stream(HI, out))
    assert out.text == "Sow in " and not err.value.retryable and err.value.status == 502
    assert chains.hosts == ["generativelanguage.googleapis.com"]


@pytest.mark.parametrize("code", [401, 403])
def test_a_rejected_key_moves_on_and_is_logged_as_configuration(chains, code, caplog):
    chains.on("gemini", code)
    with caplog.at_level(logging.ERROR, logger="app.services.llm"):
        assert llm.chat(HI).model == GROQ
    assert any("configuration error" in r.getMessage() for r in caplog.records)
    assert not any(secret in caplog.text for secret in KEYS.values())


def test_without_a_chain_a_rejected_key_stops_as_before(mock):
    mock.on("openrouter", 401)
    with pytest.raises(llm.LlmError, match="misconfigured"):
        llm.chat(HI)
    assert len(mock.seen) == 1


def test_groq_is_sent_a_user_agent_and_low_reasoning(chains):
    chains.on("gemini", 503)
    llm.chat(HI, as_json=True)
    groq = chains.seen[1]
    assert groq.url.host == "api.groq.com" and str(groq.url).startswith("https://api.groq.com/openai/v1/")
    assert groq.headers["User-Agent"] == "cropsify-assistant/1.0"
    assert groq.headers["Authorization"] == "Bearer groq-secret"
    body = chains.body(1)
    assert body["reasoning_effort"] == "low" and "reasoning" not in body
    assert body["response_format"] == {"type": "json_object"}   # Groq's JSON mode streams


def test_each_provider_gets_its_own_reasoning_parameter(chains):
    chains.on("gemini", 503)
    chains.on("groq", 503)
    llm.chat(HI, as_json=True)
    gemini, groq, openrouter = (chains.body(i) for i in range(3))
    assert "reasoning" not in gemini and "reasoning_effort" not in gemini    # "none" is a 400 there
    assert gemini["max_tokens"] == 700 + llm.REASONING_ALLOWANCE            # Gemini 3 thinks from max_tokens
    assert gemini["response_format"] == {"type": "json_object"}
    assert gemini["stream_options"] == {"include_usage": True}               # else no token counts
    assert groq["reasoning_effort"] == "low"
    assert openrouter["reasoning"] == {"enabled": False} and "reasoning_effort" not in openrouter
    assert chains.seen[2].headers["Authorization"] == "Bearer or-secret"


def test_a_groq_model_without_reasoning_gets_no_reasoning_parameter():
    body = llm._body(llm._Attempt("groq", "llama-3.3-70b-versatile", chained=True), HI,
                     max_tokens=10, temperature=0, as_json=False)
    assert "reasoning_effort" not in body and "reasoning" not in body


def test_a_provider_without_a_key_is_skipped(chains, monkeypatch):
    monkeypatch.setattr(config, "GEMINI_API_KEY", "  ")
    assert llm.chat(HI).model == GROQ
    assert chains.hosts == ["api.groq.com"]
    status = llm.status()
    assert status["provider"] == "groq" and status["model"] == GROQ and status["fallback"] == OPENROUTER
    assert status["chains"]["answer"] == {"links": [GROQ, OPENROUTER], "skipped": [GEMINI]}


def test_a_chain_with_no_key_at_all_is_not_configured(chains, monkeypatch):
    for name in KEYS:
        monkeypatch.setattr(config, name, "")
    assert not llm.configured()
    assert llm.status()["configured"] is False and llm.status()["model"] == GEMINI
    with pytest.raises(llm.LlmError) as err:
        llm.chat(HI)
    assert err.value.code == "LLM_NOT_CONFIGURED" and err.value.status == 503
    assert "ASSISTANT_ANSWER_CHAIN" in str(err.value)
    assert chains.seen == []


def test_each_purpose_uses_its_own_chain(chains):
    assert llm.chat(HI, purpose="rewrite").model == GROQ
    assert llm.chat(HI, purpose="translate", temperature=0, max_tokens=900).model == GEMINI
    assert chains.body(1)["temperature"] == 0
    assert chains.body(1)["max_tokens"] == 900 + llm.REASONING_ALLOWANCE     # Gemini: room to think


def test_a_purpose_without_a_chain_keeps_the_older_settings(chains, monkeypatch):
    monkeypatch.setattr(config, "ASSISTANT_REWRITE_CHAIN", "")
    out = llm.chat(HI, purpose="rewrite")
    assert out.model == "cheap/model"                       # the bare model name, as before
    assert chains.hosts == ["openrouter.ai"] and chains.body()["model"] == "cheap/model"


def test_with_no_chain_set_the_client_behaves_as_before(mock):
    out = llm.chat(HI)
    assert out.model == "main/model"
    request = mock.seen[0]
    assert str(request.url) == "https://openrouter.ai/api/v1/chat/completions"
    assert request.headers["X-Title"] == "Cropsify"
    assert mock.body()["reasoning"] == {"enabled": False}
    mock.seen.clear()
    mock.on("openrouter", lambda r: httpx.Response(503) if json.loads(r.content)["model"] == "main/model"
            else httpx.Response(200, content=sse("ok")))
    assert llm.chat(HI).model == "cheap/model" and len(mock.seen) == 2
    assert llm.status() == {"provider": "openrouter", "configured": True, "model": "main/model",
                            "fallback": "cheap/model"}


def test_with_no_chain_and_no_key_the_client_is_not_configured(mock, monkeypatch):
    monkeypatch.setattr(config, "OPENROUTER_API_KEY", "")
    assert not llm.configured()
    with pytest.raises(llm.LlmError) as err:
        llm.chat(HI)
    assert err.value.code == "LLM_NOT_CONFIGURED" and "OPENROUTER_API_KEY" in str(err.value)


def test_an_ollama_link_needs_no_key(chains, monkeypatch):
    monkeypatch.setattr(config, "ASSISTANT_ANSWER_CHAIN", "ollama:qwen2.5:7b")
    for name in KEYS:
        monkeypatch.setattr(config, name, "")
    out = llm.chat(HI)
    assert out.model == "ollama:qwen2.5:7b"
    assert str(chains.seen[0].url) == "http://ollama:11434/v1/chat/completions"
    assert "Authorization" not in chains.seen[0].headers


def test_status_and_check_name_the_model_never_a_key(chains):
    status = llm.status()
    assert status["provider"] == "gemini" and status["model"] == GEMINI and status["configured"] is True
    assert set(status["chains"]) == {"rewrite", "answer", "translate"}
    assert llm.check() == f"Answered by {GEMINI}"
    text = json.dumps(status) + llm.check()
    assert not any(secret in text for secret in KEYS.values())


def test_the_fake_wins_over_any_chain(chains, monkeypatch):
    monkeypatch.setattr(config, "LLM_PROVIDER", "fake")
    assert llm.chat(HI).model == "fake" and chains.seen == []
    assert llm.status()["provider"] == "fake" and llm.configured()


def test_a_failed_call_carries_the_providers_status_and_link(chains):
    for p, code in (("gemini", 429), ("groq", 503), ("openrouter", 404)):
        chains.on(p, code)
    with pytest.raises(llm.LlmError) as err:
        llm.chat(HI)
    e = err.value
    assert (e.provider_status, e.link, e.detail) == (404, OPENROUTER, "status 404")
    assert e.status == 502                                   # what the API answers is unchanged
    chains.on("openrouter", httpx.ReadTimeout("slow"))
    with pytest.raises(llm.LlmError) as err:
        llm.chat(HI)
    assert err.value.provider_status is None and err.value.status == 503 and err.value.link == OPENROUTER


def test_token_counts_are_read_from_the_stream(chains):
    counts = {"prompt_tokens": 11, "completion_tokens": 3}
    openai_style = {"choices": [], "usage": counts}                       # Gemini, OpenRouter
    groq_style = {"choices": [{"delta": {}}], "x_groq": {"usage": counts}}
    chains.on("gemini", lambda r: httpx.Response(200, content=sse("ok", tail=openai_style)))
    assert llm.chat(HI).usage == {"prompt": 11, "completion": 3}
    chains.on("gemini", 503)
    chains.on("groq", lambda r: httpx.Response(200, content=sse("ok", tail=groq_style)))
    assert llm.chat(HI).usage == {"prompt": 11, "completion": 3}


@pytest.fixture()
def reasoning_memory(monkeypatch):
    monkeypatch.setattr(llm, "_REASONING_REQUIRED", set())


MANDATORY = '{"error":{"message":"Reasoning is mandatory for this endpoint and cannot be disabled.","code":400}}'


def test_a_model_that_must_reason_is_asked_again_with_low_effort_and_room_for_it(mock, reasoning_memory):
    def openrouter(request):
        body = json.loads(request.content)
        if body.get("reasoning") == {"enabled": False}:
            return httpx.Response(400, text=MANDATORY)
        return httpx.Response(200, content=sse("Sow in November."))
    mock.on("openrouter", openrouter)
    out = llm.chat(HI, max_tokens=100)
    assert out.text == "Sow in November." and out.model == "main/model" and len(mock.seen) == 2
    retry = mock.body(1)
    assert retry["reasoning"] == {"effort": "low", "exclude": True}
    assert retry["max_tokens"] == 100 + llm.REASONING_ALLOWANCE
    mock.seen.clear()
    llm.chat(HI, max_tokens=100)                       # remembered: asked with reasoning at once
    assert len(mock.seen) == 1 and mock.body()["reasoning"] == {"effort": "low", "exclude": True}


def test_any_other_400_still_falls_back_and_is_not_retried(mock, reasoning_memory):
    mock.on("openrouter", lambda r: httpx.Response(400, text="bad request")
            if json.loads(r.content)["model"] == "main/model" else httpx.Response(200, content=sse("ok")))
    assert llm.chat(HI).model == "cheap/model" and len(mock.seen) == 2
    assert llm._REASONING_REQUIRED == set()


def test_the_finish_reason_is_kept_and_a_cut_off_answer_is_logged(mock, caplog):
    mock.on("openrouter", lambda r: httpx.Response(200, content=sse(
        "Sow in", tail={"choices": [{"delta": {}, "finish_reason": "length"}]})))
    out = llm.chat(HI)
    assert out.finish_reason == "length" and out.text == "Sow in"
    assert "stopped at its token limit" in caplog.text
    mock.on("openrouter", lambda r: httpx.Response(200, content=sse(
        "Done.", tail={"choices": [{"delta": {}, "finish_reason": "stop"}]})))
    assert llm.chat(HI).finish_reason == "stop"


# ---------------------------------------------------------------------------
# Tool calling (the farm agent, purpose "agent")
# ---------------------------------------------------------------------------

TOOLS = [{"type": "function", "function": {"name": "get_tasks", "description": "the parcel's tasks",
                                           "parameters": {"type": "object", "properties": {}}}}]


def tool_sse(*deltas: dict, finish: str = "tool_calls") -> bytes:
    events = [{"choices": [{"delta": {"tool_calls": d}}]} for d in deltas]
    events.append({"choices": [{"delta": {}, "finish_reason": finish}]})
    return ("".join(f"data: {json.dumps(e)}\n\n" for e in events) + "data: [DONE]\n\n").encode()


def tool_reply(*deltas: dict):
    return lambda r: httpx.Response(200, content=tool_sse(*deltas), headers={"content-type": "text/event-stream"})


@pytest.fixture()
def agent_chain(mock, monkeypatch):
    monkeypatch.setattr(config, "ASSISTANT_AGENT_CHAIN", f"{GEMINI},{GROQ}")
    return mock


def test_tools_and_tool_choice_are_sent_only_when_given(agent_chain):
    agent_chain.on("gemini", ["ok"])
    llm.chat(HI, purpose="agent", tools=TOOLS, tool_choice="auto")
    body = agent_chain.body()
    assert body["tools"] == TOOLS and body["tool_choice"] == "auto"
    assert agent_chain.hosts == [host_of("gemini")]
    llm.chat(HI, purpose="agent")
    assert "tools" not in agent_chain.body(1) and "tool_choice" not in agent_chain.body(1)


def test_split_tool_call_pieces_are_joined_by_index(agent_chain):
    agent_chain.on("gemini", tool_reply(
        [{"index": 0, "id": "c1", "type": "function", "function": {"name": "get_tasks", "arguments": ""}}],
        [{"index": 0, "function": {"arguments": '{"parcel"'}}],
        [{"index": 1, "id": "c2", "function": {"name": "get_weather", "arguments": '{"parcel": "p1"}'}}],
        [{"index": 0, "function": {"arguments": ': "p1"}'}}],
    ))
    out = llm.chat(HI, purpose="agent", tools=TOOLS)
    assert out.finish_reason == "tool_calls" and out.text == ""
    assert [(c["id"], c["name"], c["arguments"], c["parse_error"]) for c in out.tool_calls] == [
        ("c1", "get_tasks", {"parcel": "p1"}, False), ("c2", "get_weather", {"parcel": "p1"}, False)]


def test_whole_calls_without_index_keep_their_extra_content(agent_chain):
    signature = {"google": {"thought_signature": "sig=="}}
    agent_chain.on("gemini", tool_reply(
        [{"id": "a", "type": "function", "function": {"name": "get_tasks", "arguments": "{}"},
          "extra_content": signature},
         {"id": "b", "type": "function", "function": {"name": "get_budget", "arguments": "{}"}}]))
    calls = llm.chat(HI, purpose="agent", tools=TOOLS).tool_calls
    assert [c["name"] for c in calls] == ["get_tasks", "get_budget"]
    assert calls[0]["extra_content"] == signature and calls[1]["extra_content"] is None


def test_arguments_that_are_not_a_json_object_are_kept_raw_and_flagged(agent_chain, caplog):
    agent_chain.on("gemini", tool_reply(
        [{"index": 0, "id": "c1", "function": {"name": "create_task", "arguments": '{"title": "Scout'}}],
        [{"index": 1, "id": "c2", "function": {"name": "get_tasks", "arguments": "[1]"}}],
        [{"index": 2, "id": "c3", "function": {"name": "get_budget"}}]))
    calls = llm.chat(HI, purpose="agent", tools=TOOLS).tool_calls
    assert [(c["parse_error"], c["arguments"]) for c in calls] == [(True, {}), (True, {}), (False, {})]
    assert calls[0]["raw_arguments"] == '{"title": "Scout'
    assert "not a JSON object: create_task, get_tasks" in caplog.text


def test_a_400_before_any_tool_call_falls_back_to_the_next_link(agent_chain):
    agent_chain.on("gemini", 400)
    agent_chain.on("groq", tool_reply([{"index": 0, "id": "g1", "function": {"name": "get_tasks", "arguments": "{}"}}]))
    out = llm.chat(HI, purpose="agent", tools=TOOLS)
    assert agent_chain.hosts == [host_of("gemini"), host_of("groq")]
    assert out.model == GROQ and out.tool_calls[0]["name"] == "get_tasks"
    assert agent_chain.body(1)["tools"] == TOOLS


def test_a_started_tool_call_is_not_retried_on_another_model(agent_chain):
    started = [{"index": 0, "id": "c1", "function": {"name": "get_tasks", "arguments": "{"}}]
    body = (f"data: {json.dumps({'choices': [{'delta': {'tool_calls': started}}]})}\n\n"
            f"data: {json.dumps({'error': {'message': 'overloaded'}})}\n\n").encode()
    agent_chain.on("gemini", lambda r: httpx.Response(200, content=body))
    with pytest.raises(llm.LlmError):
        llm.chat(HI, purpose="agent", tools=TOOLS)
    assert agent_chain.hosts == [host_of("gemini")]


def test_the_agent_chain_is_its_own_purpose(mock, monkeypatch):
    monkeypatch.setattr(config, "ASSISTANT_AGENT_CHAIN", "")
    monkeypatch.setattr(config, "ASSISTANT_ANSWER_CHAIN", GROQ)
    monkeypatch.setattr(config, "GEMINI_API_KEY", "")
    assert llm._configured_chain("agent") is None
    monkeypatch.setattr(config, "ASSISTANT_AGENT_CHAIN", GEMINI)
    assert not llm.configured("agent")                    # its only link has no key
    assert llm.status()["chains"]["agent"] == {"links": [], "skipped": [GEMINI]}


def test_the_fake_can_make_tool_calls_and_records_what_it_was_sent():
    llm.set_fake_responder(lambda messages, as_json: {"tool_calls": [
        {"name": "get_tasks", "arguments": {}}, {"id": "x", "name": "notify", "arguments": '{"to": "manager"}'}]})
    try:
        out = llm.chat(HI, purpose="agent", tools=TOOLS, tool_choice="auto")
        assert out.finish_reason == "tool_calls" and out.text == ""
        assert [(c["id"], c["name"], c["arguments"]) for c in out.tool_calls] == [
            ("call_1", "get_tasks", {}), ("x", "notify", {"to": "manager"})]
        assert llm.fake_requests[-1]["tools"] == TOOLS and llm.fake_requests[-1]["purpose"] == "agent"
        llm.set_fake_responder(lambda messages, as_json: "Nothing needs doing.")
        out = llm.chat(HI, purpose="agent")
        assert out.text == "Nothing needs doing." and out.tool_calls == [] and out.finish_reason == "stop"
    finally:
        llm.set_fake_responder(None)
