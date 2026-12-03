"""The assistant's rules in code (app.services.prompts): pure functions, no database.

Ported with the rules from the Node API's assistant.prompt.test.js.
"""
from __future__ import annotations

import pytest

from app.services import prompts as p

REMOVED = p.DOSE_REMOVED


@pytest.mark.parametrize("text, expected", [
    ("Spray at 40 g per acre now", f"Spray at {REMOVED} now"),
    ("Apply 1.5-2 kg/ha of zinc", f"Apply {REMOVED} of zinc"),
    ("Use 250 ml in 100 litres of water", f"Use {REMOVED} of water"),
    ("A 0.5% solution", f"A {REMOVED} solution"),
    ("Add 2 bags per acre of urea", f"Add {REMOVED} of urea"),
])
def test_doses_are_removed_from_non_pakistani_passages(text, expected):
    assert p.redact_doses(text) == expected


def test_numbers_that_are_not_doses_are_left_alone():
    text = "Sow in 2 rows, 15 days after rain, in 2024"
    assert p.redact_doses(text) == text


def test_redaction_applies_to_in_and_zz_passages_but_not_pk():
    def hit(country):
        return {"content": "40 g per acre", "citation": {"country": country, "title": "t", "page_start": 1}}
    text = p.format_passages([hit("PK"), hit("ZZ"), hit("IN")])
    assert text.count("40 g per acre") == 1
    assert text.startswith("[1] (PK")


def test_citations_are_read_once_each_within_range():
    assert p.cited_numbers("Do this [2]. And that [1, 3]. Again [2]. Not [9].", 3) == [2, 1, 3]
    assert p.cited_numbers("Urdu comma [1، 2]", 2) == [1, 2]
    assert p.cited_numbers("none", 3) == []


def test_the_safety_line_is_added_to_anything_about_spraying_once():
    ur = p.with_safety("سپرے صبح کریں", "ur")
    assert p.SAFETY_LINE["ur"] in ur
    assert p.with_safety(ur, "ur") == ur
    assert p.HELPLINE in p.with_safety("Spray in the morning", "en")
    assert p.with_safety("Sow in November", "en") == "Sow in November"
    assert p.HELPLINE in p.with_safety("Sow in November", "en", force=True)


FACTS = ["Approved spending: PKR 125,000", "Budget used: 63%"]


def test_figures_copied_from_the_facts_pass():
    assert p.numbers_are_from_facts("1. You spent PKR 125000 (63%). Call 0800-17000.", FACTS)
    assert p.numbers_are_from_facts("آپ نے ۱۲۵۰۰۰ روپے خرچ کیے", FACTS)


def test_a_figure_the_facts_do_not_contain_fails():
    assert not p.numbers_are_from_facts("You spent PKR 130,000.", FACTS)
    assert not p.numbers_are_from_facts("About 60% used.", FACTS)


def test_the_rewrite_is_read_from_json_with_text_around_it():
    assert p.parse_rewrite('Sure: {"en": "wheat aphid", "ur": "گندم تیلا"}') == ["wheat aphid", "گندم تیلا"]
    assert p.parse_rewrite("not json") is None
    assert p.parse_rewrite('{"en": ""}') is None
    assert p.parse_rewrite("[1, 2]") is None


def _twin_hit(country="PK", english="Sow 50 kg per acre.", urdu="50 کلو فی ایکڑ"):
    return {"id": "pp:0007", "content": urdu, "lang": "ur", "urdu_text": urdu, "english_text": english,
            "citation": {"document": "pp", "title": "Wheat plan", "country": country, "edition": "2023-24",
                         "page_start": 6, "page_end": 6, "section": "شرح بیج"}}


