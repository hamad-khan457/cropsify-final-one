"""The assistant's knowledge base: the loader, the search and its warnings.

Database tests run against the throwaway test schema tests/test_admin.py resets,
migrates and seeds, with a small corpus written here - so every expected hit is known.
The last test checks the real build in data/knowledge_base and needs no database.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path

import pytest
from sqlalchemy import func, select

from app import tables as t
from scripts.load_knowledge_base import DATA_DIR, CorpusError, load, read_corpus
from tests.test_admin import API, audit_rows_since, client, kb, last_audit_id  # noqa: F401

ROOT = Path(__file__).resolve().parents[1]
SEARCH = f"{API}/kb/search"


def _doc(slug, **kw):
    base = {"slug": slug, "title": slug.replace("-", " ").title(), "title_ur": None,
            "publisher": "Test Department", "country": "PK", "region": "Punjab", "language": "en",
            "edition": "2024-25", "doc_type": "production_plan", "crops": [], "metadata_from": "document",
            "skip_reason": None, "source_file": f"{slug}.pdf", "sha256": "0" * 64,
            "pages_total": 2, "pages_indexed": 2, "pages_missing": {}}
    return {**base, **kw}


def _chunk(doc, seq, content, *, section=None, lang="en", crops=(), meta=None):
    return {"id": f"{doc}:{seq:04d}", "document": doc, "seq": seq, "page_start": seq, "page_end": seq,
            "section": section, "lang": lang, "crops": list(crops), "content": content,
            "content_hash": hashlib.sha256(content.encode()).hexdigest()[:16], "meta": meta or {}}


DOCS = [
    _doc("pk-wheat-guide", crops=["wheat"]),
    _doc("in-wheat-manual", country="IN", region="Punjab (India)", doc_type="package_of_practices"),
    _doc("ur-wheat-plan", language="ur", crops=["wheat"], pages_total=5, pages_indexed=1,
         pages_missing={"image": "2-5"}),
    _doc("pk-cotton-plan", crops=["cotton"], pages_total=10, pages_indexed=0,
         pages_missing={"garbled": "1-10"}),
    _doc("zz-compost-guide", country="ZZ", region=None, doc_type="soil_guide"),
    _doc("excluded-stats", doc_type="crop_statistics", pages_indexed=0,
         pages_missing={"excluded": "1-2"}, skip_reason="tables cannot be read reliably"),
]
CHUNKS = [
    _chunk("pk-wheat-guide", 1, "Spray only when aphids reach 15 per tiller. Conserve ladybird beetles.",
           section="Aphid control", crops=["wheat"]),
    _chunk("pk-wheat-guide", 2, "Wheat is sown from 1 to 30 November in irrigated areas of Punjab.",
           section="Sowing time", crops=["wheat"]),
    _chunk("in-wheat-manual", 1, "Wheat aphid: spray thiamethoxam when the aphid count is high.",
           section="Insect pests", crops=["wheat"]),
    _chunk("ur-wheat-plan", 1, "گندم کی کاشت نومبر کے پہلے پندرہ دنوں میں مکمل کریں", lang="ur",
           crops=["wheat"]),
    _chunk("zz-compost-guide", 1, "Turn the compost heap every two weeks and keep it moist.",
           section="Heap method"),
]


def write_corpus(folder: Path, docs=DOCS, chunks=CHUNKS) -> Path:
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "documents.json").write_text(json.dumps({"documents": docs}), encoding="utf-8")
    (folder / "chunks.jsonl").write_text("".join(json.dumps(c) + "\n" for c in chunks), encoding="utf-8")
    return folder


@pytest.fixture(scope="module")
def corpus(kb, tmp_path_factory):
    folder = write_corpus(tmp_path_factory.mktemp("kb") / "base")
    result = load(kb, folder)
    assert sorted(result["loaded"]) == sorted(d["slug"] for d in DOCS)
    return folder


def search(client, **body):
    r = client.post(SEARCH, json=body)
    assert r.status_code == 200, r.text
    return r.json()


# --------------------------------------------------------------------------- #
# Loader
# --------------------------------------------------------------------------- #

def test_loading_the_same_build_again_writes_nothing(kb, corpus):
    before = last_audit_id(kb)
    result = load(kb, corpus)
    assert result["loaded"] == [] and result["removed"] == []
    assert audit_rows_since(kb, before) == []


def test_a_changed_passage_reloads_only_its_document_with_an_audit_row(kb, corpus, tmp_path):
    changed = [dict(c) for c in CHUNKS]
    changed[1] = _chunk("pk-wheat-guide", 2, "Wheat is sown from 10 to 25 November.",
                        section="Sowing time", crops=["wheat"])
    before = last_audit_id(kb)
    try:
        assert load(kb, write_corpus(tmp_path / "v2", chunks=changed))["loaded"] == ["pk-wheat-guide"]
        rows = audit_rows_since(kb, before)
        assert [(r.action, r.table_name, r.record_id) for r in rows] == [
            ("import", "kb_chunks", "pk-wheat-guide")]
        assert rows[0].before["chunks"] == rows[0].after["chunks"] == 2
        with kb.connect() as conn:
            text = conn.scalar(select(t.kb_chunks.c.content).where(t.kb_chunks.c.id == "pk-wheat-guide:0002"))
        assert text == "Wheat is sown from 10 to 25 November."
    finally:
        load(kb, corpus)


def test_a_document_dropped_from_the_build_is_removed_with_its_passages(kb, corpus, tmp_path):
    before = last_audit_id(kb)
    try:
        folder = write_corpus(tmp_path / "v3", docs=DOCS[1:],
                              chunks=[c for c in CHUNKS if c["document"] != "pk-wheat-guide"])
        assert load(kb, folder)["removed"] == ["pk-wheat-guide"]
        with kb.connect() as conn:
            left = conn.scalar(select(func.count()).select_from(t.kb_chunks)
                               .where(t.kb_chunks.c.document_slug == "pk-wheat-guide"))
        assert left == 0
        assert [(r.action, r.record_id) for r in audit_rows_since(kb, before)] == [
            ("delete", "pk-wheat-guide")]
    finally:
        load(kb, corpus)


def test_a_build_naming_an_unknown_crop_is_refused_whole(kb, corpus, tmp_path):
    bad = CHUNKS + [_chunk("pk-wheat-guide", 3, "Banana bunchy top.", crops=["banana"])]
    before = last_audit_id(kb)
    with pytest.raises(CorpusError, match="banana"):
        load(kb, write_corpus(tmp_path / "bad", chunks=bad))
    assert audit_rows_since(kb, before) == []


# --------------------------------------------------------------------------- #
# Search
# --------------------------------------------------------------------------- #

def test_a_question_finds_its_passage_through_english_stemming(client, corpus):
    body = search(client, query="How do I control aphids in my wheat?")
    top = body["results"][0]
    assert top["id"] == "pk-wheat-guide:0001"          # "aphids" matched "aphid", heading weighs more
    assert top["citation"] == {"document": "pk-wheat-guide", "title": "Pk Wheat Guide",
                               "publisher": "Test Department", "country": "PK", "edition": "2024-25",
                               "doc_type": "production_plan", "page_start": 1, "page_end": 1,
                               "section": "Aphid control"}


def test_foreign_guidance_is_left_out_unless_asked_for_and_then_flagged(client, corpus):
    default = search(client, query="wheat aphid spray")
    assert {r["citation"]["country"] for r in default["results"]} == {"PK"}
    assert not any("foreign guidance" in w for w in default["warnings"])

    both = search(client, query="wheat aphid spray", countries=["PK", "IN"])
    assert "in-wheat-manual:0001" in [r["id"] for r in both["results"]]
    assert any(w.startswith("Results from IN are foreign guidance") for w in both["warnings"])


def test_international_guides_are_searched_by_default_with_a_note_not_a_foreign_warning(client, corpus):
    body = search(client, query="how to turn a compost heap")
    assert [r["id"] for r in body["results"]] == ["zz-compost-guide:0001"]
    assert any(w.startswith("Some results are international guides") for w in body["warnings"])
    assert not any("foreign guidance" in w for w in body["warnings"])
    # Asking for Pakistan only leaves them out.
    assert search(client, query="compost heap", countries=["PK"])["results"] == []


def test_an_urdu_question_matches_urdu_text_without_its_filler_words(client, corpus):
    body = search(client, query="گندم کی کاشت کب کریں؟")
    assert body["terms"] == ["گندم", "کاشت"]
    assert body["results"][0]["id"] == "ur-wheat-plan:0001"


def test_sources_on_the_crop_that_could_not_be_read_are_named(client, corpus):
    wheat = search(client, query="wheat sowing", crops=["wheat"])
    unread = [w for w in wheat["warnings"] if w.startswith("Not searchable yet")]
    assert len(unread) == 1
    assert "Ur Wheat Plan (4 pages)" in unread[0]
    assert "Pk Cotton Plan" not in unread[0]          # about another crop
    assert "Excluded Stats" not in unread[0]          # left out on purpose, said in /kb/documents


def test_an_english_word_does_not_find_urdu_text_so_callers_search_both(client, corpus):
    # No translation happens here: the caller sends the crop's Urdu name too.
    assert search(client, query="wheat", lang="ur")["results"] == []
    both = search(client, query="wheat گندم", lang="ur")
    assert [r["id"] for r in both["results"]] == ["ur-wheat-plan:0001"]


def test_without_a_crop_filter_the_warning_follows_the_crops_of_the_results(client, corpus):
    aphids = search(client, query="aphids")                    # results are about wheat
    assert any("Ur Wheat Plan" in w and "Cotton" not in w for w in aphids["warnings"])
    nothing = search(client, query="submarine periscope")      # no results, no crop to name
    assert not any(w.startswith("Not searchable yet") for w in nothing["warnings"])


def test_filler_words_are_not_reported_as_search_terms(client, corpus):
    assert search(client, query="How do I control aphids in my wheat?")["terms"] == [
        "control", "aphids", "wheat"]


def test_filters_narrow_the_results(client, corpus):
    assert search(client, query="wheat", crops=["cotton"])["results"] == []
    assert {r["citation"]["doc_type"] for r in
            search(client, query="wheat", doc_types=["production_plan"])["results"]} == {"production_plan"}


def test_no_match_says_so(client, corpus):
    body = search(client, query="submarine periscope")
    assert body["results"] == []
    assert any(w.startswith("No passage in the knowledge base matched") for w in body["warnings"])


@pytest.mark.parametrize("body, message", [
    ({"query": "کیا ہے"}, "no searchable words"),
    ({"query": "wheat", "crops": ["banana"]}, "unknown crop"),
    ({"query": "wheat", "countries": ["pak"]}, "two-letter"),
], ids=["only filler words", "unknown crop", "bad country"])
def test_a_request_that_cannot_be_searched_is_refused(client, corpus, body, message):
    r = client.post(SEARCH, json=body)
    assert r.status_code == 422 and message in r.text


def test_documents_report_what_was_read_and_what_was_left_out(client, corpus):
    body = client.get(f"{API}/kb/documents").json()
    by_slug = {d["slug"]: d for d in body["documents"]}
    assert by_slug["excluded-stats"]["skip_reason"] == "tables cannot be read reliably"
    assert by_slug["excluded-stats"]["chunks"] == 0
    assert by_slug["ur-wheat-plan"]["pages_missing"] == {"image": "2-5"}
    assert body["chunks"] == len(CHUNKS)


def test_a_passage_can_be_fetched_for_its_citation(client, corpus):
    r = client.get(f"{API}/kb/chunks/pk-wheat-guide:0002")
    assert r.status_code == 200 and r.json()["citation"]["section"] == "Sowing time"
    assert client.get(f"{API}/kb/chunks/nope:0001").status_code == 404


# --------------------------------------------------------------------------- #
# The real build - no database
# --------------------------------------------------------------------------- #

def test_the_committed_build_is_consistent():
    documents, chunks = read_corpus(DATA_DIR)
    known = {c["id"] for c in json.loads((ROOT / "data" / "crops.json").read_text(encoding="utf-8"))["crops"]}
    for doc in documents:
        rows = chunks[doc["slug"]]
        assert set(doc["crops"]) <= known, doc["slug"]
        assert doc["country"] in {"PK", "IN", "ZZ"}, doc["slug"]
        if doc["skip_reason"]:
            assert rows == [], f"{doc['slug']} is excluded but has passages"
        for r in rows:
            assert set(r["crops"]) <= known, r["id"]
            assert r["lang"] in {"en", "ur"} and r["content"].strip(), r["id"]
    # Country guides from India are marked foreign (only searched when asked); international
    # guides are ZZ, and none of them names a crop as its whole subject.
    assert {d["slug"] for d in documents if d["country"] == "IN"} == {
        "in-pau-kharif-2026", "in-bisa-conservation-agriculture-2020"}
    assert all(d["slug"].startswith("zz-") for d in documents if d["country"] == "ZZ")
    # A pest row whose chemicals are unchecked says so in the text an LLM will read.
    unchecked = [r for r in chunks["kp-pest-disease-control"] if r["meta"].get("chemical_status") == "check"]
    assert unchecked and all("NOT VERIFIED" in r["content"] for r in unchecked)
