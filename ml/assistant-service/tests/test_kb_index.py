"""Without a database: the indexed text and its hash (B2), topic tags (B3), the glossary's
Urdu keywords for search, and the evaluation script's own logic.

The database side (migration 0003, loading and searching the indexed text) is in test_kb.py.
"""
from __future__ import annotations

import hashlib
import json

import numpy as np
import pytest

from app.services import kb_crops, kb_embed, kb_search, kb_topics
from scripts import eval_retrieval as ev
from scripts.load_knowledge_base import (EMBEDDINGS_FILE, _fingerprint, read_corpus,
                                         read_precomputed)

WHEAT_PLAN = {"slug": "pb-pp-wheat-2023-24", "title": "Production plan for wheat 2023-24",
              "title_ur": "پیداواری منصوبہ برائے گندم 2023-24"}
FAO = {"slug": "zz-fao", "title": "Crop water requirements", "title_ur": None}


# --------------------------------------------------------------------------- #
# B2: the indexed text
# --------------------------------------------------------------------------- #

def test_an_english_passage_is_indexed_under_title_crops_and_heading():
    row = {"lang": "en", "crops": ["wheat", "rice_basmati"], "section": "Irrigation",
           "content": "Apply the first irrigation 20-25 days after sowing."}
    assert kb_embed.index_text(FAO, row) == (
        "Crop water requirements | Wheat, Rice (Basmati, fine) | Irrigation\n"
        "Apply the first irrigation 20-25 days after sowing.")
    assert kb_embed.index_heading("en", "Irrigation") == "Irrigation"


def test_missing_parts_of_the_header_are_left_out():
    row = {"lang": "en", "crops": [], "section": None, "content": "Turn the heap."}
    assert kb_embed.index_text(FAO, row) == "Crop water requirements\nTurn the heap."


def test_a_urdu_passage_is_indexed_in_urdu_and_normalised():
    # Arabic yeh and kaf, a diacritic and Urdu digits, as the source may type them.
    content = "گندم كي كاشتِ ۲۰ نومبر تك"
    row = {"lang": "ur", "crops": ["wheat"], "section": None, "content": content}
    indexed = kb_embed.index_text(WHEAT_PLAN, row)
    assert indexed == "پیداواری منصوبہ برائے گندم 2023-24 | گندم\nگندم کی کاشت 20 نومبر تک"
    assert row["content"] == content                             # the stored text is not touched
    assert kb_embed.index_heading("ur", "وقتِ كاشت") == "وقت کاشت"


def test_a_urdu_passage_of_a_document_without_an_urdu_title_uses_the_english_one():
    row = {"lang": "ur", "crops": [], "section": None, "content": "متن"}
    assert kb_embed.index_text(FAO, row).startswith("Crop water requirements\n")


def test_the_index_hash_covers_the_whole_indexed_text():
    row = {"lang": "en", "crops": ["wheat"], "section": "Sowing", "content": "Sow in November."}
    a = kb_embed.index_hash(kb_embed.index_text(FAO, row))
    assert a == hashlib.sha256(kb_embed.index_text(FAO, row).encode()).hexdigest()[:16]
    assert a != kb_embed.index_hash(kb_embed.index_text({**FAO, "title": "Other"}, row))
    assert a != kb_embed.index_hash(kb_embed.index_text(FAO, {**row, "crops": ["maize"]}))
    assert a != kb_embed.index_hash(kb_embed.index_text(FAO, {**row, "section": "Time"}))
    # Not the content hash: a vector file from before headers matches nothing.
    assert a != hashlib.sha256(row["content"].encode()).hexdigest()[:16]


def _write(folder, docs, chunks):
    (folder / "documents.json").write_text(json.dumps({"documents": docs}), encoding="utf-8")
    (folder / "chunks.jsonl").write_text("".join(json.dumps(c, ensure_ascii=False) + "\n" for c in chunks),
                                         encoding="utf-8")
    return folder


def _doc(slug, title):
    return {"slug": slug, "title": title, "title_ur": None, "publisher": "Test", "country": "PK",
            "language": "en", "doc_type": "crop_detail", "crops": ["wheat"], "metadata_from": "document",
            "source_file": f"{slug}.pdf", "sha256": "0" * 64}


