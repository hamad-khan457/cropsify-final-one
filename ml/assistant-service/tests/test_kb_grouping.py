"""English twins without a database: twin-grouped ranking, the per-document caps, the
result fields, and the loader's twin checks (docs/assistant-contracts.md sections 4 and 7).

The database side (migration 0002, loading twins, searching with ASSISTANT_USE_TWINS)
is in test_kb.py.
"""
from __future__ import annotations

import hashlib
import json

import pytest

from app.services import kb_search
from app.services.kb_search import (FOREIGN_CAP, PER_DOCUMENT, PLAN_CAP, RRF_K, SourceDoc, authority,
                                    cap_per_document, document_cap, fuse_groups, group_scored,
                                    is_urdu_script, twins_enabled)
from scripts.load_knowledge_base import CorpusError, _fingerprint, read_corpus

WHEAT_PLAN = SourceDoc("pb-pp-wheat-2023-24", "PK", "production_plan", ("wheat",))
RICE_PLAN = SourceDoc("pb-pp-rice-2023-24", "PK", "production_plan", ("rice_basmati", "rice_coarse"))
PAU = SourceDoc("in-pau-kharif-2026", "IN", "package_of_practices")
FAO = SourceDoc("zz-fao-irrigation-crop-water-2002", "ZZ", "irrigation_guide")
PEST_TABLE = SourceDoc("kp-pest-disease-control", "PK", "pest_control_table")
CALENDAR = SourceDoc("pk-agro-crop-calendar", "PK", "crop_calendar")
REQUIREMENTS = SourceDoc("zz-agro-crop-requirements", "ZZ", "crop_requirements")


# --------------------------------------------------------------------------- #
# Grouping and fusion
# --------------------------------------------------------------------------- #

GROUP_OF = {"w:0007": "w:0007", "w:0007~en": "w:0007", "w:0008": "w:0008", "w:0008~en": "w:0008",
            "fao:0001": "fao:0001"}


def test_a_twin_group_counts_once_at_its_best_place():
    ranking = [("w:0007~en", 0.9), ("fao:0001", 0.8), ("w:0007", 0.7), ("w:0008", 0.6)]
    assert group_scored(ranking, GROUP_OF) == [("w:0007", 0.9), ("fao:0001", 0.8), ("w:0008", 0.6)]


def test_a_passage_with_no_known_group_is_its_own():
    assert group_scored([("x:0001", 1.0), ("x:0001~en", 0.5)], {}) == [("x:0001", 1.0), ("x:0001~en", 0.5)]


def test_rrf_runs_over_groups_so_twin_and_original_add_up():
    english = [("w:0007~en", 3.0), ("fao:0001", 2.0)]          # found by its English twin
    urdu = [("w:0007", 1.0)]                                    # and by its Urdu original
    fused = fuse_groups([english, urdu], GROUP_OF)
    assert [g for g, _ in fused] == ["w:0007", "fao:0001"]
    assert fused[0][1] == pytest.approx(1 / (RRF_K + 1) * 2)
    assert fused[1][1] == pytest.approx(1 / (RRF_K + 2))


def test_rrf_counts_a_group_once_within_one_list():
    # Both rows of a group in one list: the group takes the first place only, and the
    # passage after it moves up to second, as though the twin were not there.
    one = [("w:0007~en", 3.0), ("w:0007", 2.5), ("fao:0001", 2.0)]
    other = [("fao:0001", 1.0)]
    fused = dict(fuse_groups([one, other], GROUP_OF))
    assert fused["w:0007"] == pytest.approx(1 / (RRF_K + 1))
    assert fused["fao:0001"] == pytest.approx(1 / (RRF_K + 2) + 1 / (RRF_K + 1))


def test_a_single_ranking_keeps_its_own_scores():
    assert fuse_groups([[("w:0008~en", 0.42), ("w:0008", 0.40)], []], GROUP_OF) == [("w:0008", 0.42)]
    assert fuse_groups([], GROUP_OF) == []


# --------------------------------------------------------------------------- #
# Per-document caps
# --------------------------------------------------------------------------- #

