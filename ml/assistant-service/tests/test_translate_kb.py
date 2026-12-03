"""scripts/translate_kb.py with the fake model (LLM_PROVIDER=fake, conftest): no call leaves the machine."""
from __future__ import annotations

import importlib.util
import json
import logging
from pathlib import Path

import pytest

from app.services import llm

ROOT = Path(__file__).resolve().parents[1]
_spec = importlib.util.spec_from_file_location("translate_kb", ROOT / "scripts" / "translate_kb.py")
tk = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(tk)

URDU = ("## شرح بیج\nڈیڑھ بوری ڈی اے پی + پونے دو بوری یوریا فی ایکڑ استعمال کریں۔ عروج-22 کو یکم تا 20 نومبر کاشت کریں۔")
GOOD = ("## Seed rate\nUse 1.5 bags DAP + 1.75 bags urea per acre. Sow Urooj-22 from 1-20 November.")
WRONG = GOOD.replace("1.75", "1.5")


def passage(n: int = 1, content: str = URDU, **extra) -> dict:
    return {"id": f"pb-test:{n:04d}", "document": "pb-test", "seq": n, "page_start": 6, "page_end": 7,
            "section": None, "lang": "ur", "crops": ["wheat"], "content": content,
            "content_hash": f"hash{n}", "meta": {}, **extra}


def end(text: str) -> str:
    return f"{text}\n{tk.END_MARK}"


@pytest.fixture
def answers():
    """Queue the fake model's answers; `answers.seen` holds the messages it was sent."""
    class Queue(list):
        seen: list

    queue = Queue()
    queue.seen = []

    def respond(messages, as_json):
        queue.seen.append(messages)
        return queue.pop(0)

    llm.set_fake_responder(respond)
    yield queue
    llm.set_fake_responder(None)


@pytest.fixture
def chunks(tmp_path, monkeypatch):
    path = tmp_path / "chunks.jsonl"
    english = passage(9, "English passage", lang="en")
    rows = [passage(1), passage(2), english]
    path.write_text("\n".join(json.dumps(r, ensure_ascii=False) for r in rows), encoding="utf-8")
    monkeypatch.setattr(tk, "read_passages", lambda path=path, _read=tk.read_passages: _read(path))
    return path


def run(tmp_path, *args) -> int:
    return tk.main(["--out", str(tmp_path / "out"), *args])


def saved(tmp_path) -> list[dict]:
    return tk.read_records(tmp_path / "out" / "pb-test.jsonl")


# ── one passage ───────────────────────────────────────────────────────────────

def test_a_good_translation_makes_the_contract_record(answers):
    answers.append(end(GOOD))
    with tk.Translator() as tr:
        rec = tk.translate_passage(passage(), tr)
    assert rec["urdu_passage_id"] == "pb-test:0001" and rec["doc_id"] == "pb-test" and rec["page"] == 6
    assert rec["english_text"] == GOOD and rec["section_en"] == "Seed rate"
    assert rec["numbers_match"] is True and rec["number_details"]["missing"] == []
    assert rec["glossary_ok"] is True
    assert rec["first_try"] == {"numbers_match": True, "glossary_ok": True, "number_details": rec["number_details"]}
    assert rec["needs_review"] is True and rec["reviewed"] is False
    assert rec["content_hash"] == "hash1" and rec["model"] == "fake"
    assert tr.calls == 1


def test_the_prompt_gives_only_the_spellings_the_passage_uses(answers):
    answers.append(end(GOOD))
    with tk.Translator() as tr:
        tk.translate_passage(passage(), tr)
    user = answers.seen[0][-1]["content"]
    assert "عروج-22 = Urooj-22" in user and "ڈی اے پی = DAP" in user and URDU in user
    assert "Nishan-21" not in user


def test_a_number_mismatch_is_retried_once_naming_the_numbers(answers):
    answers.extend([end(WRONG), end(GOOD)])
    with tk.Translator() as tr:
        rec = tk.translate_passage(passage(), tr)
    assert rec["numbers_match"] is True and rec["first_try"]["numbers_match"] is False
    assert rec["english_text"] == GOOD and tr.calls == 2
    assert rec["first_try"]["number_details"]["missing"] == ["1.75 bag (پونے دو بوری)"]
    assert "1.75 bag (پونے دو بوری)" in answers.seen[1][-1]["content"]


def test_a_mismatch_that_stays_is_flagged_not_fixed(answers):
    answers.extend([end(WRONG), end(WRONG)])
    with tk.Translator() as tr:
        rec = tk.translate_passage(passage(), tr)
    assert rec["numbers_match"] is False and rec["needs_review"] is True
    assert rec["english_text"] == WRONG and tr.calls == 2


