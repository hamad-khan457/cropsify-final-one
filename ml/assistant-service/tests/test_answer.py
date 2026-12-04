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


@pytest.fixture(autouse=True)
def older_settings(monkeypatch):
    """The tests below pin the single-provider client and the older rewrite, whatever the
    environment sets (the chains and rewrite v2 have their own tests)."""
    for purpose in llm.PURPOSES:
        monkeypatch.setattr(config, f"ASSISTANT_{purpose.upper()}_CHAIN", "")
    monkeypatch.setattr(config, "ASSISTANT_REWRITE_V2", False)


@pytest.fixture()
def calls(monkeypatch):
    """Every model call and search, recorded; the search returns seen["hits"] (HITS)."""
    seen = {"llm": [], "search": [], "crops": [], "kwargs": [], "hits": HITS}

    def search(query, rewrites, crops=None, **kwargs):
        seen["search"].append((query, rewrites))
        seen["crops"].append(crops)
        seen["kwargs"].append(kwargs)
        return {"results": seen["hits"], "warnings": ["Some results are from India."], "crops_named": ["wheat"]}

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
    # The earlier answer reaches the answer step without its citation marker (another turn's passage).
    assert answer_msgs[1:3] == [{"role": "user", "content": "gandum ki bijai kab?"},
                                {"role": "assistant", "content": "November."}]
    assert rewrite_msgs[2]["content"] == "November [1]."      # the rewrite keeps the history as sent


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


# ── Rewrite v2: understand the question (contracts sections 5 and 12) ──────────

HYPOTHETICAL = "HYPOTHETICAL-PASSAGE wheat aphids are controlled when they reach the threshold."


def understood(**over):
    body = {"en": "wheat aphid control", "crop": "wheat", "topics": ["pests"], "is_broad": False,
            "hypothetical": HYPOTHETICAL, **over}
    return json.dumps(body, ensure_ascii=False)


@pytest.fixture()
def v2(calls, monkeypatch):
    monkeypatch.setattr(config, "ASSISTANT_REWRITE_V2", True)
    return calls


def ask(client, **body):
    return client.post(KNOWLEDGE, headers=AUTH, json={"question": "aur tele ka kya karun?", **body})


def test_v2_searches_one_english_query_preferring_the_crop(bare_client, v2):
    respond(v2, "Spray only at the threshold [2].", rewrite=understood())
    r = ask(bare_client, lang="roman_ur", crop_hint="wheat",
            history=[{"role": "user", "content": "gandum ki bijai kab?"},
                     {"role": "assistant", "content": "November [1]."}])
    done = sse(r)[-1][1]
    assert v2["search"] == [("aur tele ka kya karun?", ["wheat aphid control"])]
    assert v2["crops"] == [[]]                                        # no hard filter
    assert v2["kwargs"] == [{"prefer_crops": ["wheat"], "topics": ["pests"]}]
    assert done["rewrites"] == ["wheat aphid control"]

    (rewrite_msgs, as_json), _ = v2["llm"]
    system = rewrite_msgs[0]["content"]
    assert as_json and [m["role"] for m in rewrite_msgs] == ["system", "user", "assistant", "user"]
    assert "sowing_time" in system and "rice_basmati" in system           # the ids it may choose from
    assert "never Urdu script" in system and "crop so far is wheat" in system
    assert "شرح بیج" not in system                                         # no Urdu keywords asked for


def test_v2_the_models_crop_never_narrows_the_search_alone(bare_client, v2):
    # Gate 1's regression: "what crop should I sow after rice?" -> crop wheat filtered rice out.
    respond(v2, "Answer [1].", rewrite=understood(en="crop to sow after rice", crop="wheat",
                                                  topics=["general"]))
    ask(bare_client, question="What crop should I sow after rice?")
    assert v2["crops"] == [[]]
    # Gate 2: the crop the question names wins over the model's (rice, not wheat).
    assert v2["kwargs"] == [{"prefer_crops": ["rice_basmati", "rice_coarse"]}]


