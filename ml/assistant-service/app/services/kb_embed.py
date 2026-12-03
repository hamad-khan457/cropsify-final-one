"""Meaning-based search over the knowledge base: one multilingual embedding per passage.

Full-text search matches words, so "gandum ko pani kab dena" (Roman Urdu) or an Urdu
question cannot find the English FAO irrigation guide. A multilingual embedding model
puts Urdu, Roman Urdu and English text about the same thing near each other, so the
question is compared with every passage by cosine similarity.

The model, intfloat/multilingual-e5-small (384 dimensions, CPU), expects "query: " in
front of a question and "passage: " in front of a passage. Vectors are unit length, so
cosine similarity is a dot product. scripts/load_knowledge_base.py stores each passage's
vector in kb_chunks.embedding together with the model's name; this module holds them
all in memory as one matrix (a few thousand x 384 floats, a few MB) and reloads it when
the stored set changes. No pgvector: brute force is instant at this size.

A passage is embedded as its index text (index_text: document title, crop names and
heading in front of the content, Urdu normalised), and a question normalised the same way.

The model is optional at run time. If sentence-transformers or the model files are
missing, `EmbeddingsUnavailable` is raised and search falls back to full text, saying so
in its response. Tests install a small deterministic encoder with `use_encoder`.
"""
from __future__ import annotations

import hashlib
import json
import logging
import threading
import time
from dataclasses import dataclass
from functools import lru_cache
from typing import Callable, Sequence

import numpy as np
from sqlalchemy import text
from sqlalchemy.engine import Connection

from app import config
from app import tables as t
from app.crops import CROPS_PATH
from app.text_tools import normalize_urdu

log = logging.getLogger(__name__)

QUERY_PREFIX = "query: "
PASSAGE_PREFIX = "passage: "
# Calibrated with scripts/eval_retrieval.py --sweep on data/eval/questions.jsonl: e5
# similarities sit in a narrow band (off-topic questions still reach 0.77-0.84 on some
# passage), recall@5 is flat up to 0.81 and falls after, so 0.80 keeps a margin.
# Off-topic questions are mostly caught by the intent classifier, not by this floor.
MIN_SIMILARITY = {"intfloat/multilingual-e5-small": 0.80}
DEFAULT_MIN_SIMILARITY = 0.5
RETRY_AFTER_FAILURE_SECONDS = 300


class EmbeddingsUnavailable(RuntimeError):
    """The model cannot be loaded, or no passage has a vector from it yet."""


@dataclass(frozen=True)
class Encoder:
    name: str
    encode: Callable[[list[str]], np.ndarray]   # texts (already prefixed) -> unit vectors, float32
    min_similarity: float

    def queries(self, texts: Sequence[str]) -> np.ndarray:
        return self.encode([QUERY_PREFIX + s for s in texts])

    def passages(self, texts: Sequence[str]) -> np.ndarray:
        return self.encode([PASSAGE_PREFIX + s for s in texts])


_lock = threading.Lock()
_encoder: Encoder | None = None
_failed_at: float | None = None
_failure: str = ""


def _min_similarity(name: str) -> float:
    if config.KB_VECTOR_MIN_SIMILARITY:
        return float(config.KB_VECTOR_MIN_SIMILARITY)
    return MIN_SIMILARITY.get(name, DEFAULT_MIN_SIMILARITY)


def _load_model(name: str) -> Encoder:
    from sentence_transformers import SentenceTransformer  # heavy (torch): imported on first use

    model = SentenceTransformer(name, device="cpu")

    def encode(texts: list[str]) -> np.ndarray:
        return model.encode(texts, batch_size=32, normalize_embeddings=True,
                            convert_to_numpy=True, show_progress_bar=False).astype(np.float32)

    return Encoder(name=name, encode=encode, min_similarity=_min_similarity(name))


def encoder() -> Encoder:
    """The configured model, loaded once. A failed load is not retried for five minutes."""
    global _encoder, _failed_at, _failure
    if _encoder is not None:
        return _encoder
    with _lock:
        if _encoder is not None:
            return _encoder
        if _failed_at is not None and time.monotonic() - _failed_at < RETRY_AFTER_FAILURE_SECONDS:
            raise EmbeddingsUnavailable(_failure)
        try:
            started = time.monotonic()
            _encoder = _load_model(config.KB_EMBED_MODEL)
            log.info("embedding model %s loaded in %.1fs", config.KB_EMBED_MODEL,
                     time.monotonic() - started)
        except Exception as exc:  # ImportError, missing files, no network: all mean "text only"
            _failed_at, _failure = time.monotonic(), f"{config.KB_EMBED_MODEL}: {exc}"
            log.warning("embedding model unavailable, search is full-text only: %s", _failure)
            raise EmbeddingsUnavailable(_failure) from exc
        return _encoder