def test_a_cut_off_answer_is_tried_once_more_then_not_saved(answers):
    answers.extend([GOOD[:-5], end(GOOD)])
    with tk.Translator() as tr:
        assert tk.translate_passage(passage(), tr)["english_text"] == GOOD
    answers.extend([GOOD[:-5], end("## Seed rate")])        # no end mark; far too short
    with tk.Translator() as tr:
        assert tk.translate_passage(passage(), tr) is None


def test_an_answer_in_urdu_is_not_a_translation(answers):
    """Asked to fix its numbers, the model once answered with the Urdu passage (pilot, rice 0024)."""
    answers.extend([end(WRONG), end(URDU)])
    with tk.Translator() as tr:
        rec = tk.translate_passage(passage(), tr)
    assert rec["english_text"] == WRONG and rec["numbers_match"] is False
    answers.extend([end(URDU), end(URDU)])
    with tk.Translator() as tr:
        assert tk.translate_passage(passage(), tr) is None


def test_a_table_header_left_in_urdu_is_flagged():
    """maize 0001: Gemini translated the passage but left the table's header row in Urdu."""
    english = ("## Spring Crop\n| سال | رقبہ (ہزار ہیکٹر) | رقبہ (ہزار ایکڑ) | کل پیداوار (ہزار ٹن) |\n"
               "| --- | --- | --- | --- |\n| 2019-20 | 409.8 | 1012.6 | 3907.5 |")
    assert tk.untranslated_lines(english) == 1
    assert tk.untranslated_lines("### Jassid (چست تیلہ)\nThe adult is green.") == 0


def test_man_pasand_is_not_a_maund():
    """summer-vegetables 0014: من پسند is "favourite"; 40 من is 40 maunds."""
    assert "maund" not in tk.glossary_for(passage(content="اٹلی اور فرانس کے لوگوں کی یہ من پسند سبزی ہے۔"))
    assert "maund" in tk.glossary_for(passage(content="اس کی پیداوار 40 من فی ایکڑ ہے۔"))
    assert "maund" in tk.glossary_for(passage(content="اس کی پیداوار دس من فی ایکڑ ہے۔"))


def test_a_bare_gulbahar_does_not_take_the_next_items_number():
    """sugarcane 0043: in "گل بہار، اوری سن 436" the 436 belongs to Oursun-436."""
    text = "ایس 278، ایچ ایس ایف 350 اے، گل بہار، اوری سن 436، اوری سن 648"
    wanted = tk.glossary_for(passage(content=text, crops=["sunflower"]))
    assert "Gulbahar" in wanted and "Gulbahar-436" not in wanted and "Oursun-436" in wanted
    assert list(tk.glossary_for(passage(content="| 4 | گل بہار-436 | گرین گولڈ |", crops=["sunflower"]))) == ["Gulbahar-436"]


def test_the_jassid_is_not_an_aphid():
    assert list(tk.glossary_for(passage(content="### چست تیلہ (Jassid)"))) == ["jassid"]


def test_the_prompt_names_the_spelling_the_passage_uses():
    wanted = {"Durum-2021": ["Durum-2021"]}
    user = tk.build_messages(passage(content="| 06 | ڈیورم-21 | 100-96 |"), wanted)[-1]["content"]
    assert "ڈیورم-21 = Durum-2021" in user


def test_recheck_rescores_and_drops_untranslated_records(tmp_path, chunks):
    out = tmp_path / "out" / "pb-test.jsonl"
    base = {"doc_id": "pb-test", "page": 6, "model": "m", "first_try": {"numbers_match": False},
            "needs_review": True, "reviewed": False, "section_en": None}
    tk.save_record(out, {**base, "urdu_passage_id": "pb-test:0001", "content_hash": "hash1", "english_text": GOOD,
                         "numbers_match": False, "number_details": {}, "glossary_ok": False, "glossary_missing": ["x"]})
    tk.save_record(out, {**base, "urdu_passage_id": "pb-test:0002", "content_hash": "hash2", "english_text": URDU,
                         "numbers_match": True, "number_details": {}, "glossary_ok": True, "glossary_missing": []})
    assert run(tmp_path, "--recheck") == 0
    [rec] = saved(tmp_path)
    assert rec["urdu_passage_id"] == "pb-test:0001" and rec["english_text"] == GOOD
    assert rec["numbers_match"] is True and rec["glossary_ok"] is True and rec["first_try"] == {"numbers_match": False}