def test_v2_never_lets_the_hypothetical_passage_out(bare_client, v2, monkeypatch):
    respond(v2, "Spray only at the threshold [2].", rewrite=understood())
    r = ask(bare_client)
    _, (answer_msgs, _) = v2["llm"]
    assert not any("HYPOTHETICAL-PASSAGE" in m["content"] for m in answer_msgs)   # not in the answer prompt
    assert "HYPOTHETICAL-PASSAGE" not in r.text                                   # nor in what the API stores
    assert "hypothetical" not in v2["kwargs"][0]                                  # HyDE off: not searched

    monkeypatch.setenv("ASSISTANT_USE_HYDE", "1")
    v2["llm"].clear()
    r = ask(bare_client)
    assert v2["kwargs"][1]["hypothetical"] == HYPOTHETICAL                        # HyDE on: the search only
    _, (answer_msgs, _) = v2["llm"]
    assert not any("HYPOTHETICAL-PASSAGE" in m["content"] for m in answer_msgs)
    assert "HYPOTHETICAL-PASSAGE" not in r.text


def test_v2_asks_once_more_for_unusable_json_then_searches_the_question(bare_client, v2):
    replies = iter(["not json", understood(en="wheat aphids")])

    def fn(messages, as_json):
        v2["llm"].append((messages, as_json))
        return next(replies) if as_json else "Answer [1]."
    llm.set_fake_responder(fn)
    ask(bare_client)
    rewrite_calls = [m for m, as_json in v2["llm"] if as_json]
    assert len(rewrite_calls) == 2
    assert rewrite_calls[1][-1]["content"] == prompts.REWRITE_V2_RETRY
    assert rewrite_calls[1][-2] == {"role": "assistant", "content": "not json"}
    assert v2["search"] == [("aur tele ka kya karun?", ["wheat aphids"])]

    v2["llm"].clear()
    v2["search"].clear()
    v2["crops"].clear()
    v2["kwargs"].clear()
    respond(v2, "Answer [1].", rewrite=understood(en="گندم تیلا"))      # Urdu is not allowed either
    done = sse(ask(bare_client))[-1][1]
    assert sum(1 for _, as_json in v2["llm"] if as_json) == 2
    assert v2["search"] == [("aur tele ka kya karun?", None)] and v2["crops"] == [[]]
    assert v2["kwargs"] == [{}]
    assert done["rewrites"] == []


def test_v2_a_failing_model_searches_the_question_as_asked(bare_client, v2, monkeypatch):
    respond(v2, "Answer [1].")
    real_chat = llm.chat

    def chat(messages, **kw):
        if kw.get("purpose") == "rewrite":
            raise llm.LlmError("down", retryable=True)
        return real_chat(messages, **kw)
    monkeypatch.setattr(llm, "chat", chat)
    ask(bare_client)
    assert v2["search"] == [("aur tele ka kya karun?", None)]


def test_v2_the_scan_decides_the_crop_and_the_hint_only_hints(bare_client, v2):
    respond(v2, "Answer [1].", rewrite=understood(en="cotton aphid control", crop="cotton"))
    ask(bare_client, crop_hint="wheat")
    assert v2["crops"] == [[]] and v2["kwargs"][0]["prefer_crops"] == ["cotton"]   # the model, not the hint

    v2["crops"].clear()
    v2["search"].clear()
    v2["kwargs"].clear()
    ask(bare_client, scan={"label": "healthy wheat", "status": "healthy", "confidence_pct": 94})
    assert v2["crops"] == [["wheat"]]                     # the photo is a hard filter
    assert "prefer_crops" not in v2["kwargs"][0]
    assert v2["search"][0][1] == ["cotton aphid control"]


