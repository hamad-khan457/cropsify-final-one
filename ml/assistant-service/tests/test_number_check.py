"""The number check (app.services.number_check): pure, no model, no database."""
from __future__ import annotations

import pytest

from app.services import number_check as nc
from app.services import prompts


def hit(country="PK", content="", urdu=None, english=None):
    return {"id": "d:0001", "content": content, "lang": "ur" if urdu else "en", "urdu_text": urdu,
            "english_text": english,
            "citation": {"document": "d", "title": "Wheat production plan", "country": country,
                         "edition": "2023-24", "page_start": 6, "page_end": 6, "section": None}}


SEED = hit(content="گندم کی شرح بیج 50 کلو گرام فی ایکڑ رکھیں۔",
           urdu="گندم کی شرح بیج 50 کلو گرام فی ایکڑ رکھیں۔",
           english="Keep the wheat seed rate at 50 kg per acre.")
SOURCE = nc.source_text([SEED])


def bad_sentences(answer, source=SOURCE):
    return [u.sentence for u in nc.unsupported(answer, source)]


def test_numbers_from_the_cited_passage_pass_in_either_language():
    assert bad_sentences("Sow 50 kg per acre [1].") == []
    assert bad_sentences("گندم کا بیج 50 کلو فی ایکڑ ڈالیں [1]۔") == []
    assert bad_sentences("Sow fifty kilograms per acre [1].") == []


def test_a_number_the_passages_lack_is_caught_in_its_sentence():
    bad = nc.unsupported("Use certified seed [1]. Sow 60 kg per acre [1].", SOURCE)
    assert [u.sentence for u in bad] == ["Sow 60 kg per acre [1]."]
    assert "60" in bad[0].numbers[0]


def test_citation_markers_list_numbers_the_helpline_and_the_source_label_are_not_claims():
    answer = ("1. Sow 50 kg per acre [1, 2].\n2. Ask the extension office [3].\n"
              "The 2023-24 plan says so (p. 6). Call 0800-17000.")
    assert bad_sentences(answer) == []


def test_urdu_fractions_are_read_as_numbers():
    source = nc.source_text([hit(content="پونے دو بوری یوریا فی ایکڑ ڈالیں۔", urdu="پونے دو بوری یوریا فی ایکڑ ڈالیں۔")])
    assert bad_sentences("Apply 1.75 bags of urea per acre [1].", source) == []
    assert bad_sentences("Apply one and a half bags of urea per acre [1].", source) != []   # the Groq mistake


def test_ranges_and_months_are_compared_as_such():
    source = nc.source_text([hit(content="یکم تا 20 نومبر کاشت کریں۔ 40 تا 45 کلو بیج۔")])
    assert bad_sentences("Sow from 1 to 20 November with 40-45 kg of seed [1].", source) == []
    assert bad_sentences("Sow by 30 November [1].", source) != []


def test_without_citations_nothing_is_supported():
    assert bad_sentences("Sow 50 kg per acre.", nc.source_text([])) == ["Sow 50 kg per acre."]


def test_the_source_has_both_languages_and_foreign_doses_removed():
    text = nc.source_text([SEED, hit("IN", content="Apply 40 g per acre.")])
    assert "50 کلو" in text and "50 kg per acre" in text and "Wheat production plan (2023-24)" in text
    assert "40 g per acre" not in text and prompts.DOSE_REMOVED in text


def test_dropping_keeps_the_rest_of_the_answer_in_shape():
    answer = ("Wheat seed:\n\n1. Use certified seed [1]. Sow 60 kg per acre [1].\n2. Sow 70 kg [1].\n\n"
              "Call 0800-17000.")
    bad = nc.unsupported(answer, SOURCE)
    assert nc.drop(answer, bad) == "Wheat seed:\n\n1. Use certified seed [1].\n\nCall 0800-17000."
    assert nc.has_words("Use seed [1].") and not nc.has_words(" [1] [2]. ")


@pytest.mark.parametrize("written", ["0800-17000", "0800\u201117000", "0800\u201317000", "0800 17000",
                                     "0800\u202f-\u202f17000"])
def test_the_helpline_is_not_a_claim_however_its_dash_is_written(written):
    answer = f"For any doubt, call the agriculture helpline {written}."
    assert nc.unsupported(answer, "Sow wheat in November.") == []