def _chunk(doc, seq, content, section="Sowing"):
    return {"id": f"{doc}:{seq:04d}", "document": doc, "seq": seq, "page_start": 1, "page_end": 1,
            "section": section, "lang": "en", "crops": ["wheat"], "content": content,
            "content_hash": hashlib.sha256(content.encode()).hexdigest()[:16], "meta": {}}


def test_the_loader_attaches_the_indexed_text_and_a_renamed_document_changes_its_fingerprint(tmp_path):
    rows = [_chunk("a", 1, "Sow in November.")]
    _, chunks = read_corpus(_write(tmp_path, [_doc("a", "Wheat guide")], rows))
    row = chunks["a"][0]
    assert row["index_text"] == "Wheat guide | Wheat | Sowing\nSow in November."
    assert row["index_heading"] == "Sowing" and row["index_hash"] == kb_embed.index_hash(row["index_text"])
    before = _fingerprint("0" * 64, chunks["a"])
    _, renamed = read_corpus(_write(tmp_path, [_doc("a", "Wheat production plan")], rows))
    assert renamed["a"][0]["content_hash"] == row["content_hash"]
    assert _fingerprint("0" * 64, renamed["a"]) != before


def test_a_shipped_vector_is_keyed_by_the_index_hash(tmp_path):
    vectors = np.eye(2, 4, dtype=np.float16)
    np.savez_compressed(tmp_path / EMBEDDINGS_FILE, model=np.array("m"), ids=np.array(["a:0001", "a:0002"]),
                        hashes=np.array(["h1", "h2"]), vectors=vectors)
    shipped = read_precomputed(tmp_path, "m")
    assert set(shipped) == {("a:0001", "h1"), ("a:0002", "h2")}
    assert read_precomputed(tmp_path, "other-model") == {}


# --------------------------------------------------------------------------- #
# Query side: the same normalisation
# --------------------------------------------------------------------------- #

def test_question_words_are_normalised_like_urdu_passages():
    assert kb_search.query_terms("گندم كي كاشت كب كريں؟") == ["گندم", "کاشت"]
    assert kb_search.query_terms("wheat sowing time") == ["wheat", "sowing", "time"]


def test_a_crop_typed_with_arabic_letters_is_still_named():
    assert kb_crops.detect("كپاس ميں گلابی سنڈی") == ["cotton"]


# --------------------------------------------------------------------------- #
# B3: topic tags
# --------------------------------------------------------------------------- #

@pytest.mark.parametrize("question, topics", [
    ("When should wheat be sown in Punjab?", ["sowing_time"]),
    ("گندم کی کاشت کا بہترین وقت کیا ہے", ["sowing_time"]),
    ("gandum ki kasht kab karni chahiye", ["sowing_time"]),
    ("gandum ko pani kab dena hai", ["irrigation"]),
    ("گندم میں جڑی بوٹیوں کی تلفی کیسے کریں", ["weeds"]),
    ("aphid control in wheat", ["pests"]),
    ("گندم کی کنگی کی بیماری کا علاج", ["diseases"]),
    ("How much urea and DAP should I apply to wheat per acre?", ["fertilizer"]),
    ("When should the rice nursery be transplanted?", ["sowing_time"]),
    ("Which basmati rice varieties are grown in Punjab?", ["varieties"]),
    ("دھان میں تنے کی سنڈی کا تدارک", ["pests"]),
    ("plant population of hybrid maize per acre", ["seed_rate"]),
    ("How do I store wheat grain safely after harvest?", ["harvest", "storage"]),
    ("Who won the cricket world cup?", []),
    ("bitcoin ki qeemat kya hai aaj", []),
], ids=lambda x: x if isinstance(x, str) else None)
def test_a_question_names_its_topics(question, topics):
    assert kb_topics.topics_in(question) == topics