def test_hitting_the_token_limit_is_cut_off_even_with_an_end_mark(answers, monkeypatch):
    def chat(messages, **kw):
        return llm.Completion(text=end(GOOD), model="m", usage={"prompt": 1, "completion": kw["max_tokens"]})
    monkeypatch.setattr(llm, "chat", chat)
    with tk.Translator() as tr:
        assert tk.translate_passage(passage(), tr) is None


def test_a_missing_glossary_spelling_is_reported(answers):
    answers.append(end(GOOD.replace("Urooj-22", "Arooj-22")))
    with tk.Translator() as tr:
        rec = tk.translate_passage(passage(), tr)
    assert rec["glossary_ok"] is False and rec["glossary_missing"] == ["Urooj-22"]


def test_a_section_of_its_own_is_translated(answers):
    answers.append(end("SECTION: Fertilizer\n" + GOOD))
    with tk.Translator() as tr:
        rec = tk.translate_passage(passage(section="کھادیں"), tr)
    assert rec["section_en"] == "Fertilizer" and rec["english_text"] == GOOD
    assert "کھادیں" in answers.seen[0][-1]["content"]


# ── glossary and review rules ─────────────────────────────────────────────────

def test_the_province_is_not_the_potato_punjab():
    wanted = tk.glossary_for(passage(content="پنجاب میں آلو کی قسم اعجاز-22 کاشت کریں۔", crops=["potato"]))
    assert list(wanted) == ["Ijaz-22"]


def test_the_longest_term_wins_and_an_acronym_is_not_a_verb():
    assert "armyworm" not in tk.glossary_for(passage(content="فال لشکری سنڈی کا حملہ"))
    wanted = tk.glossary_for(passage(content="تین بوری کیلشیم امونیم نائٹریٹ"))
    assert list(wanted) == ["can"]
    assert tk.glossary_missing("It can be used.", wanted) == ["can"]
    assert tk.glossary_missing("3 bags CAN", wanted) == []


@pytest.mark.parametrize("text,expected", [
    ("| قسم | سال | | --- | --- | | اول | 2022 |", True),
    ("شرح بیج مناسب رکھیں", True),
    ("40 کلوگرام ڈالیں", True),
    ("گندم 20 نومبر تک کاشت کریں", True),
    ("مناسب زہر استعمال کریں", True),
    ("گندم ایک اہم ترین فصل ہے اور لوگوں کی بنیادی خوراک ہے۔", False),
])
def test_needs_review(text, expected):
    assert tk.needs_review(text) is expected


# ── the run: resume, stale records, dry run ───────────────────────────────────

def test_the_run_saves_urdu_passages_only_and_resumes(tmp_path, chunks, answers):
    answers.append(end(GOOD))
    assert run(tmp_path, "--limit", "1") == 0
    assert [r["urdu_passage_id"] for r in saved(tmp_path)] == ["pb-test:0001"]
    answers.append(end(GOOD))
    assert run(tmp_path) == 0
    assert [r["urdu_passage_id"] for r in saved(tmp_path)] == ["pb-test:0001", "pb-test:0002"]
    assert run(tmp_path) == 0                       # nothing left: the empty queue is not asked
    assert len(answers.seen) == 2


def test_a_record_of_changed_text_is_replaced_not_duplicated(tmp_path, chunks, answers):
    tk.save_record(tmp_path / "out" / "pb-test.jsonl",
                   {"urdu_passage_id": "pb-test:0001", "content_hash": "old", "english_text": "old"})
    answers.extend([end(GOOD), end(GOOD)])
    assert run(tmp_path) == 0
    rows = saved(tmp_path)
    assert sorted(r["urdu_passage_id"] for r in rows) == ["pb-test:0001", "pb-test:0002"]
    assert all(r["english_text"] == GOOD for r in rows)


def test_a_cut_off_passage_leaves_no_record(tmp_path, chunks, answers):
    answers.extend(["cut", "cut", end(GOOD)])
    assert run(tmp_path) == 0
    assert [r["urdu_passage_id"] for r in saved(tmp_path)] == ["pb-test:0002"]


def test_dry_run_calls_nothing_and_unknown_documents_are_refused(tmp_path, chunks, answers):
    assert run(tmp_path, "--dry-run") == 0
    assert answers.seen == [] and saved(tmp_path) == []
    with pytest.raises(SystemExit):
        run(tmp_path, "--documents", "no-such-document")


def test_the_review_list_puts_number_mismatches_first(tmp_path, chunks, answers):
    answers.extend([end(GOOD), end(WRONG), end(WRONG)])        # 0001 good; 0002 wrong twice
    assert run(tmp_path) == 0
    md = tmp_path / "review.md"
    assert run(tmp_path, "--review-list", str(md)) == 0
    text = md.read_text(encoding="utf-8")
    assert text.index("## pb-test:0002") < text.index("## pb-test:0001")
    assert "**numbers differ** - missing: 1.75 bag (پونے دو بوری)" in text
    assert "**2 need review**" in text and "numbers match 1 (first try 1)" in text
    assert all(r["reviewed"] is False for r in saved(tmp_path))       # it never marks anything
    assert len(answers.seen) == 3


