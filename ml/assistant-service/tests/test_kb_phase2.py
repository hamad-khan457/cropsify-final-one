"""Phase 2 search (contracts section 12) without a database: the soft crop preference
(B5), the topic boost, decomposition of broad questions (B6), HyDE (B7), and the
evaluation script's handling of them.

Search runs here against an in-memory stand-in: every function of kb_search that would
reach the database is replaced by one that records what it was given, so a test can show
what would have been sent. The database side is in test_kb.py.
"""
from __future__ import annotations

import json

import pytest

from app.services import kb_embed, kb_search, prompts
from scripts import eval_retrieval as ev

SECRET = "HYPOTHETICAL-PASSAGE-7f3c wheat is sown in the first fortnight of November"


def _row(i, *, doc="pb-pp-wheat-2023-24", lang="ur", crops=("wheat",), topics=(), country="PK"):
    return {"id": i, "lang": lang, "crops": list(crops), "content": f"text of {i}", "meta": {},
            "page_start": 1, "page_end": 1, "section": None, "twin_group_id": i, "is_translation": False,
            "topics": list(topics), "slug": doc, "title": doc, "publisher": "P", "country": country,
            "edition": None, "doc_type": "production_plan"}


ROWS = {
    "w:0007": _row("w:0007", topics=["sowing_time"]),
    "w:0028": _row("w:0028", topics=["pests"]),
    "rot:0001": _row("rot:0001", doc="pk-agro-rotation", lang="en", crops=("rice_basmati", "rice_coarse")),
    "fao:0001": _row("fao:0001", doc="zz-fao", lang="en", crops=(), country="ZZ"),
}


class Recorder:
    """Stands in for the database: records every call that would have reached it."""

    def __init__(self, monkeypatch, ranking=("w:0007", "rot:0001", "fao:0001", "w:0028")):
        self.sql: list[tuple] = []          # (function, where, params) sent towards the database
        self.embedded: list[str] = []       # texts compared in memory by kb_embed.ranked
        ranking = list(ranking)

        def candidate_ids(conn, where, params):
            self.sql.append(("candidates", where, dict(params)))
            return list(ROWS)

        def text_ranked(conn, terms, where, params, k):
            self.sql.append(("text", where, {**params, "terms": list(terms)}))
            return [(i, 1.0 / n) for n, i in enumerate(ranking, start=1)]

        def ranked(conn, query, candidate_ids, k, min_similarity=None):
            self.embedded.append(query)
            return [(i, 0.9 - n / 100) for n, i in enumerate(ranking) if i in candidate_ids]

        def group_info(conn, ids):
            self.sql.append(("group_info", "", {"ids": sorted(ids)}))
            return ({i: i for i in ids},
                    {i: kb_search.SourceDoc(ROWS[i]["slug"], ROWS[i]["country"], ROWS[i]["doc_type"],
                                            tuple(ROWS[i]["crops"])) for i in ids})

        def group_rows(conn, groups):
            self.sql.append(("group_rows", "", {"ids": list(groups)}))
            return {g: ROWS[g] for g in groups}, {}

        def rows(conn, ids):
            self.sql.append(("rows", "", {"ids": list(ids)}))
            return {i: ROWS[i] for i in ids}

        def diversify(conn, order, limit):
            self.sql.append(("diversify", "", {"ids": [i for i, _ in order]}))
            return list(order)[:limit]

        def unreadable(conn, crops, countries):
            self.sql.append(("unreadable", "", {"crops": list(crops), "countries": list(countries)}))
            return []

        for name, fake in (("_candidate_ids", candidate_ids), ("_text_ranked", text_ranked),
                           ("_group_info", group_info), ("_group_rows", group_rows), ("_rows", rows),
                           ("_diversify", diversify), ("_unreadable_sources", unreadable)):
            monkeypatch.setattr(kb_search, name, fake)
        monkeypatch.setattr(kb_embed, "ranked", ranked)

    def wheres(self) -> list[str]:
        return [w for _, w, _ in self.sql if w]


class NoDatabase:
    """A connection that refuses every statement: nothing may bypass the recorded functions."""

    def execute(self, *a, **kw):
        raise AssertionError(f"unexpected database call: {a!r}")

    scalars = execute


