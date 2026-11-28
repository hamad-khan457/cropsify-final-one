"""Full-text search over the assistant's knowledge base (kb_documents, kb_chunks).

A question is not a keyword list, so its words are OR-ed, not AND-ed: "what is the best
sowing time for wheat" must still find a passage that says "Wheat ... sown in November".
Ranking (ts_rank, normalised by passage length) puts the passages holding more of the
words, and holding them in the heading, first.

Each word is searched two ways: English-stemmed, which matches English passages
("aphids" finds "aphid"), and as written, which matches Urdu passages - PostgreSQL has
no Urdu stemmer, so their tsvectors are built with the 'simple' configuration.

The response says what it cannot cover. Sources whose pages could not be read (scans
and glyph-coded Urdu with no transcript yet) are named when they are about the crops in
question - the crops filter, or else the crops the results are about - so an answer can
say "the Punjab wheat plan is not searchable yet" instead of answering as though the
knowledge base were complete.
"""
from __future__ import annotations

import re

from sqlalchemy import text
from sqlalchemy.engine import Connection

from app import tables as t

MAX_TERMS = 16
WORD = re.compile(r"[^\W_]+", re.UNICODE)
# Filler words of a question. The 'english' config drops English ones from the search
# itself; they are listed here so `terms` reports what was actually looked for.
ENGLISH_STOPWORDS = frozenset(
    "a an the of in on at to for from by with and or is are was were be been do does did how "
    "what which when where who why can could should would will my our your i we you it this "
    "that these those much many per about".split())
URDU_STOPWORDS = frozenset(
    "کا کی کے میں سے کو اور ہے ہیں پر یہ وہ کیا کر کرنے کریں کرے ایک بھی تو نہیں ہو جو کہ "
    "لیے لئے ساتھ کب کیسے کون کتنا کتنی کتنے چاہیے چاہئے ہوتا ہوتی ہوتے والا والی والے اس ان "
    "مجھے میرا میری میرے ہم آپ گا گی گے تھا تھی تھے".split())
# "ZZ" (an ISO 3166 user-assigned code) marks international guides - FAO, WHO - written for no
# one country: searched by default, but not as authoritative as a Punjab production plan.
INTERNATIONAL = "ZZ"
DEFAULT_COUNTRIES = ("PK", INTERNATIONAL)
FOREIGN_WARNING = ("Results from {countries} are foreign guidance: varieties and pesticides it names "
                   "may not be approved or available in Pakistan. Prefer the Pakistani results.")
INTERNATIONAL_NOTE = ("Some results are international guides (FAO, WHO): use them for general principles. "
                      "Varieties, sowing dates and fertilizer or pesticide rates should come from the "
                      "Pakistani results; where none is given, say so.")
NO_MATCH_WARNING = ("No passage in the knowledge base matched. Say that the knowledge base does not "
                    "cover this rather than answering from general knowledge.")
NOT_SEARCHABLE_WARNING = ("Not searchable yet (scanned or glyph-coded pages without a transcript), "
                          "so these sources could not inform this answer: {titles}.")


class EmptyQuery(ValueError):
    """The question has no searchable word left once filler words are dropped."""


def query_terms(query: str) -> list[str]:
    seen: list[str] = []
    for word in WORD.findall(query.lower()):
        if word in URDU_STOPWORDS or word in ENGLISH_STOPWORDS or (word.isascii() and len(word) < 2):
            continue
        if word not in seen:
            seen.append(word)
    return seen[:MAX_TERMS]


def _filters(crops, lang, doc_types, countries) -> tuple[str, dict]:
    clauses = ["d.country = ANY(CAST(:countries AS text[]))"]
    params: dict = {"countries": countries}
    if crops:
        clauses.append("c.crops && CAST(:crops AS text[])")
        params["crops"] = crops
    if lang:
        clauses.append("c.lang = :lang")
        params["lang"] = lang
    if doc_types:
        clauses.append("d.doc_type = ANY(CAST(:doc_types AS text[]))")
        params["doc_types"] = doc_types
    return " AND ".join(clauses), params


