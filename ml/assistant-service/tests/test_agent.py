"""POST /agent/step: one round of the farm agent, with the fake model scripted round by round.

No database and no network: the fake (LLM_PROVIDER=fake, conftest) answers from a list of
scripted replies and records every request it was sent (llm.fake_requests).
"""
from __future__ import annotations

import json

import pytest

from app import config
from app.models_agent import AgentStepRequest
from app.services import agent, llm, prompts
from tests.harness import API, AUTH

STEP = f"{API}/agent/step"

READ = {"name": "get_tasks", "description": "The parcel's open and recent tasks.",
        "parameters": {"type": "object", "properties": {}, "additionalProperties": False}}
UPDATE = {"name": "update_task", "write": True, "description": "Change one task.",
          "parameters": {"type": "object", "additionalProperties": False, "required": ["task", "reason"],
                         "properties": {"task": {"type": "string", "pattern": "^t[0-9]{1,3}$"},
                                        "due_date": {"type": "string", "pattern": "^[0-9]{4}-[0-9]{2}-[0-9]{2}$"},
                                        "priority": {"type": "string", "enum": ["low", "medium", "high", "urgent"]},
                                        "add_note": {"type": "string", "maxLength": 500},
                                        "reason": {"type": "string", "maxLength": 300}}}}
NOTIFY = {"name": "notify", "write": True, "description": "Tell the manager or the landowner something.",
          "parameters": {"type": "object", "required": ["to", "text_en", "text_ur", "reason"],
                         "properties": {"to": {"type": "string", "enum": ["manager", "landowner"]},
                                        "text_en": {"type": "string"}, "text_ur": {"type": "string"},
                                        "reason": {"type": "string"}}}}
TASKS_RESULT = json.dumps({"tasks": [{"ref": "t1", "title": "Irrigate North field", "due": "2026-12-06",
                                      "due_in_days": 1, "status": "assigned"}],
                           "rain_yesterday_mm": 18})


def body(**over) -> dict:
    base = {
        "triggers": [{"type": "heavy_rain", "reason": "rain 18 mm recorded yesterday on p1"}],
        "context": ["Parcel p1: wheat, 12.5 acres, plan active",
                    "Today: Saturday 2026-12-05 (Pakistan time). Next days: Sun 2026-12-06, Mon 2026-12-07, "
                    "Tue 2026-12-08",
                    "Policy: you may move due dates by up to 3 days alone."],
        "tools": [READ, UPDATE, NOTIFY],
        "transcript": [],
    }
    base.update(over)
    return base


def after_reading(**over) -> dict:
    return body(transcript=[
        {"role": "assistant", "tool_calls": [{"id": "c1", "name": "get_tasks", "arguments": {}}]},
        {"role": "tool", "tool_call_id": "c1", "name": "get_tasks", "content": TASKS_RESULT}], **over)


def call(name: str, arguments, id: str | None = None) -> dict:
    return {"name": name, "arguments": arguments, **({"id": id} if id else {})}


@pytest.fixture()
def script():
    """script(reply, reply, ...): the fake answers each request with the next reply."""
    replies: list = []

    def responder(messages, as_json):
        return replies.pop(0) if replies else "Nothing else to do."

    def load(*items):
        replies.extend(items)
        llm.set_fake_responder(responder)
        return llm.fake_requests

    yield load
    llm.set_fake_responder(None)


def move(reason="18 mm of rain fell yesterday, so the field does not need water before Tuesday.",
         due="2026-12-08", **extra) -> dict:
    return call("update_task", {"task": "t1", "due_date": due, "reason": reason, **extra}, id="c2")


# ---------------------------------------------------------------------------
# The endpoint
# ---------------------------------------------------------------------------

def test_the_endpoint_needs_the_service_token(bare_client):
    assert bare_client.post(STEP, json=body()).status_code == 401


def test_a_round_returns_checked_tool_calls_with_the_prompt_version(bare_client, script):
    sent = script({"tool_calls": [call("get_tasks", {}, id="c1")]})
    r = bare_client.post(STEP, headers=AUTH, json=body())
    assert r.status_code == 200, r.text
    data = r.json()
    assert data["type"] == "tool_calls" and data["prompt_version"] == prompts.AGENT_PROMPT_VERSION
    assert data["calls"] == [{"id": "c1", "name": "get_tasks", "arguments": {}, "extra_content": None}]
    assert data["model"] == "fake" and data["repaired"] is False and data["dropped"] == []
    req = sent[-1]
    assert req["purpose"] == "agent" and req["tool_choice"] == "auto"
    assert [t["function"]["name"] for t in req["tools"]] == ["get_tasks", "update_task", "notify"]
    assert "write" not in req["tools"][1]["function"]           # our flag is not sent to the model
    system, user = req["messages"][0]["content"], req["messages"][1]["content"]
    assert "Parcel p1: wheat" in system and "heavy rain was recorded: rain 18 mm" in user


