"""The assistant's language and intent classifier: rules, model, endpoint, artifact.

The messages checked here are not in data/nlp/intents.csv. Model tests use the real
embedding model when installed; the fallback test forces the text-only classifier.
"""
from __future__ import annotations

import json

import pytest

from app.services import kb_embed, nlp
from tests.test_admin import API, client, kb  # noqa: F401


def _real_model_or_skip():
    pytest.importorskip("sentence_transformers")
    kb_embed.use_encoder(None)
    try:
        kb_embed.encoder()
    except kb_embed.EmbeddingsUnavailable as exc:
        pytest.skip(f"embedding model not available: {exc}")


@pytest.mark.parametrize("text, share", [
    ("گندم کی کاشت", 1.0), ("wheat", 0.0), ("wheat گندم", 4 / 9), ("123 ?", 0.0)])
def test_urdu_script_is_measured_by_its_share_of_letters(text, share):
    assert nlp.urdu_script_share(text) == pytest.approx(share)


@pytest.mark.parametrize("text, intent, lang", [
    ("gandum ko pani kitni dafa lagana chahiye", "kb_question", "roman_ur"),
    ("what is the sowing time of canola", "kb_question", "en"),
    ("سرسوں کی کاشت کب کریں", "kb_question", "ur"),
    ("how much have I spent on urea this year", "finance", "en"),
    ("meri fasal ka budget kitna bacha hai", "finance", "roman_ur"),
    ("meri kapas ke patte kyun jal rahe hain", "diagnosis", "roman_ur"),
    ("my tomato leaves have yellow patches", "diagnosis", "en"),
    ("kal barish hogi kya mere khet mein", "farm_status", "roman_ur"),
    ("who will win the election", "out_of_scope", "en"),
    ("assalam o alaikum, kaise hain aap", "greeting", "roman_ur"),
])
def test_unseen_messages_get_their_intent_and_language(text, intent, lang):
    _real_model_or_skip()
    out = nlp.classify(text)
    assert (out["intent"], out["lang"], out["features"]) == (intent, lang, "text+embedding"), out


def test_without_the_embedding_model_the_text_only_classifier_answers(monkeypatch):
    def unavailable():
        raise kb_embed.EmbeddingsUnavailable("not installed")
    monkeypatch.setattr(kb_embed, "encoder", unavailable)
    out = nlp.classify("aaj gandum ka rate kya hai")
    assert out["features"] == "text"
    assert out["intent"] == "market_price" and out["lang"] == "roman_ur"


def test_a_low_probability_is_flagged_so_the_caller_falls_back():
    b = nlp.bundle()
    out = nlp.classify_with(b, "x")
    assert out["low_confidence"] == (out["confidence"] < nlp.LOW_CONFIDENCE)
    assert len(out["alternatives"]) == 2


def test_the_endpoint_returns_the_contract(client):
    r = client.post(f"{API}/nlp/classify", json={"text": "کپاس میں گلابی سنڈی کا علاج"})
    assert r.status_code == 200, r.text
    body = r.json()
    assert set(body) == {"intent", "confidence", "low_confidence", "lang", "features", "alternatives",
                         "crops", "model"}
    assert body["lang"] == "ur" and body["model"]["rows"] == len(nlp.read_rows())
    assert body["crops"] == ["cotton"]
    assert client.post(f"{API}/nlp/classify", json={"text": "   "}).status_code == 422
    assert client.post(f"{API}/nlp/classify", json={"text": ""}).status_code == 422


def test_the_committed_artifact_was_trained_on_the_committed_data():
    # Editing intents.csv without re-running scripts/train_intent.py would serve a model
    # that does not match its data (or its metrics).
    metrics = json.loads((nlp.ARTIFACT_PATH.parent / "metrics.json").read_text(encoding="utf-8"))
    rows = nlp.read_rows()
    assert metrics["rows"] == len(rows)
    assert metrics["counts"] == {i: sum(1 for r in rows if r["intent"] == i) for i in nlp.INTENTS}
    assert metrics["intent"]["macro_f1"] >= 0.85
    assert set(metrics["intent"]["by_language"]) == set(nlp.LANGUAGES)
