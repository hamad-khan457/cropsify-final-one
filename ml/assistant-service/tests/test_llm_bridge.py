"""LLM_PROVIDER=bridge: requests written to a folder, replies read back (no network, no key)."""
from __future__ import annotations

import json
import sys
import threading
import time
from pathlib import Path

import pytest

from app import config
from app.services import llm

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import llm_bridge  # noqa: E402

TOOLS = [{"type": "function", "function": {
    "name": "get_tasks", "description": "Open tasks.",
    "parameters": {"type": "object", "properties": {"days": {"type": "integer"}}, "required": []}}}]


@pytest.fixture
def bridge(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "LLM_PROVIDER", "bridge")
    monkeypatch.setenv("LLM_BRIDGE_DIR", str(tmp_path))
    monkeypatch.setenv("LLM_BRIDGE_TIMEOUT_S", "5")
    return tmp_path


def answer_with(folder: Path, reply: dict, seen: list | None = None) -> threading.Thread:
    def run():
        for _ in range(200):
            waiting = llm_bridge.pending(folder)
            if waiting:
                request = json.loads(waiting[0].read_text(encoding="utf-8"))
                if seen is not None:
                    seen.append(request)
                llm_bridge.cmd_reply(folder, request["id"], json.dumps(reply))
                return
            time.sleep(0.05)
    t = threading.Thread(target=run)
    t.start()
    return t


def test_tool_calls_come_back_parsed(bridge):
    seen = []
    t = answer_with(bridge, {"tool_calls": [{"name": "get_tasks", "arguments": {"days": 7}}]}, seen)
    out = llm.chat([{"role": "system", "content": "rules"}, {"role": "user", "content": "rain"}],
                   purpose="agent", tools=TOOLS, temperature=0)
    t.join()
    assert out.model == "bridge:subagent"
    assert [(c["name"], c["arguments"]) for c in out.tool_calls] == [("get_tasks", {"days": 7})]
    assert out.tool_calls[0]["id"].startswith("call_")
    assert out.finish_reason == "tool_calls"
    assert seen[0]["purpose"] == "agent" and seen[0]["tools"] == TOOLS


def test_text_reply_finishes(bridge):
    t = answer_with(bridge, {"text": "Nothing needed doing; I made no change."})
    out = llm.chat([{"role": "user", "content": "x"}], purpose="agent")
    t.join()
    assert out.text == "Nothing needed doing; I made no change." and out.tool_calls == []


def test_no_answer_in_time_is_an_llm_error(bridge, monkeypatch):
    monkeypatch.setenv("LLM_BRIDGE_TIMEOUT_S", "0.3")
    with pytest.raises(llm.LlmError):
        llm.chat([{"role": "user", "content": "x"}], purpose="agent")


def test_error_reply_is_an_llm_error(bridge):
    t = answer_with(bridge, {"error": "rate limited"})
    with pytest.raises(llm.LlmError, match="rate limited"):
        llm.chat([{"role": "user", "content": "x"}], purpose="agent")
    t.join()


def test_bridge_counts_as_configured_and_never_needs_a_key(bridge, monkeypatch):
    for key in ("GEMINI_API_KEY", "GROQ_API_KEY", "OPENROUTER_API_KEY"):
        monkeypatch.setattr(config, key, "")
    monkeypatch.setattr(config, "ASSISTANT_AGENT_CHAIN", "gemini:gemini-3.5-flash-lite")
    assert llm.configured("agent")
    assert llm.status()["provider"] == "bridge"


def test_show_prints_rules_once_and_only_new_messages():
    system = "RULES\nThis is the last round: no tools are available now. Write the summary." \
             "\n\n## Facts\n\n- today 2026-12-05"
    first = {"id": "a", "purpose": "agent", "tools": TOOLS,
             "messages": [{"role": "system", "content": system.replace(
                 "\nThis is the last round: no tools are available now. Write the summary.", "")},
                          {"role": "user", "content": "heavy rain"}]}
    state: dict = {}
    text = llm_bridge.show(first, state)
    assert "SYSTEM RULES" in text and "get_tasks(days?: integer)" in text and "today 2026-12-05" in text

    second = {"id": "b", "purpose": "agent", "tools": TOOLS, "messages": [
        *first["messages"],
        {"role": "assistant", "content": None,
         "tool_calls": [{"id": "c1", "function": {"name": "get_tasks", "arguments": "{}"}}]},
        {"role": "tool", "tool_call_id": "c1", "content": '{"open_count": 1}'}]}
    text = llm_bridge.show(second, state)
    assert "SYSTEM RULES" not in text and "TOOLS" not in text and "FACTS" not in text
    assert '{"open_count": 1}' in text and "heavy rain" not in text

    final = {**second, "id": "c", "messages": [{"role": "system", "content": system}, *second["messages"][1:],
                                               {"role": "user", "content": "please fix the call"}]}
    text = llm_bridge.show(final, state)
    assert "FINAL ROUND" in text and "SYSTEM RULES" not in text and "please fix the call" in text


def test_a_second_run_with_the_same_facts_is_shown_as_a_new_run():
    """Shadow then live on one farm: the same facts and trigger, and the second run must show them."""
    system = "RULES\n\n## Facts\n\n- today 2026-12-05"
    start = {"id": "a", "purpose": "agent", "tools": TOOLS,
             "messages": [{"role": "system", "content": system}, {"role": "user", "content": "heavy rain"}]}
    state: dict = {}
    llm_bridge.show(start, state)
    llm_bridge.show({**start, "id": "b", "messages": [
        *start["messages"],
        {"role": "assistant", "content": None,
         "tool_calls": [{"id": "c1", "function": {"name": "get_tasks", "arguments": "{}"}}]},
        {"role": "tool", "tool_call_id": "c1", "content": "{}"}]}, state)
    again = llm_bridge.show({**start, "id": "c"}, state)
    assert "NEW RUN: FACTS" in again and "heavy rain" in again