def test_words_are_matched_whole_not_inside_other_words():
    assert kb_topics.topics_in("This can be done.") == []          # "can" is not the fertilizer
    assert kb_topics.topics_in("in June (joon) and July") == []     # joon is June, not mites
    assert kb_topics.topics_in("raised beds") == []


def test_a_passage_is_tagged_from_its_headings():
    content = "# گندم کا وقت کاشت\n## آبپاش علاقہ جات\nآبپاش علاقوں میں یوریا اور ڈی اے پی کے بعد ..."
    # The body names urea and DAP; the heading decides.
    assert kb_topics.passage_topics(None, content) == ["sowing_time"]
    assert kb_topics.passage_topics("Fertilizer", "Apply 1 bag DAP at sowing.") == ["fertilizer"]


def test_without_a_topic_heading_the_first_lines_decide():
    table = "| نام کیڑا | شناخت | انسداد |\n| --- | --- | --- |\n| تیلا | ... | ... |"
    assert kb_topics.passage_topics(None, table) == ["pests"]
    assert kb_topics.passage_topics("Crop Detail", "Onion is grown for its bulbs. Sow the nursery in "
                                    "October; transplanting follows.") == ["sowing_time"]


def test_a_passage_no_rule_fits_is_general():
    assert kb_topics.passage_topics("Introduction", "Pakistan is an agricultural country.") == ["general"]


def test_several_topics_come_in_the_contract_order():
    assert kb_topics.passage_topics(None, "# کھادوں کی سفارشات\n# آبپاشی\n# وقت کاشت") == [
        "sowing_time", "fertilizer", "irrigation"]


# --------------------------------------------------------------------------- #
# The glossary's Urdu keywords
# --------------------------------------------------------------------------- #

def test_urdu_keywords_are_the_topic_then_crop_names_from_the_glossary():
    words = kb_search.urdu_keywords(["wheat"], ["sowing_time"])
    assert words[0] == "وقت کاشت" and "کاشت کا وقت" in words and words[-1] == "گندم"
    assert "general" not in kb_search.urdu_keywords(["wheat"], ["general", "seed_rate"])
    assert kb_search.urdu_keywords(["wheat"], ["general"]) == []     # a crop name alone ranks nothing


def test_an_ambiguous_word_is_used_only_with_its_crop():
    with_crop = kb_search.urdu_keywords(["barley"], ["sowing_time"])
    assert "جو" in with_crop
    # The same words with no crop: no جو, no پنجاب, even if a glossary form were one.
    assert not {"جو", "پنجاب"} & set(kb_search.urdu_keywords([], ["sowing_time", "irrigation"]))


def test_keywords_become_phrases_in_the_query():
    assert kb_search.keyword_query(["وقتِ کاشت", "گندم", "وقت کاشت"]) == ["وقت <-> کاشت", "گندم"]
    assert len(kb_search.keyword_query([f"لفظ{n}" for n in range(30)])) == kb_search.MAX_TERMS


# --------------------------------------------------------------------------- #
# The evaluation script
# --------------------------------------------------------------------------- #

QUESTIONS = [
    {"id": "wheat-sowing-en", "lang": "en", "question": "q", "expected": ["d"]},
    {"id": "rice-zinc-en", "lang": "en", "question": "q", "expected": ["d"]},
    {"id": "agro-wheat-temp-en", "lang": "en", "question": "q", "expected": ["d"]},
    {"id": "cotton-pbw-en", "lang": "en", "question": "q", "expected": ["d"]},
    {"id": "none-car", "lang": "en", "question": "q", "expected": []},
]


def test_only_keeps_the_prefixes_and_every_off_topic_question():
    kept = ev.select_questions(QUESTIONS, ["wheat", "rice", "agro-wheat"])
    assert [q["id"] for q in kept] == ["wheat-sowing-en", "rice-zinc-en", "agro-wheat-temp-en", "none-car"]
    assert ev.select_questions(QUESTIONS, None) == QUESTIONS


def _row(qid, rank, found=5, answerable=True, strict=None, lang="en"):
    row = {"id": qid, "lang": lang, "answerable": answerable, "rank": rank, "found": found, "ms": 1.0,
           "top_ids": [f"x:{n}" for n in range(found)][:5]}
    if strict is not None:
        row["strict_rank"] = strict or None
    return row