def test_the_transcript_goes_back_as_tool_calls_and_results_with_their_signature(bare_client, script):
    sent = script("Moved nothing.")
    transcript = [{"role": "assistant", "tool_calls": [
                      {"id": "c1", "name": "get_tasks", "arguments": {},
                       "extra_content": {"google": {"thought_signature": "sig"}}}]},
                  {"role": "tool", "tool_call_id": "c1", "name": "get_tasks", "content": TASKS_RESULT}]
    assert bare_client.post(STEP, headers=AUTH, json=body(transcript=transcript)).status_code == 200
    assistant, tool = sent[-1]["messages"][2:4]
    assert assistant["tool_calls"] == [{"id": "c1", "type": "function",
                                        "function": {"name": "get_tasks", "arguments": "{}"},
                                        "extra_content": {"google": {"thought_signature": "sig"}}}]
    assert tool == {"role": "tool", "tool_call_id": "c1", "content": TASKS_RESULT}


def test_a_reply_without_tool_calls_is_the_summary(bare_client, script):
    script("18 mm of rain fell, but no task depended on it, so nothing needed doing.")
    data = bare_client.post(STEP, headers=AUTH, json=after_reading()).json()
    assert data["type"] == "done" and data["calls"] == []
    assert data["summary"].startswith("18 mm of rain fell")


def test_the_final_round_lets_no_tool_be_called(bare_client, script):
    sent = script({"text": "Moved the irrigation task.", "tool_calls": [call("get_tasks", {})]})
    data = bare_client.post(STEP, headers=AUTH, json=after_reading(final=True)).json()
    assert data["type"] == "done" and data["summary"] == "Moved the irrigation task." and data["calls"] == []
    assert sent[-1]["tool_choice"] == "none"
    assert "last round" in sent[-1]["messages"][0]["content"]


def test_an_empty_summary_is_replaced_in_the_landowners_language(bare_client, script):
    script("")
    data = bare_client.post(STEP, headers=AUTH, json=after_reading(final=True, lang="ur")).json()
    assert data["summary"] == agent.NO_SUMMARY["ur"]


def test_requests_outside_the_contract_are_refused(bare_client):
    assert bare_client.post(STEP, headers=AUTH, json=body(triggers=[])).status_code == 422
    assert bare_client.post(STEP, headers=AUTH, json=body(tools=[READ] * 11)).status_code == 422
    big = [{"role": "tool", "tool_call_id": "c1", "content": "x" * 4001}]
    assert bare_client.post(STEP, headers=AUTH, json=body(transcript=big)).status_code == 422
    assert bare_client.post(STEP, headers=AUTH, json=body(context=["x"] * 31)).status_code == 422


def test_an_unconfigured_agent_model_is_a_503(bare_client, monkeypatch):
    monkeypatch.setattr(config, "LLM_PROVIDER", "openrouter")
    monkeypatch.setattr(config, "ASSISTANT_AGENT_CHAIN", "gemini:gemini-3.5-flash-lite")
    monkeypatch.setattr(config, "GEMINI_API_KEY", "")
    r = bare_client.post(STEP, headers=AUTH, json=body())
    assert r.status_code == 503 and r.json()["detail"]["code"] == "LLM_NOT_CONFIGURED"


# ---------------------------------------------------------------------------
# Bad calls: repaired once, then refused
# ---------------------------------------------------------------------------

def test_a_bad_call_is_repaired_once(bare_client, script):
    sent = script({"tool_calls": [call("update_task", {"task": "irrigation", "reason": "rain"})]},
                  {"tool_calls": [move()]})
    data = bare_client.post(STEP, headers=AUTH, json=after_reading()).json()
    assert data["type"] == "tool_calls" and data["repaired"] is True
    assert data["calls"][0]["arguments"]["task"] == "t1"
    correction = sent[-1]["messages"][-1]
    assert correction["role"] == "user" and "`task` must match" in correction["content"]