@pytest.fixture()
def db(monkeypatch):
    return Recorder(monkeypatch)


# --------------------------------------------------------------------------- #
# B5: the soft crop preference
# --------------------------------------------------------------------------- #

def test_the_crop_the_question_names_wins_over_the_models():
    # Gate 1: "What crop should I sow after rice?" understood as crop = wheat. Gate 2: کماد
    # (sugarcane) understood as maize. The farmer's own words decide when they name a crop.
    assert kb_search.preferred_crops(["wheat"], ["What crop should I sow after rice?", "crop after wheat"]) ==         ["rice_basmati", "rice_coarse"]
    assert kb_search.preferred_crops(["maize"], ["کماد کی کاشت کب کریں؟", "maize sowing time"]) == ["sugarcane"]
    assert kb_search.preferred_crops(["sorghum"], ["bajra kab kasht karna chahiye", "sorghum"]) == ["pearl_millet"]
    # A question that names no crop: the model's crop and the rewrites' crops.
    assert kb_search.preferred_crops(["rice_basmati"], ["nursery", "wheat nursery"]) ==         ["rice_basmati", "rice_coarse", "wheat"]
    assert kb_search.preferred_crops([], ["compost heap"]) == []


def test_the_rice_rotation_question_keeps_rice_passages_with_crop_wheat(db):
    body = kb_search.search(NoDatabase(), "What crop should I sow after rice?",
                            rewrites=["crop to sow after rice"], prefer_crops=["wheat"], twins=True)
    # A boost, never a filter (Gate 2: the saline-soil question lost barley to a filter).
    assert not any(":prefer" in w or "cardinality(c.crops)" in w for w in db.wheres())
    assert "rot:0001" in [r["id"] for r in body["results"]]


def test_a_hard_crop_filter_still_wins_over_the_preference(db):
    kb_search.search(NoDatabase(), "after rice", crops=["wheat"], prefer_crops=["wheat"], twins=True)
    assert not any("prefer" in p for _, _, p in db.sql)
    assert all(p.get("crops") == ["wheat"] for _, w, p in db.sql if w)


def test_without_the_new_arguments_nothing_new_is_sent(db):
    for twins in (False, True):
        kb_search.search(NoDatabase(), "When should wheat be sown?", twins=twins)
    assert not any("prefer" in p or "boost_topics" in p for _, _, p in db.sql)
    assert not any("c.topics" in w or ":prefer" in w for w in db.wheres())


# --------------------------------------------------------------------------- #
# The topic boost
# --------------------------------------------------------------------------- #

@pytest.mark.parametrize("twins", [False, True])
def test_topics_add_a_ranking_of_the_tagged_passages_of_the_crops_in_play(db, twins):
    body = kb_search.search(NoDatabase(), "When should wheat be sown?", prefer_crops=["wheat"],
                            topics=["sowing_time", "general", "not-a-topic"], twins=twins)
    boosted = [(w, p) for _, w, p in db.sql if "boost_topics" in p]
    assert boosted and all(p["boost_topics"] == ["sowing_time"] for _, p in boosted)
    assert all("c.topics && CAST(:boost_topics AS text[])" in w and ":boost_crops" in w for w, _ in boosted)
    assert body["results"][0]["id"] == "w:0007"


def test_text_mode_boosts_by_words_within_the_topic(db):
    kb_search.search(NoDatabase(), "When should wheat be sown?", topics=["sowing_time"], mode="text")
    texts = [p for f, _, p in db.sql if f == "text" and "boost_topics" in p]
    assert len(texts) == 1 and "wheat" in texts[0]["terms"]


def test_a_broad_question_gets_no_topic_boost_when_not_decomposed(db):
    kb_search.search(NoDatabase(), "complete wheat guide", topics=["sowing_time"], is_broad=True,
                     decomposition=False)
    assert not any("boost_topics" in p for _, _, p in db.sql)


# --------------------------------------------------------------------------- #
# B6: decomposition
# --------------------------------------------------------------------------- #

def test_each_topic_is_phrased_with_the_crop():
    assert kb_search.topic_query("sowing_time", ["wheat"]) == "wheat sowing time"
    assert kb_search.topic_query("fertilizer", ["rice_basmati", "rice_coarse"]) == "rice fertilizer"
    assert kb_search.topic_query("harvest", []) == "harvest"