def test_off_topic_questions_are_a_refusal_test_apart_from_recall():
    rows = [_row("a", 1, strict=2), _row("b", None, strict=0), _row("none-1", None, found=0, answerable=False),
            _row("none-2", None, found=3, answerable=False)]
    summary = ev.summarise(rows)
    assert summary["all"]["questions"] == 2 and summary["all"]["recall@5"] == 0.5
    assert summary["all"]["strict@5"] == 0.5 and summary["all"]["strict_mrr@10"] == 0.25
    assert "rejected" not in summary["all"]
    assert ev.refusal(rows) == {"declined": 1, "questions": 2, "answered": ["none-2"]}


def test_the_v2_cache_never_keeps_the_hypothetical_passage():
    understood = {"en": "wheat sowing time", "crop": "wheat", "topics": ["sowing_time"], "is_broad": False,
                  "hypothetical": "Wheat is sown ..."}
    assert ev.cacheable_v2(understood) == {"en": "wheat sowing time", "crop": "wheat",
                                           "topics": ["sowing_time"], "is_broad": False}


def test_live_v2_rewrites_are_cached_resumed_and_failures_never_cached(tmp_path):
    from app.services import llm
    cache = tmp_path / "v2.jsonl"
    calls: list[str] = []

    def understand(question, history, hint):
        calls.append(question)
        if question == "bad json":
            return None
        if question == "quota":
            raise llm.LlmError("429")
        return {"en": question.upper(), "crop": None, "topics": [], "is_broad": False, "hypothetical": "h"}

    qs = [{"id": "a", "question": "a"}, {"id": "b", "question": "bad json"}, {"id": "c", "question": "quota"},
          {"id": "d", "question": "d"}]
    done, _ = ev.live_rewrites_v2(qs, cache, understand)
    assert set(done) == {"a"}                      # b unusable (not cached), c stopped the run
    assert [json.loads(line)["id"] for line in cache.read_text(encoding="utf-8").splitlines()] == ["a"]
    assert "hypothetical" not in cache.read_text(encoding="utf-8")
    calls.clear()
    qs[2]["question"] = "c"                         # the quota is back
    done, _ = ev.live_rewrites_v2(qs, cache, understand)
    assert calls == ["bad json", "c", "d"]          # a was not asked again; b is asked again
    assert set(done) == {"a", "c", "d"}


def test_v2_arguments_follow_contract_section_12():
    kwargs = ev.v2_arguments({"q": {"en": "rice nursery transplanting", "crop": "rice_basmati",
                                    "topics": ["sowing_time"], "is_broad": False}},
                             [{"id": "q", "question": "dhan ki paneeri kab lagayen"}])
    assert kwargs["q"]["rewrites"][0] == "rice nursery transplanting"
    assert kwargs["q"]["prefer_crops"][:2] == ["rice_basmati", "rice_coarse"]
    assert "crops" not in kwargs["q"]                 # the model's crop is never a hard filter
    assert kwargs["q"]["topics"] == ["sowing_time"] and kwargs["q"]["is_broad"] is False


def test_compare_lists_what_changed_per_question():
    old = {"modes": {"hybrid": {"rows": [_row("a", 1, strict=6), _row("b", 2, strict=1),
                                         _row("none-1", None, found=2, answerable=False)],
                                "summary": {"all": {"recall@5": 1.0}}}}}
    new_rows = [_row("a", 1, strict=2), _row("b", 2, strict=1), _row("none-1", None, found=0, answerable=False)]
    new_rows[0]["top_ids"] = ["x:0", "y:9"]
    new = {"modes": {"hybrid": {"rows": new_rows, "summary": ev.summarise(new_rows)}}}
    lines = ev.compare(old, new)
    assert lines[0].startswith("== hybrid: recall@5 1.0 -> 1.0")
    assert any(line.startswith("  a: strict 6 -> 2 (gained @5)") for line in lines)
    assert not any(line.startswith("  b:") for line in lines)
    assert any("none-1: now declined" in line for line in lines)
