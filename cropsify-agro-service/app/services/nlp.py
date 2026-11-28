"""The assistant's language and intent classifier (SRS M9 FE-1: a custom-trained NLP model).

Two questions about every chat message, answered before anything else is done with it:

  language   ur (Urdu script), roman_ur (Urdu written in Latin letters) or en. Urdu script
             is decided by the share of Arabic-script letters - no model needed. Telling
             Roman Urdu from English is learnt: "gandum ko pani kab dena" and "when to
             water wheat" share an alphabet, not a vocabulary.
  intent     what the gateway should do with it:
               kb_question   agronomy "how / when / which" - answered from the knowledge base
               farm_status   about the user's own parcels, tasks, weather, satellite, scans
               finance       the user's own budget, expenses, profit
               market_price  mandi rates and price trends
               diagnosis     symptoms the user sees on a crop, cause unknown
               greeting      hello, thanks, who are you
               out_of_scope  not about farming

Both are logistic regressions over TF-IDF of character n-grams, which copes with Urdu
script, Roman Urdu's spelling variants ("gandum", "gundum") and English alike. The
intent model adds word uni- and bigrams and the question's multilingual sentence
embedding (the knowledge base's e5 model, kb_embed), weighted x4. The n-grams learn the
shape of a request ("kitna kharcha", "rate kya hai"); the embedding knows what it is
about, which the n-grams cannot - "gari ka engine kaise theek karen" (fix a car engine)
is shaped like a farming how-to. Cross-validated on 446 rows, adding the embedding took
accuracy from 0.78 to 0.93 and out-of-scope F1 from 0.41 to 0.85. Without the model the
text-only intent model answers, and the response says so.

Trained in seconds on data/nlp/intents.csv by scripts/train_intent.py, which also
writes the cross-validated metrics.

The saved bundle (artifacts/nlp/intent.joblib) records the scikit-learn version that
made it. If the installed version differs, or the file is missing, the model is
retrained from the CSV in memory at first use rather than unpickled across versions.
"""
from __future__ import annotations

import csv
import logging
import threading
import unicodedata
from datetime import datetime, timezone
from pathlib import Path

from app.config import BASE_DIR
from app.services import kb_crops, kb_embed

log = logging.getLogger(__name__)

DATA_PATH = BASE_DIR / "data" / "nlp" / "intents.csv"
ARTIFACT_PATH = BASE_DIR / "artifacts" / "nlp" / "intent.joblib"
INTENTS = ("kb_question", "farm_status", "finance", "market_price", "diagnosis", "greeting",
           "out_of_scope")
LANGUAGES = ("ur", "roman_ur", "en")
# Below this the caller should not trust the intent; the assistant treats the message as
# a knowledge-base question, the route that can do least harm.
LOW_CONFIDENCE = 0.5
URDU_SCRIPT_SHARE = 0.5
EMBED_WEIGHT = 4.0      # chosen by cross-validation: x4, x6 and x8 were within noise, x1 worse


def read_rows(path: Path = DATA_PATH) -> list[dict]:
    with path.open(encoding="utf-8", newline="") as fh:
        rows = [{"intent": r["intent"].strip(), "lang": r["lang"].strip(), "text": r["text"].strip()}
                for r in csv.DictReader(fh) if r.get("text", "").strip()]
    bad = [r for r in rows if r["intent"] not in INTENTS or r["lang"] not in LANGUAGES]
    if bad:
        raise ValueError(f"{path.name}: unknown intent or language in {bad[:3]}")
    return rows


def normalise(text: str) -> str:
    # NFKC folds Arabic presentation forms and full-width Latin into their plain letters.
    return " ".join(unicodedata.normalize("NFKC", text).lower().split())


def _is_arabic_script(ch: str) -> bool:
    cp = ord(ch)
    return (0x0600 <= cp <= 0x06FF or 0x0750 <= cp <= 0x077F or 0x08A0 <= cp <= 0x08FF
            or 0xFB50 <= cp <= 0xFDFF or 0xFE70 <= cp <= 0xFEFF)


def urdu_script_share(text: str) -> float:
    letters = [ch for ch in text if ch.isalpha()]
    return sum(map(_is_arabic_script, letters)) / len(letters) if letters else 0.0


# --------------------------------------------------------------------------- #
# Models
# --------------------------------------------------------------------------- #

class SentenceEmbedding:
    """The question's e5 embedding as features, for a FeatureUnion. Holds no model:
    kb_embed serves it, so the pickled bundle stays small."""

    def __init__(self, weight: float = EMBED_WEIGHT):
        self.weight = weight

    def fit(self, texts, y=None):
        return self

    def transform(self, texts):
        from scipy.sparse import csr_matrix
        return csr_matrix(kb_embed.encoder().queries(list(texts)) * self.weight)

    def get_params(self, deep=True):
        return {"weight": self.weight}

    def set_params(self, **params):
        self.weight = params.get("weight", self.weight)
        return self