def _sub(*hits):
    return {"results": [{"id": i, "topics": t} for i, t in hits], "warnings": []}


def test_the_best_result_of_each_topic_is_kept_in_topic_order():
    per_topic = [("varieties", _sub(("a", ["general"]), ("b", ["varieties"]))),
                 ("sowing_time", _sub(("b", ["varieties", "sowing_time"]), ("c", ["sowing_time"]))),
                 ("seed_rate", _sub(("d", ["pests"]))),                  # nothing tagged: left out
                 ("fertilizer", _sub(("e", ["fertilizer"])))]
    merged = kb_search.merge_topic_results(per_topic)
    assert [(r["id"], r["topic"]) for r in merged] == [("b", "varieties"), ("c", "sowing_time"),
                                                      ("e", "fertilizer")]


def test_at_most_max_broad_results_come_back():
    per_topic = [(t, _sub((t, [t]), (t + "-2", [t]))) for t in kb_search.FULL_GUIDE]
    merged = kb_search.merge_topic_results(per_topic)
    assert len(merged) == kb_search.MAX_BROAD == 10
    # Every topic gets its first passage before a heavy topic takes a second.
    assert {r["topic"] for r in merged} == set(kb_search.FULL_GUIDE)


def test_heavy_topics_take_two_passages_in_topic_order():
    per_topic = [("sowing_time", _sub(("s1", ["sowing_time"]), ("s2", ["sowing_time"]))),
                 ("fertilizer", _sub(("f1", ["fertilizer"]), ("x", ["general"]), ("f2", ["fertilizer"]))),
                 ("irrigation", _sub(("f1", ["fertilizer", "irrigation"]), ("i1", ["irrigation"])))]
    merged = kb_search.merge_topic_results(per_topic)
    assert [(r["id"], r["topic"]) for r in merged] == [("s1", "sowing_time"), ("f1", "fertilizer"),
                                                      ("f2", "fertilizer"), ("i1", "irrigation")]
    assert len(kb_search.merge_topic_results(per_topic, max_results=3)) == 3


def test_a_broad_question_is_searched_topic_by_topic(monkeypatch):
    calls = []

    def fake_search(conn, query, **kw):
        calls.append(kw)
        topic = kw["topics"][0]
        return {"results": [{"id": f"x:{topic}", "topics": [topic]}], "warnings": [kb_search.NO_MATCH_WARNING],
                "mode": "hybrid", "crops_named": ["wheat"]}

    monkeypatch.setattr(kb_search, "search", fake_search)
    body = kb_search._decomposed(NoDatabase(), "complete wheat guide", ["complete wheat guide", "wheat guide"],
                                 ["complete"], None, crops=None, lang=None, doc_types=None,
                                 countries=["PK", "ZZ"], mode="hybrid", twins=True, prefer_crops=["wheat"],
                                 hypothetical=None, hyde=None)
    assert [c["topics"] for c in calls] == [[t] for t in kb_search.FULL_GUIDE]
    assert all(c["is_broad"] is False and c["prefer_crops"] == ["wheat"] for c in calls)
    assert calls[1]["rewrites"] == ["wheat guide", "wheat sowing time"]
    assert [r["topic"] for r in body["results"]] == list(kb_search.FULL_GUIDE)    # 10 topics, MAX_BROAD 10
    assert all(c["expand"] is False for c in calls)  # sub-searches never expand: the merged results do, once
    assert body["warnings"] == []                    # a sub-search's "no match" is not the answer's


def test_given_topics_replace_the_full_guide_order(monkeypatch):
    seen = []
    monkeypatch.setattr(kb_search, "search", lambda conn, q, **kw: (seen.append(kw["topics"][0]),
                                                                    {"results": [], "warnings": []})[1])
    body = kb_search._decomposed(NoDatabase(), "q", ["q"], ["q"], ["irrigation", "fertilizer"], crops=None,
                                 lang=None, doc_types=None, countries=["PK"], mode="text", twins=False,
                                 prefer_crops=None, hypothetical=None, hyde=None)
    assert seen == ["irrigation", "fertilizer"]
    assert body["results"] == [] and body["warnings"] == [kb_search.NO_MATCH_WARNING]


