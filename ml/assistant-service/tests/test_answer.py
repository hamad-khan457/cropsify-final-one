"""The RAG answer endpoints, with the fake language model and a stubbed search.

The search itself is tested against a real schema in test_kb.py; here it returns known
passages, so each rule of the pipeline can be checked: the rewrite, the redacted prompt,
the stream, citations, the uncited warning, the safety line, the figures check, errors
before and during the stream. No test needs a database or makes a network call.
"""
from __future__ import annotations

import json

import pytest

from app import config
from app.services import answer as svc
from app.services import llm, prompts
from tests.harness import API, AUTH

KNOWLEDGE = f"{API}/answer/knowledge"
FIGURES = f"{API}/answer/figures"


def _hit(n, country, content):
    return {"id": f"doc-{country.lower()}:{n:04d}", "content": content, "lang": "en", "crops": ["wheat"],
            "citation": {"document": f"doc-{country.lower()}", "title": f"{country} wheat guide",
                         "publisher": "Dept", "country": country, "edition": None, "doc_type": "guide",
                         "page_start": n, "page_end": n, "section": None}}


HITS = [_hit(1, "IN", "Apply 40 g per acre of the insecticide."),
        _hit(2, "PK", "Spray only when aphids reach 15 per tiller.")]


def sse(response) -> list[tuple[str, dict]]:
    events = []
    for block in response.text.strip().split("\n\n"):
        lines = dict(line.split(": ", 1) for line in block.split("\n"))
        events.append((lines["event"], json.loads(lines["data"])))
    return events


@pytest.fixture()
def calls(monkeypatch):
    """Every model call and search, recorded; the search returns HITS."""
    seen = {"llm": [], "search": [], "crops": []}

    def search(query, rewrites, crops=None):
        seen["search"].append((query, rewrites))
        seen["crops"].append(crops)
        return {"results": HITS, "warnings": ["Some results are from India."], "crops_named": ["wheat"]}

    monkeypatch.setattr(svc, "search", search)
    yield seen
    llm.set_fake_responder(None)


def respond(calls, answer, rewrite='{"en": "wheat aphid control", "ur": "گندم تیلا"}'):
    def fn(messages, as_json):
        calls["llm"].append((messages, as_json))
        return rewrite if as_json else answer
    llm.set_fake_responder(fn)


def test_every_answer_endpoint_needs_the_service_token(bare_client):
    body = {"question": "wheat aphids?"}
    assert bare_client.post(KNOWLEDGE, json=body).status_code == 401
    assert bare_client.post(KNOWLEDGE, json=body, headers={"X-Service-Token": "wrong"}).status_code == 401
    assert bare_client.post(FIGURES, json={**body, "topic": "farm", "facts": ["x"]}).status_code == 401
    assert bare_client.post(f"{API}/nlp/classify", json={"text": "hi"}).status_code == 401
    assert bare_client.post(f"{API}/kb/search", json={"query": "wheat"}).status_code == 401
    assert bare_client.get(f"{API}/kb/documents").status_code == 401


def test_a_knowledge_answer_is_rewritten_searched_streamed_cited_and_made_safe(bare_client, calls):
    respond(calls, "Spray only at the threshold [2].")
    r = bare_client.post(KNOWLEDGE, headers=AUTH, json={
        "question": "aur tele ka kya karun?", "lang": "roman_ur", "crop_hint": "wheat",
        "history": [{"role": "user", "content": "gandum ki bijai kab?"},
                    {"role": "assistant", "content": "November [1]."}]})
    assert r.status_code == 200 and r.headers["content-type"].startswith("text/event-stream")
    events = sse(r)
    tokens = "".join(d["text"] for e, d in events if e == "token")
    kind, done = events[-1]
    assert kind == "done"
    assert tokens == done["content"]           # the client saw exactly what is stored
    assert done["content"].startswith("Spray only at the threshold [2].")
    assert done["content"].endswith(prompts.SAFETY_LINE["roman_ur"])
    assert [(c["n"], c["chunkId"], c["country"]) for c in done["citations"]] == [(2, "doc-pk:0002", "PK")]
    assert done["warnings"] == ["Some results are from India."]
    assert done["rewrites"] == ["wheat aphid control", "گندم تیلا"]
    assert done["crops_named"] == ["wheat"] and done["model"] == "fake"

    (rewrite_msgs, as_json), (answer_msgs, _) = calls["llm"]
    assert as_json and "current crop is wheat" in rewrite_msgs[0]["content"]
    assert [m["role"] for m in rewrite_msgs] == ["system", "user", "assistant", "user"]
    assert calls["search"] == [("aur tele ka kya karun?", ["wheat aphid control", "گندم تیلا"])]
    system = answer_msgs[0]["content"]
    assert "40 g per acre" not in system and prompts.DOSE_REMOVED in system
    assert "Roman Urdu" in system and "Some results are from India." in system
    assert answer_msgs[-1] == {"role": "user", "content": "aur tele ka kya karun?"}