def test_all_remaining_goes_by_document_value():
    docs = ["pb-pwqcp-report", "pb-zarat-nama-groundnut-2023", "pb-pp-tomato-2022-23", "zz-other",
            "pb-pp-cotton", "pb-sorghum-tech", "pb-pp-maize", "pb-pp-maize-2023-24"]
    rows = [{"id": f"{d}:0001", "document": d, "seq": 1} for d in docs] + [{"id": "pb-pp-cotton:0000",
                                                                           "document": "pb-pp-cotton", "seq": 0}]
    assert [p["id"] for p in tk.by_value(rows)] == [
        "pb-pp-cotton:0000", "pb-pp-cotton:0001", "pb-pp-maize:0001", "pb-pp-maize-2023-24:0001",
        "pb-pp-tomato-2022-23:0001", "pb-zarat-nama-groundnut-2023:0001", "pb-sorghum-tech:0001",
        "pb-pwqcp-report:0001", "zz-other:0001"]


def test_without_a_chain_the_real_client_is_refused(tmp_path, chunks, monkeypatch):
    monkeypatch.setattr(llm, "provider", lambda: "openrouter")
    monkeypatch.setattr(tk.config, "ASSISTANT_TRANSLATE_CHAIN", "")
    with pytest.raises(SystemExit):
        run(tmp_path)


# ── HTTP 429 ──────────────────────────────────────────────────────────────────

def failing(status: int, detail: str, times: int, then: str | None = None):
    """llm.chat that fails as the real client does: a log record with the status, then LlmError."""
    state = {"left": times}

    def chat(messages, **kw):
        if state["left"]:
            state["left"] -= 1
            logging.getLogger(llm.__name__).error("%s %s for %s: %s", "gemini", status, "m", detail)
            raise llm.LlmError("The assistant's language model failed.", retryable=True)
        return llm.Completion(text=then or end(GOOD), model="m")
    return chat


def test_429_waits_as_told_then_goes_on(monkeypatch):
    monkeypatch.setattr(llm, "chat", failing(429, "Please retry in 34.5s.", 2))
    naps = []
    with tk.Translator(sleep=naps.append) as tr:
        assert tk.translate_passage(passage(), tr)["numbers_match"]
    assert naps == [34.5, 34.5] and tr.http_errors == {"429": 2}


def test_a_used_up_daily_quota_stops_cleanly(tmp_path, chunks, monkeypatch):
    monkeypatch.setattr(llm, "chat", failing(429, "quotaId: GenerateRequestsPerDayPerProjectPerModel-FreeTier", 1))
    assert run(tmp_path) == tk.EXIT_QUOTA
    assert saved(tmp_path) == []


def test_endless_429_stops_and_a_bad_request_is_not_repeated(monkeypatch):
    monkeypatch.setattr(llm, "chat", failing(429, "slow down", 99))
    with tk.Translator(sleep=lambda s: None) as tr, pytest.raises(tk.QuotaGone):
        tr.chat([], 10)
    assert tr.calls == tk.MAX_WAITS + 1
    monkeypatch.setattr(llm, "chat", failing(400, "bad", 99))
    with tk.Translator(sleep=lambda s: None) as tr, pytest.raises(llm.LlmError):
        tr.chat([], 10)
    assert tr.calls == 1


def test_the_status_is_read_from_the_real_client(monkeypatch):
    """The script reads the HTTP status from app.services.llm's log record: guard that shape."""
    import httpx
    monkeypatch.setattr(llm.config, "LLM_PROVIDER", "openrouter")
    monkeypatch.setattr(llm.config, "ASSISTANT_TRANSLATE_CHAIN", "gemini:m")
    monkeypatch.setattr(llm.config, "GEMINI_API_KEY", "k")
    monkeypatch.setattr(llm, "_TRANSPORT", httpx.MockTransport(
        lambda request: httpx.Response(429, text="limit: 20 requests per day")))
    with tk.Translator(sleep=lambda s: None) as tr, pytest.raises(tk.QuotaGone):
        tr.chat([{"role": "user", "content": "x"}], 10)
    assert tr.http_errors == {"429": 1}


def test_the_service_never_imports_the_script():
    assert not [p for p in (ROOT / "app").rglob("*.py") if "translate_kb" in p.read_text(encoding="utf-8")]