def test_v2_understanding_names_the_model_that_wrote_it(v2):
    respond(v2, "x", rewrite=understood())
    u = svc.understand_or_raise("aur tele ka kya karun?", [], None)
    assert u["model"] == "fake" and u["crop"] == "wheat"


def test_v2_is_off_by_default_and_a_known_search_skips_it(bare_client, calls, monkeypatch):
    respond(calls, "It is rust [2].", rewrite=understood())
    ask(bare_client)
    assert calls["search"] == [("aur tele ka kya karun?", ["wheat aphid control"])]
    assert calls["crops"] == [[]] and calls["kwargs"] == [{}]    # off: the older rewrite, no extras

    calls["llm"].clear()
    monkeypatch.setattr(config, "ASSISTANT_REWRITE_V2", True)
    bare_client.post(KNOWLEDGE, headers=AUTH, json={
        "question": "what now?", "search_for": {"query": "wheat leaf rust control", "rewrites": []}})
    assert all(not as_json for _, as_json in calls["llm"])


def test_v2_search_kwargs(monkeypatch):
    u = {"en": "wheat sowing time", "crop": "wheat", "topics": ["sowing_time"], "is_broad": False,
         "hypothetical": "Wheat is sown in November."}
    assert svc.v2_search_kwargs(u, "gandum kab bijain?") == {
        "rewrites": ["wheat sowing time"], "prefer_crops": ["wheat"], "topics": ["sowing_time"]}
    assert svc.v2_search_kwargs({**u, "crop": None, "topics": ["general"]}, "when to sow?") == {
        "rewrites": ["wheat sowing time"], "prefer_crops": ["wheat"]}            # named in the rewrite
    assert svc.v2_search_kwargs({**u, "en": "how to grow it", "crop": None, "topics": ["general"],
                                 "is_broad": True}, "how to grow it") == {
        "rewrites": ["how to grow it"], "is_broad": True}
    assert svc.v2_search_kwargs(u, "x", ["maize"])["crops"] == ["maize"]
    monkeypatch.setenv("ASSISTANT_USE_HYDE", "1")
    assert svc.v2_search_kwargs(u, "x")["hypothetical"] == "Wheat is sown in November."


def test_the_search_is_given_only_the_arguments_it_takes(monkeypatch):
    got = []

    class Conn:
        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

    class Engine:
        def connect(self):
            return Conn()

    def older(conn, query, *, rewrites=None, crops=None, limit=6):
        got.append(("older", rewrites, crops, limit))
        return {"results": []}

    def newer(conn, query, *, rewrites=None, crops=None, limit=6, prefer_crops=None, topics=None,
              is_broad=False, hypothetical=None):
        got.append(("newer", prefer_crops, topics, is_broad, limit))
        return {"results": []}

    monkeypatch.setattr(svc, "get_engine", lambda: Engine())
    extra = {"prefer_crops": ["wheat"], "topics": ["sowing_time"], "is_broad": True}
    monkeypatch.setattr(svc.kb_search, "search", older)
    svc.search("q", ["r"], [], **extra)
    monkeypatch.setattr(svc.kb_search, "search", newer)
    svc.search("q", ["r"], [], **extra)
    assert got == [("older", ["r"], None, svc.PASSAGES),
                   ("newer", ["wheat"], ["sowing_time"], True, svc.BROAD_PASSAGES)]


# ── C3: the passages the model reads, by reply language ──────────────────────────

def _twin(n, urdu, english, *, topic=None):
    hit = {"id": f"pb-pp-wheat:{n:04d}", "content": urdu, "lang": "ur", "crops": ["wheat"],
           "twin_group_id": f"pb-pp-wheat:{n:04d}", "urdu_text": urdu, "english_text": english,
           "citation": {"document": "pb-pp-wheat", "title": "Wheat production plan", "publisher": "Punjab",
                        "country": "PK", "edition": "2023-24", "doc_type": "production_plan",
                        "page_start": 6, "page_end": 6, "section": "شرح بیج"}}
    return {**hit, "topic": topic} if topic else hit