def test_decomposition_follows_its_flag(monkeypatch, db):
    called = []
    monkeypatch.setattr(kb_search, "_decomposed", lambda *a, **kw: called.append(kw) or {"results": []})
    monkeypatch.setenv("ASSISTANT_USE_DECOMPOSITION", "0")
    kb_search.search(NoDatabase(), "complete wheat guide", is_broad=True)
    assert called == []
    monkeypatch.setenv("ASSISTANT_USE_DECOMPOSITION", "1")
    kb_search.search(NoDatabase(), "complete wheat guide", is_broad=True)
    assert len(called) == 1
    kb_search.search(NoDatabase(), "complete wheat guide", is_broad=False)
    assert len(called) == 1                          # only a broad question is decomposed


# --------------------------------------------------------------------------- #
# B7: HyDE - one more meaning ranking, nowhere else
# --------------------------------------------------------------------------- #

@pytest.mark.parametrize("twins", [False, True])
def test_the_hypothetical_passage_is_compared_in_memory_only(db, twins):
    body = kb_search.search(NoDatabase(), "When should wheat be sown?", prefer_crops=["wheat"],
                            topics=["sowing_time"], hypothetical=SECRET, hyde=True, twins=twins)
    assert SECRET in db.embedded                                   # it is a meaning ranking ...
    assert SECRET not in json.dumps(db.sql, ensure_ascii=False)    # ... and never sent to the database
    assert SECRET not in json.dumps(body, ensure_ascii=False)      # ... nor returned
    prompt = prompts.knowledge_prompt(lang="en", hits=body["results"], warnings=body["warnings"])
    assert SECRET not in prompt                                    # ... nor put before the model


def test_without_the_flag_the_hypothetical_passage_is_not_used(db, monkeypatch):
    monkeypatch.delenv("ASSISTANT_USE_HYDE", raising=False)
    kb_search.search(NoDatabase(), "When should wheat be sown?", hypothetical=SECRET, twins=True)
    assert SECRET not in db.embedded
    monkeypatch.setenv("ASSISTANT_USE_HYDE", "1")
    kb_search.search(NoDatabase(), "When should wheat be sown?", hypothetical=SECRET, twins=True)
    assert SECRET in db.embedded


def test_hyde_adds_nothing_in_text_mode(db):
    kb_search.search(NoDatabase(), "When should wheat be sown?", hypothetical=SECRET, hyde=True, mode="text")
    assert db.embedded == []


def test_a_decomposed_broad_question_never_returns_the_hypothetical(db):
    body = kb_search.search(NoDatabase(), "complete wheat guide", prefer_crops=["wheat"], is_broad=True,
                            decomposition=True, hypothetical=SECRET, hyde=True, twins=True)
    assert SECRET not in json.dumps(body, ensure_ascii=False)
    assert SECRET not in json.dumps(db.sql, ensure_ascii=False)
    assert body["results"] and all(r["topic"] in r["topics"] for r in body["results"])


# --------------------------------------------------------------------------- #
# The evaluation script
# --------------------------------------------------------------------------- #

def test_the_v2_cache_keeps_the_model_but_never_the_hypothetical():
    u = {"en": "q", "crop": None, "topics": [], "is_broad": False, "model": "gemini:x", "hypothetical": "h"}
    assert ev.cacheable_v2(u) == {"en": "q", "crop": None, "topics": [], "is_broad": False, "model": "gemini:x"}


def test_hyde_runs_keep_hypotheticals_beside_the_cache_and_ask_again_for_missing_ones(tmp_path):
    cache = tmp_path / "v2.jsonl"
    cache.write_text(json.dumps({"id": "a", "understood": {"en": "A", "crop": None, "topics": [],
                                                           "is_broad": False, "model": "m"}}) + "\n",
                     encoding="utf-8")
    calls = []

    def understand(question, history, hint):
        calls.append(question)
        return {"en": question.upper(), "crop": None, "topics": [], "is_broad": False, "model": "m",
                "hypothetical": f"hyp {question}"}

    qs = [{"id": "a", "question": "a"}, {"id": "b", "question": "b"}]
    done, hyps = ev.live_rewrites_v2(qs, cache, understand, keep_hypothetical=True)
    assert calls == ["a", "b"] and hyps == {"a": "hyp a", "b": "hyp b"}
    assert done["a"] == {"en": "A", "crop": None, "topics": [], "is_broad": False, "model": "m"}  # not rewritten
    assert "hyp" not in cache.read_text(encoding="utf-8")
    assert ev.hypotheticals_file(cache).exists()
    calls.clear()
    ev.live_rewrites_v2(qs, cache, understand, keep_hypothetical=True)
    assert calls == []                                # everything cached now
    _, none = ev.live_rewrites_v2(qs, cache, understand, keep_hypothetical=False)
    assert none == {}                                 # without --hyde the file is not even read