def test_unknown_tools_and_unparsable_arguments_are_problems():
    specs = {t["name"]: agent.ToolSpec(**t) for t in (READ, UPDATE)}
    calls = [llm.finish_tool_call({"name": "delete_everything", "arguments": "{}"}),
             llm.finish_tool_call({"name": "update_task", "arguments": "{oops"}),
             llm.finish_tool_call({"name": "update_task", "arguments": {"task": "t1", "reason": "r", "colour": "red",
                                                                        "priority": "extreme"}})]
    usable, problems, dropped = agent._sort(calls, specs)
    assert usable == [] and len(dropped) == 3
    assert problems == ["delete_everything is not one of the tools",
                        "update_task: the arguments are not a JSON object",
                        "update_task: `colour` is not a parameter",
                        "update_task: `priority` must be one of: low, medium, high, urgent"]


def test_calls_still_unusable_after_the_repair_are_a_422(bare_client, script):
    bad = {"tool_calls": [call("update_task", {"reason": "no task named"})]}
    script(bad, bad)
    r = bare_client.post(STEP, headers=AUTH, json=after_reading())
    assert r.status_code == 422 and r.json()["detail"]["code"] == "AGENT_BAD_TOOL_CALL"


def test_after_the_repair_the_usable_calls_go_and_the_rest_are_reported(bare_client, script):
    script({"tool_calls": [call("get_weather", {})]},
           {"tool_calls": [call("get_tasks", {}), call("get_weather", {})]})
    data = bare_client.post(STEP, headers=AUTH, json=body()).json()
    assert [c["name"] for c in data["calls"]] == ["get_tasks"]
    assert data["dropped"] == [{"name": "get_weather", "why": "get_weather is not one of the tools"}]


def test_call_ids_stay_unique_across_rounds(bare_client, script):
    script({"tool_calls": [call("get_tasks", {}, id="c1")]})
    data = bare_client.post(STEP, headers=AUTH, json=after_reading()).json()
    assert data["calls"][0]["id"] == "r2_1"


# ---------------------------------------------------------------------------
# The number check on write calls
# ---------------------------------------------------------------------------

def test_numbers_copied_from_the_data_pass_including_dates_written_out(bare_client, script):
    script({"tool_calls": [move(reason="18 mm of rain fell yesterday; moved to Tuesday 8 Dec.")]})
    data = bare_client.post(STEP, headers=AUTH, json=after_reading()).json()
    assert data["repaired"] is False and data["removed"] == []
    assert data["calls"][0]["arguments"]["reason"] == "18 mm of rain fell yesterday; moved to Tuesday 8 Dec."


def test_an_invented_number_is_asked_again_then_cut(bare_client, script):
    invented = move(reason="18 mm of rain fell yesterday. The soil holds 40% moisture now.")
    sent = script({"tool_calls": [invented]}, {"tool_calls": [invented]})
    data = bare_client.post(STEP, headers=AUTH, json=after_reading()).json()
    assert data["repaired"] is True and len(sent) == 2
    assert "40" in sent[-1]["messages"][-1]["content"]
    assert data["calls"][0]["arguments"]["reason"] == "18 mm of rain fell yesterday."
    assert data["removed"] == ["The soil holds 40% moisture now."]


def test_the_stricter_round_is_used_when_it_fixes_the_numbers(bare_client, script):
    script({"tool_calls": [move(reason="25 mm of rain fell.")]}, {"tool_calls": [move()]})
    data = bare_client.post(STEP, headers=AUTH, json=after_reading()).json()
    assert data["repaired"] is True and data["removed"] == []
    assert data["calls"][0]["arguments"]["reason"].startswith("18 mm")


def test_a_write_whose_message_is_only_invented_numbers_is_dropped(bare_client, script):
    bad = call("notify", {"to": "manager", "text_en": "Expect 30 mm more rain.", "text_ur": "مزید بارش متوقع ہے۔",
                          "reason": "18 mm fell yesterday."}, id="n1")
    script({"tool_calls": [bad]}, {"tool_calls": [bad]})
    data = bare_client.post(STEP, headers=AUTH, json=after_reading()).json()
    assert data["type"] == "done" and data["calls"] == []
    assert data["dropped"] == [{"name": "notify", "why": "`text_en` stated only numbers not in the data"}]


def test_an_optional_note_that_is_only_invented_numbers_is_removed_and_the_call_kept(bare_client, script):
    noted = move(add_note="Water again in 9 days.")
    script({"tool_calls": [noted]}, {"tool_calls": [noted]})
    data = bare_client.post(STEP, headers=AUTH, json=after_reading()).json()
    assert data["calls"][0]["arguments"].get("add_note") is None
    assert data["calls"][0]["arguments"]["due_date"] == "2026-12-08"