SEED = _twin(7, "گندم کی شرح بیج 50 کلو گرام فی ایکڑ رکھیں۔", "Keep the wheat seed rate at 50 kg per acre.",
             topic="seed_rate")


def test_english_replies_read_the_english_twin_and_cite_the_urdu_original(bare_client, calls):
    calls["hits"] = [SEED]
    respond(calls, "Use 50 kg per acre [1].")
    done = sse(bare_client.post(KNOWLEDGE, headers=AUTH, json={"question": "wheat seed rate?"}))[-1][1]
    system = calls["llm"][-1][0][0]["content"]
    assert "Keep the wheat seed rate at 50 kg per acre." in system and "گندم کی شرح بیج" not in system
    assert "[1] (PK · Wheat production plan (2023-24), p. 6 (translated from Urdu)) (topic: seed_rate)" in system
    assert done["citations"][0]["chunkId"] == "pb-pp-wheat:0007" and done["citations"][0]["translated"] is True
    assert done["citations"][0]["pageStart"] == 6 and done["citations"][0]["lang"] == "ur"


def test_urdu_replies_read_the_urdu_text(bare_client, calls):
    calls["hits"] = [SEED]
    respond(calls, "50 کلو فی ایکڑ [1]")
    done = sse(bare_client.post(KNOWLEDGE, headers=AUTH, json={"question": "شرح بیج؟", "lang": "ur"}))[-1][1]
    system = calls["llm"][-1][0][0]["content"]
    assert "گندم کی شرح بیج 50 کلو گرام" in system and "Keep the wheat seed rate" not in system
    assert "p. 6 (translated from Urdu)" not in system and "p. 6 · شرح بیج" in system
    assert done["citations"][0]["translated"] is False


def test_a_joined_neighbour_about_spraying_does_not_add_the_safety_line(bare_client, calls):
    joined = {**SEED, "content": SEED["content"] + "\nسپرے کریں", "own_content": SEED["content"],
              "expanded_ids": ["pb-pp-wheat:0008"]}
    calls["hits"] = [joined]
    respond(calls, "Use 50 kg per acre [1].")
    done = sse(bare_client.post(KNOWLEDGE, headers=AUTH, json={"question": "wheat seed rate?"}))[-1][1]
    assert prompts.SAFETY_LINE["en"] not in done["content"]
    calls["hits"] = [{**joined, "own_content": joined["content"]}]      # its own text mentions spraying
    done = sse(bare_client.post(KNOWLEDGE, headers=AUTH, json={"question": "wheat seed rate?"}))[-1][1]
    assert done["content"].endswith(prompts.SAFETY_LINE["en"])


def test_prompt_v2_and_roman_urdu_from_urdu_follow_their_flags(bare_client, calls, monkeypatch):
    calls["hits"] = [SEED]
    respond(calls, "Beej 50 kilo fi acre rakhen [1].")
    body = {"question": "gandum ka beej kitna?", "lang": "roman_ur"}
    done = sse(bare_client.post(KNOWLEDGE, headers=AUTH, json=body))[-1][1]
    system = calls["llm"][-1][0][0]["content"]
    assert "How to write" not in system and "گندم کی شرح بیج" not in system      # both off by default
    assert done["citations"][0]["translated"] is True

    monkeypatch.setenv("ASSISTANT_PROMPT_V2", "1")
    monkeypatch.setenv("ASSISTANT_ROMAN_FROM_URDU", "1")
    done = sse(bare_client.post(KNOWLEDGE, headers=AUTH, json=body))[-1][1]
    system = calls["llm"][-1][0][0]["content"]
    assert "How to write" in system and "گندم کی شرح بیج 50 کلو گرام" in system
    assert "Keep the wheat seed rate at 50 kg per acre." in system           # the translation, beside it
    assert done["citations"][0]["translated"] is False and done["citations"][0]["chunkId"] == "pb-pp-wheat:0007"


