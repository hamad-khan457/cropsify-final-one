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