def test_read_calls_and_the_summary_are_not_asked_again(bare_client, script):
    sent = script({"tool_calls": [call("get_tasks", {})]})
    bare_client.post(STEP, headers=AUTH, json=body())
    assert len(sent) == 1
    sent = script("50 mm fell. Nothing needed doing.")
    data = bare_client.post(STEP, headers=AUTH, json=after_reading(final=True)).json()
    assert len(sent) == 1 and data["summary"] == "Nothing needed doing."
    assert data["removed"] == ["50 mm fell."]


def test_the_source_has_the_facts_triggers_tool_results_and_dates_written_out():
    req = AgentStepRequest(**after_reading())
    text = agent.source_text(req)
    assert "Parcel p1" in text and "rain 18 mm recorded" in text and "Irrigate North field" in text
    assert "6 December 2026; December 6" in text and "8 December 2026; December 8" in text


def test_usage_adds_up_over_the_repair(script):
    script({"tool_calls": [call("nope", {})]}, {"tool_calls": [call("get_tasks", {})]})
    out = agent.step(AgentStepRequest(**body()))
    assert out.usage == {"prompt": 0, "completion": 0} and out.repaired


# ---------------------------------------------------------------------------
# The summary may only claim changes the run made
# ---------------------------------------------------------------------------

def _after_writing(status: str, name: str = "update_task") -> dict:
    """A run that read the tasks, then made one write call answered with `status`."""
    args = {"task": "t1", "due_date": "2026-12-08", "reason": "18 mm of rain fell yesterday."}
    return body(transcript=after_reading()["transcript"] + [
        {"role": "assistant", "tool_calls": [{"id": "c2", "name": name, "arguments": args}]},
        {"role": "tool", "tool_call_id": "c2", "name": name, "content": json.dumps({"status": status})}])


def test_a_claimed_change_with_no_write_call_is_taken_out(bare_client, script):
    script("I checked the tasks after 18 mm of rain. I proposed cancelling the irrigation task.")
    data = bare_client.post(STEP, headers=AUTH, json=after_reading()).json()
    assert data["summary"] == "I checked the tasks after 18 mm of rain."
    assert data["unbacked"] == ["I proposed cancelling the irrigation task."]


def test_a_summary_made_only_of_false_claims_says_no_change_was_made(bare_client, script):
    script("میں نے آبپاشی کا کام منسوخ کرنے کی تجویز دی۔")
    data = bare_client.post(STEP, headers=AUTH, json=after_reading(lang="ur")).json()
    assert data["summary"] == agent.NO_CHANGE["ur"] and len(data["unbacked"]) == 1


def test_claims_backed_by_a_write_call_stay_and_a_refused_call_backs_nothing(bare_client, script):
    script("I moved the irrigation task to 2026-12-08 because 18 mm of rain fell.")
    data = bare_client.post(STEP, headers=AUTH, json=_after_writing("shadow")).json()
    assert data["unbacked"] == [] and data["summary"].startswith("I moved")

    script("I moved the irrigation task to 2026-12-08 because 18 mm of rain fell.")
    data = bare_client.post(STEP, headers=AUTH, json=_after_writing("refused")).json()
    assert data["summary"] == agent.NO_CHANGE["en"]


def test_a_claim_of_another_kind_of_change_is_taken_out(bare_client, script):
    script("I moved the irrigation task to 2026-12-08. I also notified the manager.")
    data = bare_client.post(STEP, headers=AUTH, json=_after_writing("done")).json()
    assert data["summary"] == "I moved the irrigation task to 2026-12-08."
    assert data["unbacked"] == ["I also notified the manager."]


def test_each_claim_is_matched_to_the_tool_that_makes_it():
    note = "I added a note to the DAP task t3 about the 25 mm of rain."
    assert agent.unbacked_claims(note, {"update_task"}) == (note, [])
    created = "I created a new scouting task for zone 1."
    assert agent.unbacked_claims(created, {"create_task"}) == (created, [])
    assert agent.unbacked_claims(created, {"update_task"}) == ("", [created])


def test_negations_and_third_person_sentences_are_not_claims():
    made: set[str] = set()
    for text in ["I did not move the task: 18 mm is enough for now.",
                 "No change was needed. The satellite raised an alert last week.",
                 "I made no change because the irrigation task already fits the rain.",
                 "That task already covers it, so I left it alone rather than add a note to it.",
                 "I kept t3 as it is."]:
        assert agent.unbacked_claims(text, made) == (text, [])


def test_the_prompt_asks_for_judgement_and_honest_summaries():
    text = prompts.agent_prompt(["Parcel p1"], lang="en")
    assert prompts.AGENT_PROMPT_VERSION == "agent-v3"
    assert "reason to look, not an order to act" in text and "Never add an inspection beside an open disease" in text
    assert "if you made no write call, say that you made no change" in text