def test_a_broad_question_gets_a_longer_answer(bare_client, v2, monkeypatch):
    budgets = []
    real_stream = llm.stream

    def stream(messages, out, **kw):
        budgets.append(kw.get("max_tokens"))
        yield from real_stream(messages, out, **kw)
    monkeypatch.setattr(llm, "stream", stream)
    respond(v2, "1. Varieties [1].", rewrite=understood(en="how to grow wheat", topics=["general"], is_broad=True))
    ask(bare_client, question="gandum kaise ugayen?")
    assert v2["kwargs"][0]["is_broad"] is True
    system = v2["llm"][-1][0][0]["content"]
    assert "up to 450 words" in system and budgets[-1] == svc.BROAD_MAX_TOKENS


# ── C4: the number check ────────────────────────────────────────────────────────

@pytest.fixture()
def checked(calls, monkeypatch):
    monkeypatch.setenv("ASSISTANT_NUMBER_CHECK", "1")
    calls["hits"] = [SEED]
    return calls


def answers(calls, *texts):
    """The answer calls return these in turn (the last one repeats); only they are recorded."""
    replies = list(texts)

    def fn(messages, as_json):
        if as_json:                                      # the (older) rewrite
            return '{"en": "wheat seed rate", "ur": "گندم شرح بیج"}'
        calls["llm"].append((messages, as_json))
        return replies.pop(0) if len(replies) > 1 else replies[0]
    llm.set_fake_responder(fn)


def ask_checked(client, question="wheat seed rate?"):
    events = sse(client.post(KNOWLEDGE, headers=AUTH, json={"question": question}))
    tokens = "".join(d["text"] for e, d in events if e == "token")
    assert events[-1][0] == "done" and tokens == events[-1][1]["content"]   # sent only what is kept
    return events[-1][1]


def test_supported_numbers_pass_the_check_once(bare_client, checked):
    answers(checked, "1. Sow 50 kg per acre [1], as the 2023-24 plan says (p. 6). Call 0800-17000.")
    done = ask_checked(bare_client)
    assert len(checked["llm"]) == 1
    assert done["content"].startswith("1. Sow 50 kg per acre [1]")
    assert not any("figures" in w for w in done["warnings"])


def test_a_wrong_number_is_regenerated_with_a_stricter_instruction(bare_client, checked, caplog):
    answers(checked, "Sow 60 kg per acre [1].", "Sow 50 kg per acre [1].")
    done = ask_checked(bare_client)
    assert done["content"] == "Sow 50 kg per acre [1]."
    first, second = checked["llm"]
    assert "## Correction" not in first[0][0]["content"]
    assert "## Correction" in second[0][0]["content"] and "60" in second[0][0]["content"]
    assert any("number check failed" in r.getMessage() for r in caplog.records)


def test_a_number_still_wrong_is_dropped_with_a_warning(bare_client, checked):
    keep = ("Use certified seed of a recommended variety, bought from a registered dealer, and clean and "
            "grade it well before sowing [1].")
    answers(checked, keep + " Sow 60 kg per acre [1].")
    done = ask_checked(bare_client)
    assert len(checked["llm"]) == 2
    assert done["content"] == keep
    assert prompts.NUMBERS_REMOVED_WARNING in done["warnings"]


def test_dropping_most_of_an_answer_keeps_it_with_a_visible_warning(bare_client, checked):
    # Gate 2: the healthy-photo answer was cut down to its introduction.
    text = "Here is the care [1]: sow 60 kg per acre, irrigate after 25 days and add 3 bags of urea [1]."
    answers(checked, text)
    done = ask_checked(bare_client)
    assert done["content"] == text
    assert prompts.NUMBERS_UNCHECKED_WARNING in done["warnings"]