@pytest.mark.parametrize("doc, asked, expected", [
    (WHEAT_PLAN, ["wheat"], ("pb-pp-wheat-2023-24", PLAN_CAP)),
    (WHEAT_PLAN, ["rice_basmati"], ("pb-pp-wheat-2023-24", PER_DOCUMENT)),   # not the crop asked
    (WHEAT_PLAN, [], ("pb-pp-wheat-2023-24", PER_DOCUMENT)),                 # no crop asked
    (RICE_PLAN, ["rice_coarse"], ("pb-pp-rice-2023-24", PLAN_CAP)),
    (SourceDoc("pb-sorghum-tech", "PK", "production_technology", ("sorghum",)), ["sorghum"],
     ("pb-sorghum-tech", PLAN_CAP)),
    (PEST_TABLE, ["wheat"], ("kp-pest-disease-control", PER_DOCUMENT)),     # not a plan
    (PAU, ["rice_basmati"], ("in-pau-kharif-2026", FOREIGN_CAP)),
    (SourceDoc("in-x", "IN", "production_plan", ("wheat",)), ["wheat"], ("in-x", FOREIGN_CAP)),
    (FAO, ["wheat"], ("zz-fao-irrigation-crop-water-2002", PER_DOCUMENT)),
    (CALENDAR, ["wheat"], ("agro-reference", PER_DOCUMENT)),
    (REQUIREMENTS, [], ("agro-reference", PER_DOCUMENT)),
    (None, ["wheat"], (None, PER_DOCUMENT)),
], ids=["plan of the crop", "plan of another crop", "plan, no crop asked", "rice plan, either rice",
        "production technology", "pest table", "foreign", "foreign plan", "international",
        "agro calendar", "agro requirements", "unknown document"])
def test_each_document_has_its_cap(doc, asked, expected):
    assert document_cap(doc, asked) == expected


def test_the_plan_of_the_crop_asked_takes_up_to_four_places():
    docs = {**{f"w:{n}": WHEAT_PLAN for n in range(1, 7)}, "fao:1": FAO, "fao:2": FAO, "fao:3": FAO}
    order = [(f"w:{n}", 1.0 - n / 100) for n in range(1, 7)] + [("fao:1", 0.5), ("fao:2", 0.4), ("fao:3", 0.3)]
    capped = [g for g, _ in cap_per_document(order, docs, ["wheat"], 6)]
    assert capped == ["w:1", "w:2", "w:3", "w:4", "fao:1", "fao:2"]
    # Asked about rice, the wheat plan is just another document.
    assert [g for g, _ in cap_per_document(order, docs, ["rice_basmati"], 6)] == [
        "w:1", "w:2", "fao:1", "fao:2", "w:3", "w:4"]


def test_a_foreign_source_takes_one_place_and_the_reference_family_two():
    docs = {"in:1": PAU, "in:2": PAU, "cal:1": CALENDAR, "req:1": REQUIREMENTS, "cal:2": CALENDAR,
            "w:1": WHEAT_PLAN}
    order = [("in:1", 0.9), ("in:2", 0.8), ("cal:1", 0.7), ("req:1", 0.6), ("cal:2", 0.5), ("w:1", 0.4)]
    assert [g for g, _ in cap_per_document(order, docs, ["wheat"], 4)] == ["in:1", "cal:1", "req:1", "w:1"]


def test_held_back_groups_fill_the_list_when_nothing_else_is_left():
    docs = {"in:1": PAU, "in:2": PAU, "in:3": PAU}
    order = [("in:1", 0.9), ("in:2", 0.8), ("in:3", 0.7)]
    assert cap_per_document(order, docs, [], 6) == order
    assert cap_per_document(order, docs, [], 2) == order[:2]


def test_scores_and_order_within_each_pass_are_kept():
    docs = {"a": FAO, "b": FAO, "c": FAO, "d": PEST_TABLE}
    order = [("a", 0.4), ("b", 0.3), ("c", 0.2), ("d", 0.1)]
    assert cap_per_document(order, docs, [], 4) == [("a", 0.4), ("b", 0.3), ("d", 0.1), ("c", 0.2)]