def test_an_answer_citing_nothing_is_flagged(bare_client, calls):
    respond(calls, "Use good practice.")
    done = sse(bare_client.post(KNOWLEDGE, headers=AUTH, json={"question": "wheat?"}))[-1][1]
    assert done["citations"] == []
    assert prompts.UNCITED_WARNING in done["warnings"]


def test_a_known_search_replaces_the_rewrite_and_a_scan_leads_the_query(bare_client, calls):
    respond(calls, "It is rust [2].")
    bare_client.post(KNOWLEDGE, headers=AUTH, json={
        "question": "what now?", "likely": "leaf rust", "symptoms": True,
        "search_for": {"query": "wheat leaf rust control", "rewrites": ["گندم کی کنگی"]}})
    assert calls["search"] == [("wheat leaf rust control", ["گندم کی کنگی"])]
    assert all(not as_json for _, as_json in calls["llm"])            # no rewrite call
    assert "likely cause is leaf rust" in calls["llm"][0][0][0]["content"]

    calls["search"].clear()
    bare_client.post(KNOWLEDGE, headers=AUTH, json={
        "question": "what is this?",
        "scan": {"label": "leaf rust on wheat", "status": "diseased", "disease": "leaf rust",
                 "confidence_pct": 88}})
    assert calls["search"][0][0] == "leaf rust what is this?"

    calls["search"].clear()
    calls["crops"].clear()
    calls["llm"].clear()
    bare_client.post(KNOWLEDGE, headers=AUTH, json={
        "question": "what should I use on this?",
        "scan": {"label": "healthy wheat", "status": "healthy", "confidence_pct": 94}})
    assert calls["search"][0][0] == "healthy wheat what should I use on this?"   # the crop is searched
    assert calls["crops"][0] == ["wheat"]                                          # and kept to
    assert "current crop is wheat" in calls["llm"][0][0][0]["content"]             # the rewrite knows it


def test_a_failed_rewrite_searches_the_question_as_asked(bare_client, calls):
    respond(calls, "Answer [1].", rewrite="not json at all")
    bare_client.post(KNOWLEDGE, headers=AUTH, json={"question": "wheat sowing date"})
    assert calls["search"] == [("wheat sowing date", None)]


def test_a_knowledge_base_that_is_down_is_a_503_before_the_stream(bare_client, monkeypatch):
    def down(query, rewrites, crops=None):
        raise svc.KnowledgeUnavailable("The knowledge base is unavailable. Please try again shortly.")
    monkeypatch.setattr(svc, "search", down)
    monkeypatch.setattr(svc, "rewrite", lambda *a: None)
    r = bare_client.post(KNOWLEDGE, headers=AUTH, json={"question": "wheat?"})
    assert r.status_code == 503 and r.json()["detail"]["code"] == "KB_UNAVAILABLE"


def test_a_model_failing_mid_answer_ends_the_stream_with_an_error_event(bare_client, calls, monkeypatch):
    def broken(messages, out, **kw):
        out.text = "Spray"
        yield "Spray"
        raise llm.LlmError("The assistant's answer was cut off.")
    monkeypatch.setattr(svc, "rewrite", lambda *a: None)
    monkeypatch.setattr(llm, "stream", broken)
    events = sse(bare_client.post(KNOWLEDGE, headers=AUTH, json={"question": "wheat?"}))
    assert events[0] == ("token", {"text": "Spray"})
    assert events[-1] == ("error", {"message": "The assistant's answer was cut off.", "code": "LLM_FAILED",
                                    "status": 502})


def test_without_a_language_model_the_endpoints_say_so(bare_client, monkeypatch):
    monkeypatch.setattr(config, "LLM_PROVIDER", "openrouter")
    monkeypatch.setattr(config, "OPENROUTER_API_KEY", "")
    for url, body in [(KNOWLEDGE, {"question": "wheat?"}),
                      (FIGURES, {"question": "spent?", "topic": "finances", "facts": ["PKR 5"]})]:
        r = bare_client.post(url, headers=AUTH, json=body)
        assert r.status_code == 503 and r.json()["detail"]["code"] == "LLM_NOT_CONFIGURED"


FACTS = ["Approved spending: PKR 125,000", "Budget used: 63%"]


def test_figures_phrased_faithfully_are_kept(bare_client, calls):
    respond(calls, "You have spent PKR 125,000, 63% of the budget.")
    r = bare_client.post(FIGURES, headers=AUTH, json={"question": "kitna kharch hua?", "lang": "roman_ur",
                                                      "topic": "finances", "facts": FACTS})
    assert r.status_code == 200
    assert r.json() == {"content": "You have spent PKR 125,000, 63% of the budget.", "warnings": [],
                        "model": "fake", "usage": {"prompt": 0, "completion": 0}}
    system = calls["llm"][0][0][0]["content"]
    assert "- Approved spending: PKR 125,000" in system and "Roman Urdu" in system