def test_v2_kwargs_prefer_the_crops_the_question_names_too():
    kwargs = ev.v2_kwargs("What crop should I sow after rice?",
                          {"en": "crop to sow after rice", "crop": "wheat", "topics": [], "is_broad": False},
                          "hyp")
    assert set(kwargs["prefer_crops"]) == {"rice_basmati", "rice_coarse"}   # the question's crop wins (Gate 2)
    assert kwargs["rewrites"] == ["crop to sow after rice"] and kwargs["hypothetical"] == "hyp"


def test_v2_kwargs_come_from_the_service_when_it_has_them(monkeypatch):
    from app.services import answer
    monkeypatch.setattr(answer, "v2_search_kwargs",
                        lambda u, question, scan: {"prefer_crops": ["x"], "rewrites": [u["en"], "extra"]},
                        raising=False)
    # is_broad and the hypothetical are always passed: --hyde switches HyDE per run.
    assert ev.v2_kwargs("q", {"en": "E", "crop": None, "topics": [], "is_broad": False}) == {
        "prefer_crops": ["x"], "rewrites": ["E", "extra"], "is_broad": False, "hypothetical": None}
    assert ev.v2_kwargs("q", {"en": "E", "crop": None, "topics": [], "is_broad": True}, "hyp")["hypothetical"] == "hyp"


def test_topic_coverage_counts_topics_with_a_gold_passage_in_the_first_eight():
    gold = {"sowing_time": ["w:7"], "fertilizer": ["w:18", "w:19"], "harvest": ["w:37"], "pests": ["w:28"]}
    results = [{"id": i} for i in ["w:7", "x", "w:19", "y", "z", "q", "r", "s", "w:37"]]
    assert ev.topic_coverage(results, gold, k=8) == 0.5     # w:37 is ninth
    assert ev.topic_coverage(results, gold) == 0.75         # within the MAX_BROAD (10) a broad question sends
    rows = [{"id": "b1", "topic_coverage": 0.5}, {"id": "b2", "topic_coverage": 1.0}, {"id": "n"}]
    assert ev.coverage(rows) == {"questions": 2, "topic_coverage": 0.75, "by_question": {"b1": 0.5, "b2": 1.0}}


def test_run_passes_the_v2_arguments_and_the_flags(monkeypatch):
    seen = []
    monkeypatch.setattr(kb_search, "search", lambda conn, q, **kw: (seen.append((q, kw)),
                                                                    {"results": [], "mode": "hybrid"})[1])
    questions = [{"id": "a", "lang": "en", "question": "qa", "expected": ["d"]},
                 {"id": "broad-x", "lang": "en", "question": "qb", "expected": ["d"], "broad": True,
                  "topic_gold": {"sowing_time": ["w:7"]}}]
    out = ev.run(None, questions, "hybrid", kwargs={"a": {"rewrites": ["A"], "prefer_crops": ["wheat"]}},
                 twins=True, decomposition=True, hyde=False)
    (_, a), (_, b) = seen
    assert a["prefer_crops"] == ["wheat"] and a["rewrites"] == ["A"] and "is_broad" not in a
    assert b["is_broad"] is True                     # no understanding: the label stands in
    assert all(kw["twins"] is True and kw["decomposition"] is True and kw["hyde"] is False for _, kw in seen)
    assert out["coverage"] == {"questions": 1, "topic_coverage": 0.0, "by_question": {"broad-x": 0.0}}