def intent_pipeline(with_embedding: bool = True):
    from sklearn.feature_extraction.text import TfidfVectorizer
    from sklearn.linear_model import LogisticRegression
    from sklearn.pipeline import FeatureUnion, Pipeline

    parts = [
        ("chars", TfidfVectorizer(analyzer="char_wb", ngram_range=(2, 5), sublinear_tf=True)),
        ("words", TfidfVectorizer(analyzer="word", ngram_range=(1, 2), sublinear_tf=True,
                                  token_pattern=r"(?u)\b\w+\b")),
    ]
    if with_embedding:
        parts.append(("meaning", SentenceEmbedding()))
    return Pipeline([
        ("features", FeatureUnion(parts)),
        ("model", LogisticRegression(C=10.0, max_iter=5000, class_weight="balanced")),
    ])


def latin_language_pipeline():
    from sklearn.feature_extraction.text import TfidfVectorizer
    from sklearn.linear_model import LogisticRegression
    from sklearn.pipeline import Pipeline

    return Pipeline([
        ("chars", TfidfVectorizer(analyzer="char_wb", ngram_range=(1, 4), sublinear_tf=True)),
        ("model", LogisticRegression(C=10.0, max_iter=5000, class_weight="balanced")),
    ])


def fit(rows: list[dict], with_embedding: bool = True) -> dict:
    """Both intent models (with and without the embedding) and the language model.

    Without the embedding model only the text-only intent model is trained.
    """
    import sklearn

    texts = [normalise(r["text"]) for r in rows]
    labels = [r["intent"] for r in rows]
    intent, embedding_model = None, None
    if with_embedding:
        try:
            embedding_model = kb_embed.encoder().name
            intent = intent_pipeline(with_embedding=True).fit(texts, labels)
        except kb_embed.EmbeddingsUnavailable as exc:
            embedding_model = None
            log.warning("intent model trained without the sentence embedding: %s", exc)
    latin = [(normalise(r["text"]), r["lang"]) for r in rows if r["lang"] != "ur"]
    return {"intent": intent, "embedding_model": embedding_model,
            "intent_text": intent_pipeline(with_embedding=False).fit(texts, labels),
            "language": latin_language_pipeline().fit([t for t, _ in latin], [lang for _, lang in latin]),
            "sklearn": sklearn.__version__, "rows": len(rows),
            "trained_at": datetime.now(timezone.utc).isoformat(timespec="seconds")}


def detect_language(bundle: dict, text: str) -> str:
    if urdu_script_share(text) >= URDU_SCRIPT_SHARE:
        return "ur"
    if not any(ch.isalpha() for ch in text):
        return "en"
    return str(bundle["language"].predict([normalise(text)])[0])


def _intent_model(bundle: dict):
    """The embedding-backed classifier when its model is loaded, else the text-only one."""
    if bundle.get("intent") is not None:
        try:
            if kb_embed.encoder().name == bundle.get("embedding_model"):
                return bundle["intent"], "text+embedding"
        except kb_embed.EmbeddingsUnavailable:
            pass
    return bundle["intent_text"], "text"


def classify_with(bundle: dict, text: str) -> dict:
    model, features = _intent_model(bundle)
    probs = model.predict_proba([normalise(text)])[0]
    ranked = sorted(zip(model.classes_, probs), key=lambda kv: -kv[1])
    best, confidence = ranked[0]
    return {"intent": str(best), "confidence": round(float(confidence), 4),
            "low_confidence": bool(confidence < LOW_CONFIDENCE),
            "lang": detect_language(bundle, text), "features": features,
            "alternatives": [{"intent": str(i), "confidence": round(float(p), 4)} for i, p in ranked[1:3]]}


# --------------------------------------------------------------------------- #
# The served model
# --------------------------------------------------------------------------- #

_lock = threading.Lock()
_bundle: dict | None = None


def bundle() -> dict:
    global _bundle
    if _bundle is not None:
        return _bundle
    with _lock:
        if _bundle is None:
            _bundle = _load_or_train()
    return _bundle


def _load_or_train() -> dict:
    import sklearn

    if ARTIFACT_PATH.exists():
        import joblib
        saved = joblib.load(ARTIFACT_PATH)
        if saved.get("sklearn") == sklearn.__version__:
            return saved
        log.info("intent model saved with scikit-learn %s, running %s: retraining from %s",
                 saved.get("sklearn"), sklearn.__version__, DATA_PATH.name)
    else:
        log.info("no %s: training the intent model from %s", ARTIFACT_PATH.name, DATA_PATH.name)
    return fit(read_rows())


def classify(text: str) -> dict:
    b = bundle()
    return {**classify_with(b, text), "crops": kb_crops.detect(text),
            "model": {"rows": b["rows"], "trained_at": b["trained_at"]}}
