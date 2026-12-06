"""The reranker (kb_rerank) without a model or a database: what is kept, the score scale,
the fallback when the model cannot load, and the text it reads. The search side, with a
stand-in model, is in test_kb.py."""
from __future__ import annotations

import pytest

from app.services import kb_rerank, kb_search


@pytest.fixture(autouse=True)
def fresh():
    kb_rerank.use_reranker(None)
    yield
    kb_rerank.use_reranker(None)


SCORED = [("a", 0.20), ("b", 0.90), ("c", 0.55), ("d", 0.90), ("e", 0.05)]


def test_select_keeps_those_above_the_threshold_best_first():
    assert kb_rerank.select(SCORED, threshold=0.5, min_keep=1, max_keep=6) == [("b", 0.9), ("d", 0.9), ("c", 0.55)]


def test_select_never_keeps_fewer_than_min_keep_nor_more_than_max_keep():
    assert [g for g, _ in kb_rerank.select(SCORED, threshold=0.95, min_keep=3, max_keep=6)] == ["b", "d", "c"]
    assert [g for g, _ in kb_rerank.select(SCORED, threshold=0.0, min_keep=3, max_keep=2)] == ["b", "d"]
    assert [g for g, _ in kb_rerank.select(SCORED[:2], threshold=0.95, min_keep=3, max_keep=6)] == ["b", "a"]


def test_select_without_a_threshold_takes_the_best_and_ties_keep_the_fused_order():
    assert [g for g, _ in kb_rerank.select(SCORED, threshold=None, min_keep=3, max_keep=4)] == ["b", "d", "c", "a"]


def test_scores_are_put_on_zero_to_one_by_our_own_sigmoid():
    assert kb_rerank.sigmoid(0) == 0.5
    assert 0.999 < kb_rerank.sigmoid(8) < 1 and 0 <= kb_rerank.sigmoid(-800) < 0.001    # no overflow


def test_a_model_that_cannot_load_is_reported_and_not_retried_at_once(monkeypatch):
    tries = []

    def broken(name):
        tries.append(name)
        raise OSError("no files")

    monkeypatch.setattr(kb_rerank, "_load_model", broken)
    for _ in range(2):
        with pytest.raises(kb_rerank.RerankUnavailable):
            kb_rerank.reranker()
    assert len(tries) == 1 and kb_rerank.status()["state"] == "unavailable"


def test_status_never_loads_the_model(monkeypatch):
    monkeypatch.setattr(kb_rerank, "_load_model", lambda name: pytest.fail("loaded"))
    assert kb_rerank.status()["state"] == "not loaded"
    kb_rerank.use_reranker(kb_rerank.Reranker(name="fake", score=lambda q, ps: [0.5] * len(ps)))
    assert kb_rerank.status() == {"model": "fake", "state": "loaded", "device": "cpu"}


def test_the_device_is_cpu_unless_a_gpu_is_asked_for_and_present():
    assert kb_rerank.pick_device("cpu", cuda_available=True) == "cpu"       # the default never moves
    assert kb_rerank.pick_device("auto", cuda_available=True) == "cuda"
    assert kb_rerank.pick_device("cuda", cuda_available=True) == "cuda"
    assert kb_rerank.pick_device("auto", cuda_available=False) == "cpu"
    assert kb_rerank.pick_device("cuda", cuda_available=False) == "cpu"     # slow, but still reranked
    assert kb_rerank.pick_device("tpu", cuda_available=True) == "cpu"


def test_half_precision_only_where_the_card_is_fast_at_it():
    assert kb_rerank.use_fp16("auto", (7, 5), "NVIDIA GeForce RTX 2060")         # tensor cores
    assert kb_rerank.use_fp16("auto", (8, 6), "NVIDIA GeForce RTX 3060")
    # Same compute capability as RTX 20xx but no tensor cores: measured 9.5 s in fp16, 2.3 s in fp32.
    assert not kb_rerank.use_fp16("auto", (7, 5), "NVIDIA GeForce GTX 1650")
    assert not kb_rerank.use_fp16("auto", (6, 1), "NVIDIA GeForce GTX 1050 Ti")  # Pascal: slower too
    assert kb_rerank.use_fp16("1", (7, 5), "NVIDIA GeForce GTX 1650")            # forced on
    assert not kb_rerank.use_fp16("0", (8, 6), "NVIDIA GeForce RTX 3060")        # forced off


def test_the_reranker_reads_the_english_side_with_the_title():
    urdu = {"lang": "ur", "section": "شرح بیج", "title": "Wheat plan", "content": "اردو متن"}
    english = {"lang": "en", "section": "Seed rate", "title": "Wheat guide", "content": "Use 50 kg."}
    assert kb_search.rerank_text(urdu, {"content": "Seed rate is 50 kg."}) == "Wheat plan\nSeed rate is 50 kg."
    assert kb_search.rerank_text(urdu, None) == "Wheat plan\nاردو متن"
    assert kb_search.rerank_text(english, None) == "Wheat guide | Seed rate\nUse 50 kg."
    assert len(kb_search.rerank_text({**english, "content": "x" * 5000}, None)) == kb_search.RERANK_TEXT_CHARS


def test_rerank_settings_come_from_the_environment(monkeypatch):
    monkeypatch.delenv("RERANK_MIN_SCORE", raising=False)
    monkeypatch.delenv("RERANK_POOL", raising=False)
    assert kb_search.rerank_settings() == (20, None, 3)
    monkeypatch.setenv("RERANK_MIN_SCORE", "0.35")
    monkeypatch.setenv("RERANK_POOL", "12")
    assert kb_search.rerank_settings() == (12, 0.35, 3)