def test_the_broad_questions_have_gold_for_every_topic_they_cover():
    questions = ev.read_questions(ev.QUESTIONS)
    gold = json.loads((ev.ROOT / "data" / "eval" / "gold.json").read_text(encoding="utf-8"))
    broad = [q for q in questions if q.get("broad")]
    assert {q["id"] for q in broad} >= {"broad-wheat-en", "broad-wheat-ur", "broad-wheat-roman", "broad-rice-en"}
    for q in broad:
        assert set(q["topic_gold"]) <= set(kb_search.FULL_GUIDE), q["id"]
        assert set(gold[q["id"]]) == {i for ids in q["topic_gold"].values() for i in ids}, q["id"]


def _hit(i, doc="d", expanded=()):
    return {"id": i, "citation": {"document": doc}, "expanded_ids": list(expanded)}


def test_gold_coverage_counts_the_gold_passages_the_model_reads():
    gold = {"w:7", "w:8", "w:14"}
    results = [_hit("w:7"), _hit("x", doc="other"), _hit("w:14")]
    assert ev.gold_coverage(results, gold, k=3) == 0.667
    assert ev.gold_coverage(results, gold, k=1) == 1.0          # one slot, one gold passage in it
    assert ev.gold_coverage([_hit("w:7", expanded=["w:8"]), _hit("w:14")], gold, k=2) == 1.0
    assert ev.gold_coverage(results, set(), k=3) is None


def test_noise_is_the_share_read_that_is_neither_gold_nor_from_an_expected_document():
    results = [_hit("w:7", doc="plan"), _hit("p:2", doc="plan"), _hit("z:1", doc="fao")]
    assert ev.noise(results, {"w:7"}, {"plan"}, k=3) == 0.333
    assert ev.noise(results, {"w:7"}, {"plan"}, k=2) == 0.0
    assert ev.noise([], set(), {"plan"}, k=3) is None


def test_as_served_searches_with_the_services_limit_and_measures_everything_returned(monkeypatch):
    from app.services import answer
    seen = []
    results = [_hit(f"w:{n}", doc="plan") for n in range(6)]
    monkeypatch.setattr(kb_search, "search", lambda conn, q, **kw: (seen.append(kw),
                                                                    {"results": results, "mode": "hybrid"})[1])
    questions = [{"id": "a", "lang": "en", "question": "qa", "expected": ["plan"]},
                 {"id": "b", "lang": "en", "question": "qb", "expected": ["plan"], "broad": True}]
    out = ev.run(None, questions, "hybrid", gold={"a": ["w:5", "w:0"]}, as_served=True, expand=True, rerank=False)
    assert [kw["limit"] for kw in seen] == [answer.PASSAGES, answer.BROAD_PASSAGES]
    assert all(kw["expand"] is True and kw["rerank"] is False for kw in seen)
    a = out["rows"][0]
    assert a["gold_cov"] == 1.0 and a["noise"] == 0.0 and a["read"] == 6
    assert out["summary"]["all"]["gold_cov"] == 1.0


def test_without_overrides_the_search_flags_decide(monkeypatch):
    seen = []
    monkeypatch.setattr(kb_search, "search", lambda conn, q, **kw: (seen.append(kw),
                                                                    {"results": [], "mode": "hybrid"})[1])
    ev.run(None, [{"id": "a", "lang": "en", "question": "qa", "expected": ["d"]}], "hybrid")
    assert "expand" not in seen[0] and "rerank" not in seen[0] and seen[0]["limit"] == ev.K_MRR


def test_the_reranker_reads_the_english_rewrite_not_the_farmers_roman_urdu():
    # The farmer's words come first; the cross-encoder cannot read Roman Urdu (it scored
    # answerable Roman Urdu questions 0.0001 when given them).
    assert kb_search.rerank_query(["gandum ki kasht kab karein", "wheat sowing time Punjab",
                                   "گندم کی کاشت کا وقت"]) == "wheat sowing time Punjab"
    # An Urdu question: its English rewrite, wherever it stands among the rewrites.
    assert kb_search.rerank_query(["گندم کی کاشت کب کریں", "گندم کاشت", "when to sow wheat"]) == "when to sow wheat"
    # No English rewrite: the question itself.
    assert kb_search.rerank_query(["گندم کی کاشت کب کریں", "گندم کاشت"]) == "گندم کی کاشت کب کریں"
    assert kb_search.rerank_query(["when to sow wheat"]) == "when to sow wheat"