# --------------------------------------------------------------------------- #
# Result fields, language, flag
# --------------------------------------------------------------------------- #

@pytest.mark.parametrize("country, expected", [("PK", "PK"), ("ZZ", "ZZ"), ("IN", "foreign")])
def test_authority(country, expected):
    assert authority(country) == expected


@pytest.mark.parametrize("q, urdu", [
    ("گندم کی کاشت کب کریں؟", True), ("wheat sowing time", False), ("gandum ki kasht kab", False),
    ("گندم wheat", True), ("2023-24", False), ("", False),
])
def test_urdu_script_is_told_from_english_and_roman_urdu(q, urdu):
    assert is_urdu_script(q) is urdu


def _row(**kw):
    base = {"id": "pb-pp-wheat-2023-24:0007", "lang": "ur", "crops": ["wheat"], "content": "گندم کی کاشت",
            "meta": {}, "page_start": 6, "page_end": 6, "section": None,
            "twin_group_id": "pb-pp-wheat-2023-24:0007", "is_translation": False, "topics": ["sowing_time"],
            "slug": "pb-pp-wheat-2023-24", "title": "Production plan for wheat 2023-24",
            "publisher": "Agriculture Department, Government of the Punjab", "country": "PK",
            "edition": "2023-24", "doc_type": "production_plan"}
    return {**base, **kw}


def test_a_result_is_the_original_with_its_twins_english_beside_it():
    twin = _row(id="pb-pp-wheat-2023-24:0007~en", lang="en", content="Sow wheat in November.",
                is_translation=True, topics=["sowing_time", "seed_rate"])
    p = kb_search._passage(_row(), twin)
    assert p["id"] == "pb-pp-wheat-2023-24:0007" and p["lang"] == "ur" and p["content"] == "گندم کی کاشت"
    assert p["citation"]["document"] == "pb-pp-wheat-2023-24" and p["citation"]["page_start"] == 6
    assert {k: p[k] for k in ("twin_group_id", "doc_id", "page", "authority", "topics", "urdu_text",
                              "english_text")} == {
        "twin_group_id": "pb-pp-wheat-2023-24:0007", "doc_id": "pb-pp-wheat-2023-24", "page": 6,
        "authority": "PK", "topics": ["sowing_time", "seed_rate"], "urdu_text": "گندم کی کاشت",
        "english_text": "Sow wheat in November."}


def test_an_untranslated_urdu_passage_has_no_english_and_an_english_one_no_urdu():
    assert kb_search._passage(_row())["english_text"] is None
    english = kb_search._passage(_row(lang="en", content="Irrigate at crown root.", country="ZZ"))
    assert english["urdu_text"] is None and english["english_text"] == "Irrigate at crown root."
    assert english["authority"] == "ZZ"
    # A row loaded before twins existed has no group yet: it is its own.
    assert kb_search._passage(_row(twin_group_id=None))["twin_group_id"] == "pb-pp-wheat-2023-24:0007"


def test_the_flag_is_off_unless_set_to_one(monkeypatch):
    monkeypatch.delenv("ASSISTANT_USE_TWINS", raising=False)
    assert twins_enabled() is False
    monkeypatch.setenv("ASSISTANT_USE_TWINS", "0")
    assert twins_enabled() is False
    monkeypatch.setenv("ASSISTANT_USE_TWINS", "1")
    assert twins_enabled() is True


def test_the_glossary_hook_adds_no_urdu_keywords_yet():
    assert kb_search.urdu_keywords(["wheat sowing time", "گندم کی کاشت"]) == []


# --------------------------------------------------------------------------- #
# The loader's twin checks (read_corpus, no database)
# --------------------------------------------------------------------------- #

def _chunk(doc, seq, content, *, lang="ur", suffix="", **twin):
    return {"id": f"{doc}:{seq:04d}{suffix}", "document": doc, "seq": seq, "page_start": seq,
            "page_end": seq, "section": None, "lang": lang, "crops": ["wheat"], "content": content,
            "content_hash": hashlib.sha256(content.encode()).hexdigest()[:16], "meta": {}, **twin}