def test_the_passage_text_follows_the_reply_language():
    twin = _twin_hit()
    assert p.passage_text(twin, "en") == ("Sow 50 kg per acre.", True)
    assert p.passage_text(twin, "roman_ur") == ("Sow 50 kg per acre.", True)
    assert p.passage_text(twin, "ur") == ("50 کلو فی ایکڑ", False)
    untranslated = {**twin, "english_text": None}
    assert p.passage_text(untranslated, "en") == ("50 کلو فی ایکڑ", False)
    english = {"content": "Sow early.", "lang": "en", "english_text": "Sow early.", "urdu_text": None}
    assert p.passage_text(english, "en") == ("Sow early.", False)
    assert p.passage_text(english, "ur") == ("Sow early.", False)
    assert p.passage_text({"content": "old shape", "lang": "en"}, "en") == ("old shape", False)


def test_a_translated_passage_is_cited_as_the_original_page():
    twin = _twin_hit()
    assert p.citation_label(twin) == "PK · Wheat plan (2023-24), p. 6 · شرح بیج"
    assert p.citation_label(twin, translated=True) == "PK · Wheat plan (2023-24), p. 6 (translated from Urdu)"
    c = p.citation_of(twin, 1, "en")
    assert c["chunkId"] == "pp:0007" and c["translated"] is True and c["pageStart"] == 6
    assert p.citation_of(twin, 1, "ur")["translated"] is False
    assert p.citation_of(twin, 1)["translated"] is False


def test_a_foreign_translation_still_has_its_doses_removed():
    text = p.format_passages([_twin_hit("IN", english="Apply 40 g per acre.")], "en")
    assert "40 g per acre" not in text and REMOVED in text and "(translated from Urdu)" in text


def test_the_knowledge_prompt_has_the_answer_rules():
    text = p.knowledge_prompt(lang="en", hits=[], warnings=[])
    assert "Never convert units" in text and "season or edition" in text
    assert f"helpline {p.HELPLINE}" in text and "at most 150 words" in text
    broad = p.knowledge_prompt(lang="en", hits=[], warnings=[], is_broad=True)
    assert "up to 450 words" in broad and "at most 150 words" not in broad
    healthy = p.knowledge_prompt(lang="en", hits=[], warnings=[],
                                 scan={"label": "healthy wheat", "status": "healthy", "confidence_pct": 94})
    assert "Do not recommend any pesticide" in healthy
    assert "Correction" in p.stricter_numbers(["60 kg (60 kg)"]) and "60 kg" in p.stricter_numbers(["60 kg"])


def test_the_extracts_answer_cites_the_top_passages_briefly():
    long = _twin_hit(english="Sow early. " * 60)
    text, cited = p.extracts_answer([_twin_hit(), long, _twin_hit("IN", english="Apply 40 g per acre."),
                                     _twin_hit()], "en")
    assert cited == [1, 2, 3]
    lines = text.split("\n\n")
    assert lines[0] == p.EXTRACTS_INTRO["en"] and lines[1] == "[1] Sow 50 kg per acre."
    assert lines[2].endswith(" …") and len(lines[2]) <= p.EXTRACT_CHARS + 10
    assert "40 g" not in lines[3] and REMOVED in lines[3]
    assert p.extracts_answer([_twin_hit()], "ur")[0].endswith("[1] 50 کلو فی ایکڑ")
    assert p.extracts_answer([], "en") == (p.NO_EXTRACTS["en"], [])


def test_the_knowledge_prompt_carries_the_rules_the_scan_and_the_search_notes():
    hits = [{"id": "d:0001", "content": "Spray 40 g per acre.", "lang": "en",
             "citation": {"country": "IN", "title": "Manual", "page_start": 3, "document": "d"}}]
    text = p.knowledge_prompt(lang="roman_ur", hits=hits, warnings=["Foreign guidance."], diagnosis=True,
                              scan={"label": "leaf rust on wheat", "confidence_pct": 41, "low_confidence": True})
    assert "Roman Urdu" in text
    assert "leaf rust on wheat, 41% confidence (LOW" in text
    assert "Foreign guidance." in text
    assert "40 g per acre" not in text and REMOVED in text
    assert p.knowledge_prompt(lang="en", hits=[], warnings=[]).endswith("(none found)")
    healthy = p.knowledge_prompt(lang="en", hits=[], warnings=[],
                                 scan={"label": "healthy wheat", "status": "healthy", "confidence_pct": 94})
    assert "never say you cannot see a photo" in healthy and "looks healthy" in healthy