def test_an_answer_that_is_all_wrong_numbers_is_kept_with_a_visible_warning(bare_client, checked):
    answers(checked, "Sow 60 kg per acre [1].")
    done = ask_checked(bare_client)
    assert done["content"] == "Sow 60 kg per acre [1]."
    assert prompts.NUMBERS_UNCHECKED_WARNING in done["warnings"]


def test_without_the_flag_nothing_is_checked(bare_client, calls):
    calls["hits"] = [SEED]
    answers(calls, "Sow 60 kg per acre [1].")
    done = ask_checked(bare_client)
    assert len(calls["llm"]) == 1 and done["content"] == "Sow 60 kg per acre [1]."


# ── C5: every model failed ──────────────────────────────────────────────────────

def _models_down(monkeypatch):
    def down(messages, out, **kw):
        raise llm.LlmError("The assistant could not reach its language model.", status=503, retryable=True)
        yield  # pragma: no cover
    monkeypatch.setattr(llm, "stream", down)


@pytest.mark.parametrize("number_check", ["0", "1"])
def test_when_every_model_fails_the_passages_are_the_answer(bare_client, calls, monkeypatch, number_check):
    monkeypatch.setenv("ASSISTANT_NUMBER_CHECK", number_check)
    _models_down(monkeypatch)
    calls["hits"] = [SEED, *HITS]
    events = sse(bare_client.post(KNOWLEDGE, headers=AUTH, json={"question": "wheat seed rate?"}))
    assert [e for e, _ in events if e == "error"] == []
    kind, done = events[-1]
    assert kind == "done" and "".join(d["text"] for e, d in events if e == "token") == done["content"]
    assert done["content"].startswith(prompts.EXTRACTS_INTRO["en"])
    assert "[1] Keep the wheat seed rate at 50 kg per acre." in done["content"]
    assert "40 g per acre" not in done["content"] and prompts.DOSE_REMOVED in done["content"]   # IN: redacted
    assert [c["chunkId"] for c in done["citations"]] == ["pb-pp-wheat:0007", "doc-in:0001", "doc-pk:0002"]
    assert prompts.MODELS_FAILED_WARNING in done["warnings"] and done["model"] is None
    assert done["content"].endswith(prompts.SAFETY_LINE["en"])          # the extracts are about spraying


def test_when_every_model_fails_and_nothing_was_found_the_helpline_is_given(bare_client, calls, monkeypatch):
    _models_down(monkeypatch)
    calls["hits"] = []
    done = sse(bare_client.post(KNOWLEDGE, headers=AUTH, json={"question": "x?", "lang": "roman_ur"}))[-1][1]
    assert done["content"] == prompts.NO_EXTRACTS["roman_ur"] and done["citations"] == []
    assert prompts.MODELS_FAILED_WARNING in done["warnings"]


def test_an_answer_that_cites_nothing_is_checked_against_every_passage_shown(bare_client, checked):
    # Gate 2: an uncited answer had an empty source, so every number counted as made up.
    answers(checked, "Keep the wheat seed rate at 50 kg per acre.")
    done = ask_checked(bare_client)
    assert done["content"] == "Keep the wheat seed rate at 50 kg per acre."
    assert prompts.NUMBERS_REMOVED_WARNING not in done["warnings"]
    assert prompts.NUMBERS_UNCHECKED_WARNING not in done["warnings"]


def test_v2_the_crop_the_question_names_beats_the_models_reading(bare_client, v2):
    # Gate 2: the model read کماد (sugarcane) as maize.
    respond(v2, "Answer [1].", rewrite=understood(en="maize sowing time", crop="maize", topics=["sowing_time"]))
    ask(bare_client, question="کماد کی کاشت کب کریں؟", lang="ur")
    assert v2["kwargs"][0]["prefer_crops"] == ["sugarcane"]
    rewrite_system = v2["llm"][0][0][0]["content"]
    assert "names the crop sugarcane" in rewrite_system