def test_figures_with_a_changed_number_are_replaced_by_the_figures(bare_client, calls):
    respond(calls, "You have spent about PKR 130,000.")
    body = bare_client.post(FIGURES, headers=AUTH, json={"question": "spent?", "topic": "finances",
                                                         "facts": FACTS}).json()
    assert body["content"] == "• Approved spending: PKR 125,000\n• Budget used: 63%"
    assert body["warnings"] == [prompts.FIGURES_WARNING]


def test_the_request_id_is_kept_or_made_and_returned(bare_client):
    r = bare_client.get("/health", headers={"X-Request-ID": "abc12345-req"})
    assert r.headers["X-Request-ID"] == "abc12345-req"
    made = bare_client.get("/health", headers={"X-Request-ID": "bad id!"}).headers["X-Request-ID"]
    assert made != "bad id!" and len(made) == 32


def test_health_is_open_and_reports_the_model_without_calling_it(bare_client):
    body = bare_client.get(f"{API}/health").json()
    assert body["service"] == "cropsify-assistant-service"
    assert body["llm"]["provider"] == "fake" and body["llm"]["configured"] is True
    assert bare_client.post(f"{API}/llm/check").status_code == 401
    assert bare_client.post(f"{API}/llm/check", headers=AUTH).json()["detail"].startswith("Fake")


# ── The provider chain ─────────────────────────────────────────────────────────

@pytest.fixture()
def openrouter(monkeypatch):
    monkeypatch.setattr(config, "LLM_PROVIDER", "openrouter")
    monkeypatch.setattr(config, "OPENROUTER_API_KEY", "k")
    monkeypatch.setattr(config, "ASSISTANT_MODEL", "main/model")
    monkeypatch.setattr(config, "ASSISTANT_FALLBACK_MODEL", "cheap/model")
    monkeypatch.setattr(config, "ASSISTANT_REWRITE_MODEL", "")
    tried = []

    def install(behaviour):
        def once(attempt, messages, *, out, **kw):
            tried.append(f"{attempt.provider}:{attempt.model}")
            yield from behaviour(attempt, out)
        monkeypatch.setattr(llm, "_stream_once", once)
    return tried, install


def test_a_model_failing_before_any_text_falls_back_once(openrouter):
    tried, install = openrouter

    def behaviour(attempt, out):
        if attempt.model == "main/model":
            raise llm.LlmError("down", retryable=True)
        out.text, out.model = "ok", attempt.model
        yield "ok"
    install(behaviour)
    assert llm.chat([{"role": "user", "content": "hi"}]).model == "cheap/model"
    assert tried == ["openrouter:main/model", "openrouter:cheap/model"]
    tried.clear()
    llm.chat([{"role": "user", "content": "hi"}], purpose="rewrite")
    assert tried == ["openrouter:cheap/model"]                  # the rewrite starts on the cheap one


def test_text_already_streamed_is_never_retried_on_another_model(openrouter):
    tried, install = openrouter

    def behaviour(attempt, out):
        out.text = "half"
        yield "half"
        raise llm.LlmError("cut off", retryable=True)
    install(behaviour)
    with pytest.raises(llm.LlmError):
        llm.chat([{"role": "user", "content": "hi"}])
    assert tried == ["openrouter:main/model"]


def test_ollama_falls_back_to_openrouter_when_a_key_is_set(openrouter, monkeypatch):
    tried, install = openrouter
    monkeypatch.setattr(config, "LLM_PROVIDER", "ollama")
    monkeypatch.setattr(config, "OLLAMA_MODEL", "qwen2.5:7b")

    def behaviour(attempt, out):
        if attempt.provider == "ollama":
            raise llm.LlmError("no model pulled", retryable=True)
        out.text = "ok"
        yield "ok"
    install(behaviour)
    llm.chat([{"role": "user", "content": "hi"}])
    assert tried == ["ollama:qwen2.5:7b", "openrouter:main/model"]
    assert llm.status()["fallback"] == "openrouter"


def test_openrouter_calls_turn_reasoning_off_unless_asked(monkeypatch):
    attempt = llm._Attempt("openrouter", "some/model")
    kw = dict(max_tokens=50, temperature=0, as_json=False)
    monkeypatch.setattr(llm.config, "ASSISTANT_REASONING", False)
    assert llm._body(attempt, [], **kw)["reasoning"] == {"enabled": False}
    monkeypatch.setattr(llm.config, "ASSISTANT_REASONING", True)
    assert "reasoning" not in llm._body(attempt, [], **kw)
    assert "reasoning" not in llm._body(llm._Attempt("ollama", "qwen"), [], **kw)