# ── Rewrite v2 ────────────────────────────────────────────────────────────────

CROPS = frozenset({"wheat", "rice_basmati", "rice_coarse", "cotton"})


def test_the_v2_rewrite_is_read_and_validated():
    text = ('Here: {"en": " wheat  sowing time Punjab ", "crop": "Wheat", "topics": ["sowing_time", "Seed rate"], '
            '"is_broad": false, "hypothetical": "Wheat is sown in November."}')
    assert p.parse_rewrite_v2(text, crop_ids=CROPS) == {
        "en": "wheat sowing time Punjab", "crop": "wheat", "topics": ["sowing_time", "seed_rate"],
        "is_broad": False, "hypothetical": "Wheat is sown in November."}


def test_v2_unknown_crops_and_topics_are_dropped_not_guessed():
    out = p.parse_rewrite_v2('{"en": "how to grow rice", "crop": "rice", "topics": ["growing", "general"], '
                             '"is_broad": true}', crop_ids=CROPS)
    assert out["crop"] is None and out["topics"] == ["general"] and out["is_broad"] is True
    assert out["hypothetical"] == ""
    out = p.parse_rewrite_v2('{"en": "cotton pests", "crop": null, "topics": "pests", "is_broad": "yes"}',
                             crop_ids=CROPS)
    assert out["crop"] is None and out["topics"] == ["pests"] and out["is_broad"] is False
    assert p.parse_rewrite_v2('{"en": "x y", "topics": ["general", "pests"]}', crop_ids=CROPS)["topics"] == ["pests"]


@pytest.mark.parametrize("text", [
    "not json", "[1, 2]", '{"crop": "wheat"}', '{"en": " "}', '{"en": 5}',
    '{"en": "گندم کی کاشت"}',                                  # the model must not write Urdu
    '{"en": "wheat sowing وقت کاشت"}',
])
def test_v2_unusable_rewrites_are_none(text):
    assert p.parse_rewrite_v2(text, crop_ids=CROPS) is None


def test_v2_an_urdu_hypothetical_is_dropped_not_the_rewrite():
    out = p.parse_rewrite_v2('{"en": "wheat seed rate", "hypothetical": "گندم کا بیج"}', crop_ids=CROPS)
    assert out["en"] == "wheat seed rate" and out["hypothetical"] == ""


def test_the_v2_prompt_lists_the_ids_and_forbids_urdu():
    text = p.rewrite_prompt_v2(crop_ids=CROPS, crop_hint="cotton")
    assert "cotton, rice_basmati, rice_coarse, wheat" in text
    assert all(t in text for t in p.TOPICS) and '["general"]' in text
    assert "never Urdu script" in text and "crop so far is cotton" in text
    assert "crop so far" not in p.rewrite_prompt_v2(crop_ids=CROPS)
    assert set(p.FULL_GUIDE_ORDER) <= set(p.TOPICS)


def test_the_v2_rewrite_is_told_the_crop_the_message_names():
    text = p.rewrite_prompt_v2(crop_ids=["wheat", "sugarcane"], crop_hint="wheat", named_crop="sugarcane")
    assert "crop must be sugarcane" in text and "en must be about sugarcane" in text
    assert "crop so far is wheat" not in text            # the named crop replaces the hint


def test_groq_style_citations_are_read_as_ordinary_ones():
    # Phase 3: gpt-oss wrote 【4】 and 【5†L31-L34】, so answers lost all their citations.
    text = "Sow 35,000 plants per acre【2】. Kharif: 30,000【5†L31-L34】, see also [1]."
    assert p.normalize_citations(text) == "Sow 35,000 plants per acre[2]. Kharif: 30,000[5], see also [1]."
    assert p.cited_numbers(text, 6) == [2, 5, 1]
