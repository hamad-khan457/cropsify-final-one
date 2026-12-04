"""The assistant's knowledge base: the loader, the search and its warnings.

Database tests run against the throwaway test schema tests/harness.py resets and
migrates, with a small corpus written here - so every expected hit is known.
Embeddings come from a deterministic stand-in (hashed bag of words, with a two-word
Urdu-to-English map so cross-language matching can be tested); one test uses the real
model when sentence-transformers is installed. The last test checks the real build in
data/knowledge_base and needs no database.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path

import numpy as np
import pytest
from sqlalchemy import func, select

from app import tables as t
from app.services import kb_embed, kb_search
from app.services.kb_search import _fuse, query_terms
from scripts.load_knowledge_base import (DATA_DIR, EMBEDDINGS_FILE, CorpusError, export_embeddings,
                                         load, read_corpus, read_precomputed)
from tests.harness import API, audit_rows_since, last_audit_id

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
    # A Urdu passage is indexed under the Urdu title (kb_embed.index_text), so the English
    # title's "wheat" does not reach Urdu text.
    _doc("ur-wheat-plan", language="ur", crops=["wheat"], pages_total=5, pages_indexed=1,
         pages_missing={"image": "2-5"}, title_ur="گندم کا منصوبہ"),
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


SYNONYMS = {"گندم": "wheat", "تیلا": "aphids"}


def fake_encoder(name="test:bag-of-words") -> kb_embed.Encoder:
    def encode(texts):
        out = np.zeros((len(texts), 1024), dtype=np.float32)
        for row, s in enumerate(texts):
            s = s.removeprefix(kb_embed.QUERY_PREFIX).removeprefix(kb_embed.PASSAGE_PREFIX)
            for word in query_terms(s):
                word = SYNONYMS.get(word, word)
                out[row, int(hashlib.md5(word.encode()).hexdigest(), 16) % 1024] += 1.0
            norm = np.linalg.norm(out[row])
            if norm:
                out[row] /= norm
        return out
    return kb_embed.Encoder(name=name, encode=encode, min_similarity=0.15)


@pytest.fixture(scope="module")
def encoder():
    enc = fake_encoder()
    kb_embed.use_encoder(enc)
    yield enc
    kb_embed.use_encoder(None)


@pytest.fixture(scope="module")
def corpus(kb, tmp_path_factory, encoder):
    folder = write_corpus(tmp_path_factory.mktemp("kb") / "base")
    result = load(kb, folder)
    assert sorted(result["loaded"]) == sorted(d["slug"] for d in DOCS)
    assert result["embedded"] == len(CHUNKS)
    return folder


def _embedding_models(kb) -> dict[str, str]:
    with kb.connect() as conn:
        return dict(conn.execute(select(t.kb_chunks.c.id, t.kb_chunks.c.embedding_model)).all())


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
    assert result["loaded"] == [] and result["removed"] == [] and result["embedded"] == 0
    assert audit_rows_since(kb, before) == []


def test_every_passage_gets_a_vector_from_the_current_model(kb, corpus, encoder):
    assert set(_embedding_models(kb).values()) == {encoder.name}


def test_only_a_changed_documents_passages_are_embedded_again(kb, corpus, tmp_path):
    changed = [dict(c) for c in CHUNKS]
    changed[0] = _chunk("pk-wheat-guide", 1, "Spray only when aphids reach 20 per tiller.",
                        section="Aphid control", crops=["wheat"])
    try:
        assert load(kb, write_corpus(tmp_path / "v4", chunks=changed))["embedded"] == 2
    finally:
        assert load(kb, corpus)["embedded"] == 2


def test_a_new_model_re_embeds_everything_instead_of_mixing_vector_spaces(kb, corpus, encoder):
    other = fake_encoder("test:bag-of-words-v2")
    kb_embed.use_encoder(other)
    try:
        assert load(kb, corpus)["embedded"] == len(CHUNKS)
        assert set(_embedding_models(kb).values()) == {other.name}
    finally:
        kb_embed.use_encoder(encoder)
        assert load(kb, corpus)["embedded"] == len(CHUNKS)


def test_shipped_vectors_are_used_and_only_stale_ones_recomputed(kb, corpus, encoder, tmp_path):
    folder = write_corpus(tmp_path / "shipped")
    assert export_embeddings(kb, folder, encoder.name) == len(CHUNKS)
    assert len(read_precomputed(folder, encoder.name)) == len(CHUNKS)
    assert read_precomputed(folder, "some-other-model") == {}
    # One passage changes after the export: its shipped vector no longer matches its hash.
    changed = [dict(c) for c in CHUNKS]
    changed[1] = _chunk("pk-wheat-guide", 2, "Wheat is sown from 5 to 20 November.",
                        section="Sowing time", crops=["wheat"])
    write_corpus(folder, chunks=changed)
    assert (folder / EMBEDDINGS_FILE).exists()

    seen: list[str] = []
    counting = kb_embed.Encoder(name=encoder.name, min_similarity=encoder.min_similarity,
                                encode=lambda texts: (seen.extend(texts), encoder.encode(texts))[1])
    try:
        kb_embed.use_encoder(fake_encoder("test:another-model"))
        load(kb, corpus)                            # now no passage has an encoder.name vector
        kb_embed.use_encoder(counting)
        assert load(kb, folder)["embedded"] == len(CHUNKS)
        assert seen == [kb_embed.PASSAGE_PREFIX
                        + "Pk Wheat Guide | Wheat | Sowing time\nWheat is sown from 5 to 20 November."]
        assert set(_embedding_models(kb).values()) == {encoder.name}
    finally:
        kb_embed.use_encoder(encoder)
        load(kb, corpus)


def test_the_shipped_vectors_cover_the_committed_build():
    documents, chunks = read_corpus(DATA_DIR)
    shipped = read_precomputed(DATA_DIR, "intfloat/multilingual-e5-small")
    # Keyed by the index hash: a vector counts only if it was made from the text indexed now.
    current = {(r["id"], r["index_hash"]) for rows in chunks.values() for r in rows}
    missing = current - set(shipped)
    assert not missing, (f"{len(missing)} passages have no shipped vector: run "
                         "scripts/load_knowledge_base.py --export-embeddings")


def _refuse(exc):
    def load_model(name):
        raise exc
    return load_model


def test_without_the_model_the_text_still_loads_and_says_why(kb, corpus, encoder, tmp_path, monkeypatch):
    kb_embed.use_encoder(None)
    monkeypatch.setattr(kb_embed, "_load_model", _refuse(OSError("no files")))
    changed = CHUNKS + [_chunk("pk-wheat-guide", 3, "Irrigate wheat at crown root initiation.",
                               crops=["wheat"])]
    try:
        result = load(kb, write_corpus(tmp_path / "v5", chunks=changed))
        assert result["loaded"] == ["pk-wheat-guide"] and result["embedded"] == 0
        assert "no files" in result["embedding_unavailable"]
        assert _embedding_models(kb)["pk-wheat-guide:0003"] is None
    finally:
        kb_embed.use_encoder(encoder)
        load(kb, corpus)


def test_a_changed_passage_reloads_only_its_document_with_an_audit_row(kb, corpus, tmp_path):
    changed = [dict(c) for c in CHUNKS]
    changed[1] = _chunk("pk-wheat-guide", 2, "Wheat is sown from 10 to 25 November.",
                        section="Sowing time", crops=["wheat"])
    before = last_audit_id(kb)
    try:
        assert load(kb, write_corpus(tmp_path / "v2", chunks=changed))["loaded"] == ["pk-wheat-guide"]
        rows = audit_rows_since(kb, before)
        assert [(r.action, r.document_slug) for r in rows] == [("import", "pk-wheat-guide")]
        assert rows[0].before["chunks"] == rows[0].after["chunks"] == 2
        with kb.connect() as conn:
            text = conn.scalar(select(t.kb_chunks.c.content).where(t.kb_chunks.c.id == "pk-wheat-guide:0002"))
        assert text == "Wheat is sown from 10 to 25 November."
    finally:
        load(kb, corpus)


def test_a_passage_retagged_with_other_crops_reloads_its_document(kb, corpus, tmp_path):
    changed = [dict(c) for c in CHUNKS]
    changed[1] = {**changed[1], "crops": sorted({*changed[1]["crops"], "barley"})}
    try:
        assert load(kb, write_corpus(tmp_path / "retag", chunks=changed))["loaded"] == [changed[1]["document"]]
        with kb.connect() as conn:
            crops = conn.scalar(select(t.kb_chunks.c.crops).where(t.kb_chunks.c.id == changed[1]["id"]))
        assert "barley" in crops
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
        assert [(r.action, r.document_slug) for r in audit_rows_since(kb, before)] == [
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


def test_in_text_mode_an_english_word_does_not_find_urdu_text(client, corpus):
    # Words only: the caller would have to send the crop's Urdu name too.
    assert search(client, query="wheat", lang="ur", mode="text")["results"] == []
    both = search(client, query="wheat گندم", lang="ur", mode="text")
    assert [r["id"] for r in both["results"]] == ["ur-wheat-plan:0001"]


def test_hybrid_finds_english_passages_for_an_urdu_question(client, corpus):
    question = "گندم پر تیلا"                                # "aphid on wheat"
    text_only = search(client, query=question, mode="text")
    assert all(r["lang"] == "ur" for r in text_only["results"])

    body = search(client, query=question)
    assert body["mode"] == "hybrid"
    by_id = {r["id"]: r for r in body["results"]}
    assert "pk-wheat-guide:0001" in by_id
    found = by_id["pk-wheat-guide:0001"]["match"]
    assert found["text_rank"] is None and found["vector_rank"] is not None
    assert found["similarity"] >= 0.15


def test_a_passage_found_both_ways_outranks_one_found_one_way(client, corpus):
    top = search(client, query="wheat aphids")["results"][0]
    assert top["match"]["text_rank"] is not None and top["match"]["vector_rank"] is not None


def test_reciprocal_rank_fusion_adds_reciprocal_ranks():
    fused = _fuse(["a", "b", "c"], ["c", "a"])
    assert [i for i, _ in fused] == ["a", "c", "b"]
    assert fused[0][1] == pytest.approx(1 / 61 + 1 / 62)
    assert fused[2][1] == pytest.approx(1 / 62)


def test_vector_search_keeps_the_filters_and_the_foreign_rule(client, corpus):
    body = search(client, query="wheat aphids", mode="vector")
    assert body["mode"] == "vector" and body["results"]
    assert {r["citation"]["country"] for r in body["results"]} == {"PK"}
    assert all(r["match"]["text_rank"] is None for r in body["results"])
    assert search(client, query="wheat aphids", mode="vector", crops=["cotton"])["results"] == []


def test_without_the_model_search_falls_back_to_text_and_says_so(client, corpus, encoder, monkeypatch):
    kb_embed.use_encoder(None)
    monkeypatch.setattr(kb_embed, "_load_model", _refuse(ImportError("torch")))
    try:
        body = search(client, query="How do I control aphids in my wheat?")
        assert body["mode"] == "text"
        assert body["results"][0]["id"] == "pk-wheat-guide:0001"
    finally:
        kb_embed.use_encoder(encoder)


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
    ({"query": "wheat", "mode": "fuzzy"}, "mode"),
], ids=["only filler words", "unknown crop", "bad country", "bad mode"])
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


def test_the_real_model_matches_an_urdu_question_to_english_text(kb, client, corpus, encoder):
    pytest.importorskip("sentence_transformers")
    kb_embed.use_encoder(None)                     # the configured model
    try:
        try:
            real = kb_embed.encoder()
        except kb_embed.EmbeddingsUnavailable as exc:
            pytest.skip(f"embedding model not available: {exc}")
        load(kb, corpus)
        # "When should I spray if aphids attack wheat?" Alone, e5-small links the Urdu
        # question to the English aphid passage (above the floor) but ranks it weakly. With the
        # index header ("Pk Wheat Guide | Wheat | Aphid control"): aphid 0.811, sowing 0.791
        # (below the 0.80 floor), compost 0.792; before headers 0.807, 0.814, 0.813. That is
        # why the gateway sends an English rewrite too, and with it the aphid passage comes first.
        question = "گندم پر سست تیلے کا حملہ ہو تو سپرے کب کریں"
        alone = search(client, query=question, mode="vector", lang="en")
        assert alone["mode"] == "vector"
        assert "pk-wheat-guide:0001" in {r["id"] for r in alone["results"]}
        rewritten = search(client, query=question, rewrites=["when to spray aphids in wheat"])
        assert rewritten["results"][0]["id"] == "pk-wheat-guide:0001", [
            (r["id"], r["match"]) for r in rewritten["results"]]
        assert search(client, query="submarine periscope repair", mode="vector")["results"] == [], (
            f"{real.name}: unrelated text passed the similarity floor {real.min_similarity}")
    finally:
        kb_embed.use_encoder(encoder)
        load(kb, corpus)


# --------------------------------------------------------------------------- #
# English twins (migration 0002, ASSISTANT_USE_TWINS)
# --------------------------------------------------------------------------- #

TWIN_TEXT = "Complete wheat sowing within the first fifteen days of November."
TWIN = {**_chunk("ur-wheat-plan", 1, TWIN_TEXT, lang="en", crops=["wheat"]),
        "id": "ur-wheat-plan:0001~en", "twin_group_id": "ur-wheat-plan:0001", "is_translation": True,
        "translation_model": "test:translator", "verified": False, "topics": ["sowing_time"]}


@pytest.fixture()
def twins(kb, corpus, tmp_path):
    """The corpus plus an English twin of the Urdu wheat passage; the plain corpus after."""
    result = load(kb, write_corpus(tmp_path / "twins", chunks=CHUNKS + [TWIN]))
    try:
        yield result
    finally:
        load(kb, corpus)


def _kb_rows(kb, slug):
    c = t.kb_chunks.c
    with kb.connect() as conn:
        return {r.id: r for r in conn.execute(select(c.id, c.seq, c.lang, c.twin_group_id, c.is_translation,
                                                     c.translation_model, c.verified, c.topics)
                                              .where(c.document_slug == slug))}


def test_every_original_passage_is_its_own_twin_group(kb, corpus):
    with kb.connect() as conn:
        rows = conn.execute(select(t.kb_chunks.c.id, t.kb_chunks.c.twin_group_id,
                                   t.kb_chunks.c.is_translation, t.kb_chunks.c.verified,
                                   t.kb_chunks.c.topics)).all()
    assert len(rows) == len(CHUNKS)
    assert all(r.twin_group_id == r.id and not r.is_translation and not r.verified and r.topics == []
               for r in rows)


def test_a_twin_loads_beside_its_original_with_the_same_seq(kb, twins):
    assert twins["loaded"] == ["ur-wheat-plan"] and twins["embedded"] == 2
    rows = _kb_rows(kb, "ur-wheat-plan")
    original, twin = rows["ur-wheat-plan:0001"], rows["ur-wheat-plan:0001~en"]
    assert (original.seq, original.lang, original.is_translation) == (1, "ur", False)
    assert (twin.seq, twin.lang, twin.is_translation, twin.twin_group_id) == (1, "en", True, "ur-wheat-plan:0001")
    assert (twin.translation_model, twin.verified, twin.topics) == ("test:translator", False, ["sowing_time"])


def test_loading_the_twin_build_again_writes_nothing(kb, twins, tmp_path):
    before = last_audit_id(kb)
    assert load(kb, write_corpus(tmp_path / "again", chunks=CHUNKS + [TWIN]))["loaded"] == []
    assert audit_rows_since(kb, before) == []


def test_a_translation_marked_reviewed_reloads_its_document(kb, twins, tmp_path):
    reviewed = {**TWIN, "verified": True}
    assert load(kb, write_corpus(tmp_path / "reviewed", chunks=CHUNKS + [reviewed]))["loaded"] == [
        "ur-wheat-plan"]
    assert _kb_rows(kb, "ur-wheat-plan")["ur-wheat-plan:0001~en"].verified is True


def test_twins_are_not_counted_as_passages_of_a_document(client, twins):
    body = client.get(f"{API}/kb/documents").json()
    assert body["chunks"] == len(CHUNKS)


def test_without_the_flag_twins_are_never_searched(client, twins, monkeypatch):
    monkeypatch.delenv("ASSISTANT_USE_TWINS", raising=False)
    for mode in ("text", "vector", "hybrid"):
        body = search(client, query="first fifteen days of November", mode=mode)
        ids = [r["id"] for r in body["results"]]
        assert not any(i.endswith("~en") for i in ids), (mode, ids)
    # Words only in the translation do not find the Urdu passage.
    text_ids = [r["id"] for r in search(client, query="fifteen days", mode="text")["results"]]
    assert "ur-wheat-plan:0001" not in text_ids


def test_with_twins_an_english_question_finds_the_urdu_passage_through_its_twin(kb, twins):
    with kb.connect() as conn:
        body = kb_search.search(conn, "fifteen days", mode="text", twins=True)
    assert [r["id"] for r in body["results"]] == ["ur-wheat-plan:0001"]
    hit = body["results"][0]
    assert hit["lang"] == "ur" and hit["content"] == CHUNKS[3]["content"]
    assert hit["citation"]["document"] == "ur-wheat-plan" and hit["citation"]["page_start"] == 1
    assert {k: hit[k] for k in ("twin_group_id", "doc_id", "page", "authority", "topics",
                                "urdu_text", "english_text")} == {
        "twin_group_id": "ur-wheat-plan:0001", "doc_id": "ur-wheat-plan", "page": 1, "authority": "PK",
        "topics": ["sowing_time"], "urdu_text": CHUNKS[3]["content"], "english_text": TWIN_TEXT}
    assert hit["match"]["text_rank"] == 1


def test_with_twins_a_group_found_by_both_rows_appears_once(kb, twins):
    with kb.connect() as conn:
        body = kb_search.search(conn, "wheat sowing November", rewrites=["گندم کی کاشت نومبر"], twins=True)
    ids = [r["id"] for r in body["results"]]
    assert ids.count("ur-wheat-plan:0001") == 1 and not any(i.endswith("~en") for i in ids)
    assert len(ids) == len(set(ids))
    hit = next(r for r in body["results"] if r["id"] == "ur-wheat-plan:0001")
    assert hit["english_text"] == TWIN_TEXT and hit["match"]["text_rank"] is not None


def test_the_flag_turns_twin_search_on_through_the_api(client, twins, monkeypatch):
    monkeypatch.setenv("ASSISTANT_USE_TWINS", "1")
    body = search(client, query="fifteen days", mode="text")
    assert [r["id"] for r in body["results"]] == ["ur-wheat-plan:0001"]
    assert body["results"][0]["english_text"] == TWIN_TEXT
    assert body["results"][0]["authority"] == "PK"


def test_with_twins_foreign_guidance_is_still_flagged(kb, twins):
    with kb.connect() as conn:
        body = kb_search.search(conn, "wheat aphid spray", countries=["PK", "IN"], mode="text", twins=True)
    hit = next(r for r in body["results"] if r["citation"]["document"] == "in-wheat-manual")
    assert hit["authority"] == "foreign" and hit["urdu_text"] is None and hit["english_text"]
    assert any(w.startswith("Results from IN are foreign guidance") for w in body["warnings"])


# --------------------------------------------------------------------------- #
# Indexed text (migration 0003) and the glossary's Urdu keywords
# --------------------------------------------------------------------------- #

def _indexed_row(kb, chunk_id):
    c = t.kb_chunks.c
    with kb.connect() as conn:
        return conn.execute(select(c.content, c.index_heading, c.index_text, c.index_hash)
                            .where(c.id == chunk_id)).one()


def test_a_passage_is_indexed_with_its_documents_title_crops_and_heading(kb, corpus):
    english = _indexed_row(kb, "pk-wheat-guide:0001")
    assert english.content == CHUNKS[0]["content"]                  # stored and cited unchanged
    assert english.index_text == f"Pk Wheat Guide | Wheat | Aphid control\n{CHUNKS[0]['content']}"
    assert english.index_heading == "Aphid control"
    assert english.index_hash == kb_embed.index_hash(english.index_text)
    urdu = _indexed_row(kb, "ur-wheat-plan:0001")                     # Urdu title and crop name
    assert urdu.index_text == f"گندم کا منصوبہ | گندم\n{CHUNKS[3]['content']}"
    assert urdu.content == CHUNKS[3]["content"]


def test_a_word_only_in_the_header_finds_the_passage(client, corpus):
    # The aphid passage never says "wheat"; its document and crop tag do.
    assert "wheat" not in CHUNKS[0]["content"].lower()
    ids = [r["id"] for r in search(client, query="wheat", mode="text")["results"]]
    assert "pk-wheat-guide:0001" in ids


def test_urdu_typed_with_arabic_letters_finds_urdu_text(client, corpus):
    body = search(client, query="كاشت", mode="text")              # Arabic kaf, as some keyboards type it
    assert body["terms"] == ["کاشت"]
    assert [r["id"] for r in body["results"]] == ["ur-wheat-plan:0001"]


def test_with_twins_an_english_question_reaches_the_urdu_plan_through_glossary_keywords(kb, corpus):
    question = "When should wheat be sown?"
    with kb.connect() as conn:
        without = kb_search.search(conn, question, mode="text", twins=False)
        grouped = kb_search.search(conn, question, mode="text", twins=True)
    assert "ur-wheat-plan:0001" not in [r["id"] for r in without["results"]]
    hit = next(r for r in grouped["results"] if r["id"] == "ur-wheat-plan:0001")
    assert hit["match"]["text_rank"] is not None


def test_a_renamed_document_is_indexed_and_embedded_again(kb, corpus, tmp_path):
    renamed = [{**d, "title": "Wheat Guide For Punjab"} if d["slug"] == "pk-wheat-guide" else d for d in DOCS]
    try:
        result = load(kb, write_corpus(tmp_path / "renamed", docs=renamed))
        assert result["loaded"] == ["pk-wheat-guide"] and result["embedded"] == 2
        assert _indexed_row(kb, "pk-wheat-guide:0002").index_text.startswith("Wheat Guide For Punjab | Wheat")
    finally:
        load(kb, corpus)


def test_vectors_made_from_other_text_are_never_taken(kb, corpus, encoder, tmp_path):
    # A file from before index headers holds content hashes: it must match no passage.
    folder = write_corpus(tmp_path / "old-vectors")
    assert export_embeddings(kb, folder, encoder.name) == len(CHUNKS)
    with np.load(folder / EMBEDDINGS_FILE, allow_pickle=False) as f:
        ids, vectors = f["ids"], f["vectors"]
    content_hash = {c["id"]: c["content_hash"] for c in CHUNKS}
    np.savez_compressed(folder / EMBEDDINGS_FILE, model=np.array(encoder.name), ids=ids,
                        hashes=np.array([content_hash[i] for i in ids.tolist()]), vectors=vectors)
    seen: list[str] = []
    counting = kb_embed.Encoder(name=encoder.name, min_similarity=encoder.min_similarity,
                                encode=lambda texts: (seen.extend(texts), encoder.encode(texts))[1])
    try:
        kb_embed.use_encoder(fake_encoder("test:another-model"))
        load(kb, corpus)
        kb_embed.use_encoder(counting)
        assert load(kb, folder)["embedded"] == len(CHUNKS)
        assert len(seen) == len(CHUNKS)                 # every vector from the model, none from the file
    finally:
        kb_embed.use_encoder(encoder)
        load(kb, corpus)


# --------------------------------------------------------------------------- #
# Phase 2 (contracts section 12): crop preference, topics, decomposition, HyDE
# --------------------------------------------------------------------------- #

ROTATION_DOC = _doc("pk-agro-rotation", doc_type="rotation_rules")
ROTATION = _chunk("pk-agro-rotation", 1, "Crop rotation after rice: follow with berseem or a pulse; "
                  "do not follow with rice again.", section="Rice: crop rotation",
                  crops=["rice_basmati", "rice_coarse", "berseem"])
TAGGED = [{**c, "topics": {"pk-wheat-guide:0001": ["pests"], "pk-wheat-guide:0002": ["sowing_time"],
                           "ur-wheat-plan:0001": ["sowing_time"]}.get(c["id"], [])} for c in CHUNKS]


@pytest.fixture()
def phase2(kb, corpus, tmp_path):
    """The corpus with topic tags and a rice rotation passage (not tagged wheat); the plain corpus after."""
    load(kb, write_corpus(tmp_path / "phase2", docs=DOCS + [ROTATION_DOC], chunks=TAGGED + [ROTATION]))
    try:
        yield
    finally:
        load(kb, corpus)


@pytest.mark.parametrize("twins", [False, True])
def test_the_models_crop_does_not_hide_the_crop_the_question_names(kb, phase2, twins):
    # Gate 1 regression: "What crop should I sow after rice?" understood as crop = wheat.
    question = "What crop should I sow after rice?"
    with kb.connect() as conn:
        soft = kb_search.search(conn, question, prefer_crops=["wheat"], mode="text", twins=twins)
        hard = kb_search.search(conn, question, crops=["wheat"], mode="text", twins=twins)
    assert "pk-agro-rotation:0001" in [r["id"] for r in soft["results"]]
    assert "pk-agro-rotation:0001" not in [r["id"] for r in hard["results"]]     # what the hard filter did


def test_the_crop_preference_leans_but_never_drops_other_crops(kb, phase2):
    # Gate 2: as a filter it dropped the barley passage that answers "a crop for saline soil
    # where wheat fails". A preference may reorder; every passage stays eligible.
    with kb.connect() as conn:
        plain = [r["id"] for r in kb_search.search(conn, "compost heap aphids", mode="text")["results"]]
        cotton = [r["id"] for r in kb_search.search(conn, "compost heap aphids", mode="text",
                                                    prefer_crops=["cotton"])["results"]]
    assert "pk-wheat-guide:0001" in plain and "pk-wheat-guide:0001" in cotton
    assert "zz-compost-guide:0001" in cotton


def test_topics_lift_the_passages_tagged_with_them(kb, phase2):
    with kb.connect() as conn:
        body = kb_search.search(conn, "wheat", mode="text", prefer_crops=["wheat"], topics=["sowing_time"])
    assert body["results"][0]["id"] == "pk-wheat-guide:0002"
    assert body["results"][0]["topics"] == ["sowing_time"]


def test_a_broad_question_returns_one_passage_per_topic_in_guide_order(kb, phase2):
    with kb.connect() as conn:
        body = kb_search.search(conn, "complete guide to growing wheat", prefer_crops=["wheat"],
                                is_broad=True, decomposition=True, mode="text")
    assert [(r["id"], r["topic"]) for r in body["results"]] == [
        ("pk-wheat-guide:0002", "sowing_time"), ("pk-wheat-guide:0001", "pests")]
    with kb.connect() as conn:
        flat = kb_search.search(conn, "complete guide to growing wheat", prefer_crops=["wheat"],
                                is_broad=True, decomposition=False, mode="text")
    assert all("topic" not in r for r in flat["results"])


def test_the_hypothetical_passage_is_never_stored_or_returned(kb, phase2):
    secret = "HYPOTHETICAL-9d2e: wheat in Punjab is sown from 1 to 20 November"
    before = last_audit_id(kb)
    with kb.connect() as conn:
        body = kb_search.search(conn, "When should wheat be sown?", prefer_crops=["wheat"],
                                hypothetical=secret, hyde=True, twins=True)
    assert body["results"] and secret not in json.dumps(body, ensure_ascii=False)
    assert audit_rows_since(kb, before) == []
    with kb.connect() as conn:
        stored = conn.scalar(select(func.count()).select_from(t.kb_chunks)
                             .where(t.kb_chunks.c.content.contains("HYPOTHETICAL-9d2e")))
    assert stored == 0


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


# --------------------------------------------------------------------------- #
# Neighbour expansion (ASSISTANT_USE_EXPAND)
# --------------------------------------------------------------------------- #

PLAN_DOCS = [_doc("pk-fert-plan", crops=["wheat"]),
             _doc("ur-fert-plan", language="ur", crops=["wheat"], title_ur="کھاد کا منصوبہ")]
PLAN_CHUNKS = [
    _chunk("pk-fert-plan", 1, "Weak soil: 2 bags DAP and 2 bags urea per acre.", section="Fertilizer", crops=["wheat"]),
    _chunk("pk-fert-plan", 2, "Medium soil: 1.5 bags DAP and 1.5 bags urea per acre.", section="Fertilizer",
           crops=["wheat"]),
    _chunk("pk-fert-plan", 3, "Strong soil: 1 bag DAP and 1 bag urea per acre.", section="Fertilizer", crops=["wheat"]),
    _chunk("pk-fert-plan", 4, "Give the first irrigation 20 to 25 days after sowing.", section="Irrigation",
           crops=["wheat"]),
    _chunk("ur-fert-plan", 1, "کمزور زمین: دو بوری ڈی اے پی", lang="ur", section="کھاد", crops=["wheat"]),
    _chunk("ur-fert-plan", 2, "درمیانی زمین: ڈیڑھ بوری ڈی اے پی", lang="ur", section="کھاد", crops=["wheat"]),
    _chunk("ur-fert-plan", 3, "زرخیز زمین: ایک بوری ڈی اے پی", lang="ur", section="کھاد", crops=["wheat"]),
]
PLAN_TWINS = [{**_chunk("ur-fert-plan", seq, english, lang="en", crops=["wheat"]),
               "id": f"ur-fert-plan:{seq:04d}~en", "twin_group_id": f"ur-fert-plan:{seq:04d}",
               "is_translation": True, "translation_model": "test:translator", "verified": False, "topics": []}
              for seq, english in ((1, "Weak soil: two bags DAP."), (2, "Medium soil: one and a half bags DAP."))]


@pytest.fixture()
def plans(kb, corpus, tmp_path):
    """The corpus plus two plans whose fertilizer schedule runs over several passages."""
    load(kb, write_corpus(tmp_path / "plans", docs=DOCS + PLAN_DOCS, chunks=CHUNKS + PLAN_CHUNKS + PLAN_TWINS))
    try:
        yield
    finally:
        load(kb, corpus)


def _result(chunk, *, doc_type="production_plan", country="PK", english=None):
    return {"id": chunk["id"], "lang": chunk["lang"], "content": chunk["content"],
            "urdu_text": chunk["content"] if chunk["lang"] == "ur" else None,
            "english_text": chunk["content"] if chunk["lang"] == "en" else english,
            "citation": {"document": chunk["document"], "country": country, "doc_type": doc_type,
                         "page_start": chunk["page_start"], "page_end": chunk["page_end"],
                         "section": chunk["section"]},
            "page": chunk["page_start"]}


def test_a_plan_passage_brings_its_neighbours_of_the_same_section(kb, plans):
    with kb.connect() as conn:
        (out,) = kb_search.expand_neighbours(conn, [_result(PLAN_CHUNKS[1])])
    assert out["id"] == "pk-fert-plan:0002" and out["expanded_ids"] == ["pk-fert-plan:0001", "pk-fert-plan:0003"]
    assert out["content"].split("\n") == [PLAN_CHUNKS[0]["content"], PLAN_CHUNKS[1]["content"],
                                          PLAN_CHUNKS[2]["content"]]      # reading order
    assert out["english_text"] == out["content"] and out["urdu_text"] is None
    assert out["own_content"] == PLAN_CHUNKS[1]["content"]
    assert (out["citation"]["page_start"], out["citation"]["page_end"], out["page"]) == (1, 3, 1)


def test_another_section_a_passage_already_shown_and_other_sources_are_not_joined(kb, plans):
    with kb.connect() as conn:
        out = kb_search.expand_neighbours(conn, [_result(PLAN_CHUNKS[2]), _result(PLAN_CHUNKS[1]),
                                                 _result(CHUNKS[2], country="IN", doc_type="package_of_practices")])
    third, second, foreign = out
    assert "expanded_ids" not in third            # 4 is Irrigation, 2 is shown already
    assert second["expanded_ids"] == ["pk-fert-plan:0001"]               # 3 is shown already
    assert "expanded_ids" not in foreign


def test_a_urdu_passage_is_joined_only_where_its_english_can_follow(kb, plans):
    urdu = _result(PLAN_CHUNKS[5], english="Medium soil: one and a half bags DAP.")
    with kb.connect() as conn:
        (out,) = kb_search.expand_neighbours(conn, [urdu])
    assert out["expanded_ids"] == ["ur-fert-plan:0001"]                  # 3 has no twin
    assert out["urdu_text"] == "کمزور زمین: دو بوری ڈی اے پی\nدرمیانی زمین: ڈیڑھ بوری ڈی اے پی"
    assert out["english_text"] == "Weak soil: two bags DAP.\nMedium soil: one and a half bags DAP."


def test_expansion_keeps_to_its_budgets(kb, plans):
    with kb.connect() as conn:
        assert "expanded_ids" not in kb_search.expand_neighbours(conn, [_result(PLAN_CHUNKS[1])], per_hit=10)[0]
        (one,) = kb_search.expand_neighbours(conn, [_result(PLAN_CHUNKS[1])], per_hit=60)
        assert len(one["expanded_ids"]) == 1
        (none,) = kb_search.expand_neighbours(conn, [_result(PLAN_CHUNKS[1])], total=5)
        assert "expanded_ids" not in none


def test_search_expands_only_when_asked(kb, plans):
    with kb.connect() as conn:
        plain = kb_search.search(conn, "medium soil DAP urea", mode="text", limit=1, expand=False)
        joined = kb_search.search(conn, "medium soil DAP urea", mode="text", limit=1, expand=True)
    first = {r["id"]: r for r in joined["results"]}
    assert all("expanded_ids" not in r for r in plain["results"])
    assert any(r.get("expanded_ids") for r in first.values())
    ids = [i for r in joined["results"] for i in [r["id"], *(r.get("expanded_ids") or [])]]
    assert len(ids) == len(set(ids))                                     # nothing is read twice


# --------------------------------------------------------------------------- #
# Reranking (ASSISTANT_USE_RERANK), with a stand-in cross-encoder
# --------------------------------------------------------------------------- #

def _keyword_reranker(word: str, calls: list | None = None):
    """Scores a passage 0.9 when it holds `word`, else 0.1."""
    from app.services import kb_rerank

    def score(query, passages):
        if calls is not None:
            calls.append((query, list(passages)))
        return [0.9 if word in p.lower() else 0.1 for p in passages]
    return kb_rerank.Reranker(name="test:keyword", score=score)


@pytest.fixture()
def reranker():
    from app.services import kb_rerank
    yield kb_rerank.use_reranker
    kb_rerank.use_reranker(None)


def test_reranking_reorders_by_the_cross_encoder_and_records_its_score(kb, plans, reranker, monkeypatch):
    calls = []
    reranker(_keyword_reranker("strong", calls))
    monkeypatch.delenv("RERANK_MIN_SCORE", raising=False)
    with kb.connect() as conn:
        body = kb_search.search(conn, "DAP urea per acre soil", mode="text", twins=True, limit=3,
                                rerank=True, expand=False)
    assert body["results"][0]["id"] == "pk-fert-plan:0003"
    assert body["results"][0]["match"]["rerank"] == 0.9
    assert calls and calls[0][0] == "DAP urea per acre soil"
    assert all(p.split("\n", 1)[0].startswith(("Pk Fert Plan", "Ur Fert Plan", "Pk Wheat", "In Wheat", "Zz"))
               for p in calls[0][1])                       # the title leads what it reads


def test_the_threshold_cuts_what_the_model_reads_but_keeps_the_minimum(kb, plans, reranker, monkeypatch):
    reranker(_keyword_reranker("strong"))
    monkeypatch.setenv("RERANK_MIN_SCORE", "0.5")
    monkeypatch.setenv("RERANK_MIN_KEEP", "1")
    with kb.connect() as conn:
        body = kb_search.search(conn, "DAP urea per acre soil", mode="text", twins=True, limit=6, rerank=True,
                                expand=False)
    assert [r["id"] for r in body["results"]] == ["pk-fert-plan:0003"]


def test_without_a_model_the_fused_order_stands(kb, plans, reranker, monkeypatch):
    from app.services import kb_rerank
    monkeypatch.setattr(kb_rerank, "_load_model", lambda name: (_ for _ in ()).throw(OSError("offline")))
    reranker(None)
    with kb.connect() as conn:
        plain = kb_search.search(conn, "DAP urea per acre soil", mode="text", twins=True, limit=3, rerank=False)
        failed = kb_search.search(conn, "DAP urea per acre soil", mode="text", twins=True, limit=3, rerank=True)
    assert [r["id"] for r in failed["results"]] == [r["id"] for r in plain["results"]]
    assert "rerank" not in failed["results"][0]["match"]