def status() -> dict:
    """For /health: whether meaning-based search is ready, without loading the model."""
    if _encoder is not None:
        return {"model": _encoder.name, "state": "loaded"}
    if _failed_at is not None:
        return {"model": config.KB_EMBED_MODEL, "state": "unavailable"}
    return {"model": config.KB_EMBED_MODEL, "state": "not loaded"}


def use_encoder(enc: Encoder | None) -> None:
    """Replace the model (tests), or with None forget it so the next call loads the configured one."""
    global _encoder, _failed_at, _index
    with _lock:
        _encoder, _failed_at, _index = enc, None, None


# --------------------------------------------------------------------------- #
# The indexed text of a passage (docs/assistant-contracts.md section 4)
# --------------------------------------------------------------------------- #

@lru_cache(maxsize=1)
def _crops() -> dict[str, dict]:
    return {c["id"]: c for c in json.loads(CROPS_PATH.read_text(encoding="utf-8"))["crops"]}


def index_heading(lang: str, section: str | None) -> str | None:
    """The section heading as full text indexes it (weighted above the rest)."""
    return normalize_urdu(section) if section and lang == "ur" else section


def index_text(doc: dict, row: dict) -> str:
    """What a passage is searched by, in full text and in the embedding:
    "<document title> | <crop names> | <section heading>", then the content.

    A passage often leaves out what its document is about ("sow from 1 to 20 November");
    the header says it. Title and crop names are in the passage's language (the Urdu title
    and names for a Urdu passage, from data/crops.json); a Urdu passage goes through
    normalize_urdu, as every question does. `content` itself is stored, read by the model
    and cited unchanged."""
    urdu = row["lang"] == "ur"
    crops = _crops()
    names = ", ".join(crops[c]["name_ur" if urdu else "name_en"] for c in row.get("crops") or () if c in crops)
    title = (doc.get("title_ur") if urdu else None) or doc["title"]
    header = " | ".join(part for part in (title, names, row.get("section")) if part)
    indexed = f"{header}\n{row['content']}"
    return normalize_urdu(indexed) if urdu else indexed


def index_hash(indexed: str) -> str:
    """Names the exact text a vector is made from. The loader takes a shipped vector only
    where this matches, so one made from other text (an older header, a renamed document, a
    retagged crop, plain content before headers) is never used for this passage."""
    return hashlib.sha256(indexed.encode("utf-8")).hexdigest()[:16]


# --------------------------------------------------------------------------- #
# The in-memory matrix
# --------------------------------------------------------------------------- #

@dataclass(frozen=True)
class _Index:
    model: str
    fingerprint: tuple
    ids: list[str]
    position: dict[str, int]
    matrix: np.ndarray            # len(ids) x dim, unit rows


_index: _Index | None = None


def _fingerprint(conn: Connection, model: str) -> tuple:
    # A reloaded document gets a new loaded_at; a backfill or model change changes the count.
    row = conn.execute(text(f"""
        SELECT count(*), max(d.loaded_at)
          FROM {t.kb_chunks.name} c JOIN {t.kb_documents.name} d ON d.slug = c.document_slug
         WHERE c.embedding_model = :model
    """), {"model": model}).one()
    return int(row[0]), row[1]


def index(conn: Connection, enc: Encoder) -> _Index:
    global _index
    fp = _fingerprint(conn, enc.name)
    current = _index
    if current is not None and current.model == enc.name and current.fingerprint == fp:
        return current
    if fp[0] == 0:
        raise EmbeddingsUnavailable(f"no passage has a {enc.name} embedding yet; "
                                    "run scripts/load_knowledge_base.py")
    rows = conn.execute(text(f"""
        SELECT id, embedding FROM {t.kb_chunks.name} WHERE embedding_model = :model ORDER BY id
    """), {"model": enc.name}).all()
    ids = [r[0] for r in rows]
    matrix = np.asarray([r[1] for r in rows], dtype=np.float32)
    built = _Index(model=enc.name, fingerprint=fp, ids=ids,
                   position={i: n for n, i in enumerate(ids)}, matrix=matrix)
    with _lock:
        _index = built
    return built


def ranked(conn: Connection, query: str, candidate_ids: Sequence[str], k: int,
           min_similarity: float | None = None) -> list[tuple[str, float]]:
    """The k candidates most similar to the question, best first, at or above the floor
    (the model's own unless one is given)."""
    enc = encoder()
    floor = enc.min_similarity if min_similarity is None else min_similarity
    idx = index(conn, enc)
    rows = [idx.position[i] for i in candidate_ids if i in idx.position]
    if not rows:
        return []
    q = enc.queries([normalize_urdu(query)])[0]     # Urdu passages are embedded normalised
    scores = idx.matrix[rows] @ q
    order = np.argsort(-scores, kind="stable")[:k]
    return [(idx.ids[rows[n]], float(scores[n])) for n in order if scores[n] >= floor]