def _original(doc, seq, content="گندم"):
    return _chunk(doc, seq, content, twin_group_id=f"{doc}:{seq:04d}", is_translation=False,
                  translation_model=None, verified=False, topics=[])


def _twin(doc, seq, of=None, content="Wheat.", **kw):
    return _chunk(doc, seq, content, lang="en", suffix="~en",
                  **{"twin_group_id": of or f"{doc}:{seq:04d}", "is_translation": True,
                     "translation_model": "gemini:gemini-3.5-flash-lite", "verified": False, "topics": [],
                     **kw})


def _write(folder, chunks, slugs=("plan-a", "plan-b")):
    docs = [{"slug": s, "title": s, "publisher": "Test", "country": "PK", "language": "ur",
             "doc_type": "production_plan", "crops": ["wheat"], "metadata_from": "document",
             "source_file": f"{s}.pdf", "sha256": "0" * 64} for s in slugs]
    (folder / "documents.json").write_text(json.dumps({"documents": docs}), encoding="utf-8")
    (folder / "chunks.jsonl").write_text("".join(json.dumps(c, ensure_ascii=False) + "\n" for c in chunks),
                                         encoding="utf-8")
    return folder


def test_a_build_with_twins_reads_with_each_twin_beside_its_original(tmp_path):
    rows = [_original("plan-a", 1), _twin("plan-a", 1), _original("plan-a", 2)]
    _, chunks = read_corpus(_write(tmp_path, rows))
    assert [(r["id"], r["twin_group_id"], r["is_translation"]) for r in chunks["plan-a"]] == [
        ("plan-a:0001", "plan-a:0001", False), ("plan-a:0001~en", "plan-a:0001", True),
        ("plan-a:0002", "plan-a:0002", False)]


def test_a_build_from_before_twins_reads_as_originals(tmp_path):
    old = {k: v for k, v in _original("plan-a", 1).items()
           if k not in ("twin_group_id", "is_translation", "translation_model", "verified", "topics")}
    _, chunks = read_corpus(_write(tmp_path, [old]))
    row = chunks["plan-a"][0]
    assert (row["twin_group_id"], row["is_translation"], row["translation_model"], row["verified"],
            row["topics"]) == ("plan-a:0001", False, None, False, [])


@pytest.mark.parametrize("rows, message", [
    ([_twin("plan-a", 1)], "not an original passage of plan-a"),
    ([_original("plan-b", 1), _twin("plan-a", 1, of="plan-b:0001")], "not an original passage of plan-a"),
    ([_original("plan-a", 1), _twin("plan-a", 1, of="plan-a:0001~en")], "not an original passage"),
    ([{**_original("plan-a", 1), "twin_group_id": "plan-a:0002"}, _original("plan-a", 2)],
     "must be its own id"),
    ([_original("plan-a", 1), _twin("plan-a", 1),
      {**_twin("plan-a", 1), "id": "plan-a:0001~en2"}], "already has a twin"),
    ([_original("plan-a", 1), {**_twin("plan-a", 1), "seq": 2}], "differs from its original"),
], ids=["twin without original", "twin of another document", "twin of a twin", "original in another group",
        "two twins", "twin with another seq"])
def test_an_inconsistent_twin_refuses_the_build(tmp_path, rows, message):
    with pytest.raises(CorpusError, match=message):
        read_corpus(_write(tmp_path, rows))


def test_a_reviewed_or_retagged_twin_changes_the_documents_fingerprint(tmp_path):
    rows = [_original("plan-a", 1), _twin("plan-a", 1)]
    _, chunks = read_corpus(_write(tmp_path, rows))
    before = _fingerprint("0" * 64, chunks["plan-a"])
    for change in ({"verified": True}, {"topics": ["sowing_time"]}, {"translation_model": "groq:x"}):
        _, changed = read_corpus(_write(tmp_path, [rows[0], {**rows[1], **change}]))
        assert _fingerprint("0" * 64, changed["plan-a"]) != before, change
    _, same = read_corpus(_write(tmp_path, rows))
    assert _fingerprint("0" * 64, same["plan-a"]) == before