def search(conn: Connection, query: str, *, crops: list[str] | None = None,
           lang: str | None = None, doc_types: list[str] | None = None,
           countries: list[str] = DEFAULT_COUNTRIES, limit: int = 6) -> dict:
    terms = query_terms(query)
    if not terms:
        raise EmptyQuery("the question has no searchable words")
    where, params = _filters(crops, lang, doc_types, list(countries))
    # Terms are letters and digits only (WORD), so joining them with | is valid
    # to_tsquery syntax; they still travel as a bound parameter.
    params.update(expr=" | ".join(terms), limit=limit)
    rows = conn.execute(text(f"""
        WITH q AS (SELECT to_tsquery('english', :expr) || to_tsquery('simple', :expr) AS query)
        SELECT c.id, c.lang, c.crops, c.content, c.meta, c.page_start, c.page_end, c.section,
               d.slug, d.title, d.publisher, d.country, d.edition, d.doc_type,
               ts_rank(c.tsv, q.query, 1) AS score
          FROM {t.kb_chunks.name} c
          JOIN {t.kb_documents.name} d ON d.slug = c.document_slug
          CROSS JOIN q
         WHERE c.tsv @@ q.query AND {where}
         ORDER BY score DESC, c.id
         LIMIT :limit
    """), params).mappings().all()

    results = [{
        "id": r["id"], "score": round(float(r["score"]), 6), "lang": r["lang"],
        "crops": list(r["crops"]), "content": r["content"], "meta": r["meta"] or {},
        "citation": {"document": r["slug"], "title": r["title"], "publisher": r["publisher"],
                     "country": r["country"], "edition": r["edition"], "doc_type": r["doc_type"],
                     "page_start": r["page_start"], "page_end": r["page_end"],
                     "section": r["section"]},
    } for r in rows]

    warnings = []
    if not results:
        warnings.append(NO_MATCH_WARNING)
    found = {r["citation"]["country"] for r in results}
    foreign = sorted(found - {"PK", INTERNATIONAL})
    if foreign:
        warnings.append(FOREIGN_WARNING.format(countries=", ".join(foreign)))
    if INTERNATIONAL in found:
        warnings.append(INTERNATIONAL_NOTE)
    topic = crops or sorted({c for r in results for c in r["crops"]})
    unread = _unreadable_sources(conn, topic, list(countries)) if topic else []
    if unread:
        shown = unread[:5] + ([f"and {len(unread) - 5} more"] if len(unread) > 5 else [])
        warnings.append(NOT_SEARCHABLE_WARNING.format(titles="; ".join(shown)))
    return {"query": query, "terms": terms, "results": results, "warnings": warnings}


def _unreadable_sources(conn: Connection, crops: list[str], countries: list[str]) -> list[str]:
    """Titles of sources on these crops that have unread pages (not ones excluded on purpose)."""
    d = t.kb_documents
    rows = conn.execute(text(f"""
        SELECT title, coalesce(pages_total, 0) - coalesce(pages_indexed, 0) AS missing
          FROM {d.name}
         WHERE skip_reason IS NULL
           AND (pages_missing ? 'image' OR pages_missing ? 'garbled')
           AND country = ANY(CAST(:countries AS text[]))
           AND crops && CAST(:crops AS text[])
         ORDER BY title
    """), {"countries": countries, "crops": crops}).all()
    return [f"{title} ({missing} pages)" for title, missing in rows]


def documents(conn: Connection) -> dict:
    d, c = t.kb_documents, t.kb_chunks
    rows = conn.execute(text(f"""
        SELECT d.*, (SELECT count(*) FROM {c.name} c WHERE c.document_slug = d.slug) AS chunks
          FROM {d.name} d
         ORDER BY d.country, d.language, d.slug
    """)).mappings().all()
    docs = [{**{k: v for k, v in r.items() if k not in ("sha256", "loaded_at")},
             "crops": list(r["crops"]), "pages_missing": r["pages_missing"] or {}} for r in rows]
    return {"documents": docs,
            "pages_total": sum(x["pages_total"] or 0 for x in docs),
            "pages_indexed": sum(x["pages_indexed"] or 0 for x in docs),
            "chunks": sum(x["chunks"] for x in docs)}


def chunk(conn: Connection, chunk_id: str) -> dict | None:
    r = conn.execute(text(f"""
        SELECT c.id, c.lang, c.crops, c.content, c.meta, c.page_start, c.page_end, c.section,
               d.slug, d.title, d.publisher, d.country, d.edition, d.doc_type
          FROM {t.kb_chunks.name} c JOIN {t.kb_documents.name} d ON d.slug = c.document_slug
         WHERE c.id = :id
    """), {"id": chunk_id}).mappings().first()
    if r is None:
        return None
    return {"id": r["id"], "lang": r["lang"], "crops": list(r["crops"]), "content": r["content"],
            "meta": r["meta"] or {},
            "citation": {"document": r["slug"], "title": r["title"], "publisher": r["publisher"],
                         "country": r["country"], "edition": r["edition"], "doc_type": r["doc_type"],
                         "page_start": r["page_start"], "page_end": r["page_end"],
                         "section": r["section"]}}
