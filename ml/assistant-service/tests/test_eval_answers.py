"""scripts/eval_answers.py without a model or a database: what a record keeps, when a
question is answered again, and the side-by-side comparison."""
from __future__ import annotations

import json

from scripts import eval_answers as ea


def _q(i="q1", **kw):
    return {"id": i, "lang": "en", "question": f"question {i}", **kw}


def _answer(model="gemini:x"):
    def answer(q):
        return {"content": f"answer to {q['id']} [1]", "citations": [{"n": 1}], "warnings": [], "model": model,
                "rewrites": ["r"], "understanding": None, "seconds": 1.0,
                "passages": [{"n": 1, "id": "w:7", "document": "w", "country": "PK", "expanded_ids": ["w:8"],
                              "rerank": None}]}
    return answer


def test_the_cache_key_changes_with_the_flags_and_chains_but_not_with_secrets():
    q = _q()
    base = ea.cache_key(q, {})
    assert ea.cache_key(q, {"ASSISTANT_PROMPT_V2": "1"}) != base
    assert ea.cache_key(q, {"ASSISTANT_ANSWER_CHAIN": "gemini:a"}) != base
    assert ea.cache_key(q, {"GEMINI_API_KEY": "secret"}) == base
    assert "GEMINI_API_KEY" not in ea.settings({"GEMINI_API_KEY": "secret"})


def test_a_run_resumes_and_answers_again_under_new_settings(tmp_path):
    out = tmp_path / "answers_t.jsonl"
    assert ea.run([_q("a"), _q("b")], out, answer=_answer(), env={}) == (2, 0)
    assert ea.run([_q("a"), _q("b")], out, answer=_answer(), env={}) == (0, 2)
    assert ea.run([_q("a")], out, answer=_answer(), env={"ASSISTANT_PROMPT_V2": "1"}) == (1, 0)
    records = ea.read_jsonl(out)
    assert len(records) == 3 and records[0]["passages"][0]["expanded_ids"] == ["w:8"]


def test_extracts_from_failed_models_are_not_kept_and_two_failures_stop_the_run(tmp_path):
    out = tmp_path / "answers_t.jsonl"
    assert ea.run([_q("a"), _q("b"), _q("c")], out, answer=_answer(model=None), env={}) == (0, 0)
    assert ea.read_jsonl(out) == []


def test_the_comparison_puts_both_answers_side_by_side_with_grading_lines(tmp_path):
    out_a, out_b = tmp_path / "a.jsonl", tmp_path / "b.jsonl"
    ea.run([_q("a")], out_a, answer=_answer("m1"), env={})
    ea.run([_q("a"), _q("b")], out_b, answer=_answer("m2"), env={"ASSISTANT_PROMPT_V2": "1"})
    md = ea.compare("base", ea.read_jsonl(out_a), "v2", ea.read_jsonl(out_b))
    assert "## a (en): question a" in md and "### base" in md and "### v2" in md
    assert "*(not answered)*" in md                  # b exists only in the second run
    assert "[1] w:7 +1" in md and "correct: ___" in md


def test_the_question_set_has_the_gate2_questions_and_the_follow_ups():
    questions = ea.read_jsonl(ea.QUESTIONS)
    ids = [q["id"] for q in questions]
    assert len([i for i in ids if i.startswith("gate2-")]) == 32 and len(set(ids)) == len(ids)
    assert {q["lang"] for q in questions} == {"en", "ur", "roman_ur"}
    assert all(q.get("history") for q in questions if q["id"].startswith("followup-"))
    json.dumps(questions)


def test_a_run_on_the_fake_model_is_refused():
    assert ea.real_provider({}) and ea.real_provider({"LLM_PROVIDER": "openrouter"})
    assert not ea.real_provider({"LLM_PROVIDER": "fake"}) and not ea.real_provider({"LLM_PROVIDER": " Fake "})


def test_a_pause_comes_between_questions_but_not_before_the_first(tmp_path):
    slept = []
    ea.run([_q("a"), _q("b"), _q("c")], tmp_path / "p.jsonl", answer=_answer(), env={}, pause=45, sleep=slept.append)
    assert slept == [45, 45]
