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

Three modes. "text" is the full-text search above. "vector" compares the question's
multilingual embedding with every passage's (kb_embed), so an Urdu or Roman Urdu
question finds an English passage. "hybrid", the default, runs both and merges the two
rankings by Reciprocal Rank Fusion: each passage scores the sum of 1 / (60 + its rank)
in each list, so one found by both methods outranks one found by either alone, and no
score from one method has to be compared with a score from the other. If the model is
unavailable, vector and hybrid fall back to text, and the response's `mode` says so.

When the question names a crop (kb_crops) and no crop filter was given, hybrid fuses a
third ranking: the same meaning comparison within that crop's passages only. Most
Pakistani crop guidance here is in Urdu, so without it "When should wheat be sown?"
ranks English generic sources above the Urdu wheat plan that answers it. A boost, not a
filter: FAO principles and the pest table still come through.
"""
from __future__ import annotations

import re

from sqlalchemy import text
from sqlalchemy.engine import Connection

from app import tables as t
from app.services import kb_crops, kb_embed

MAX_TERMS = 16
MODES = ("text", "vector", "hybrid")
RRF_K = 60            # the constant from Cormack et al. (2009); damps the head of each list
CANDIDATES = 40       # how deep each ranking goes before fusion
PER_DOCUMENT = 2      # passages from one document before others get a turn (_diversify)
# The agro service's reference datasets copied into the corpus (pk-agro-*, zz-agro-*): a
# calendar, needs, zones and rotations for every crop. _diversify counts them as one
# document, or a crop question's slots fill with them before the crop's production plan.
REFERENCE_FAMILY = re.compile(r"^[a-z]{2}-agro-")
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


def search(conn: Connection, query: str, *, rewrites: list[str] | None = None,
           crops: list[str] | None = None, lang: str | None = None,
           doc_types: list[str] | None = None, countries: list[str] = DEFAULT_COUNTRIES,
           mode: str = "hybrid", limit: int = 6) -> dict:
    """Passages for the question. `rewrites` are other phrasings of it (the gateway's
    English and Urdu rewrite): each is searched like the question and every ranking fused."""
    if mode not in MODES:
        raise ValueError(f"mode must be one of {MODES}")
    queries = _unique([query, *(r.strip() for r in rewrites or [] if r.strip())])
    query_words = [query_terms(q) for q in queries]
    terms = _unique(w for ws in query_words for w in ws)[:MAX_TERMS]
    if not terms:
        raise EmptyQuery("the question has no searchable words")
    where, params = _filters(crops, lang, doc_types, list(countries))

    # Crops the question names, when the caller did not filter by crop: hybrid adds a
    # ranking of the question's meaning within those crops' passages only.
    named = [] if crops else _unique(c for q in queries for c in kb_crops.detect(q))
    used = mode
    vector: list[list[tuple[str, float]]] = []
    by_crop: list[list[tuple[str, float]]] = []
    if mode != "text":
        try:
            candidates = _candidate_ids(conn, where, params)
            in_crop = (_candidate_ids(conn, f"{where} AND c.crops && CAST(:named AS text[])",
                                      {**params, "named": named})
                       if named and mode == "hybrid" else [])
            for q in queries:
                vector.append(kb_embed.ranked(conn, q, candidates, CANDIDATES))
                if in_crop:
                    # No similarity floor: being about the crop asked is the relevance
                    # evidence, and an English question about an Urdu-only plan scores low.
                    by_crop.append(kb_embed.ranked(conn, q, in_crop, CANDIDATES, min_similarity=-1.0))
        except kb_embed.EmbeddingsUnavailable:
            used, vector, by_crop = "text", [], []
    textual = ([_text_ranked(conn, ws, where, params, CANDIDATES) for ws in query_words if ws]
               if used != "vector" else [])

    rankings = {"text": textual, "vector": vector, "hybrid": textual + vector + by_crop}[used]
    rankings = [r for r in rankings if r]
    if len(rankings) == 1:
        order = rankings[0]                       # one list: keep its own score
    else:
        order = _fuse(*([i for i, _ in r] for r in rankings))
    order = _diversify(conn, order, limit)
    text_rank = _best_ranks(textual)
    vector_rank = _best_ranks(vector)
    crop_rank = _best_ranks(by_crop)
    similarity: dict[str, float] = {}
    for ranking in vector:
        for i, sim in ranking:
            similarity[i] = max(sim, similarity.get(i, -1.0))
    rows = _rows(conn, [i for i, _ in order])

    results = []
    for chunk_id, score in order:
        r = rows[chunk_id]
        results.append({
            "id": r["id"], "score": round(float(score), 6), "lang": r["lang"],
            "crops": list(r["crops"]), "content": r["content"], "meta": r["meta"] or {},
            "citation": _citation(r),
            "match": {"text_rank": text_rank.get(chunk_id), "vector_rank": vector_rank.get(chunk_id),
                      "crop_rank": crop_rank.get(chunk_id),
                      "similarity": round(similarity[chunk_id], 4) if chunk_id in similarity else None},
        })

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
    return {"query": query, "rewrites": queries[1:], "terms": terms, "crops_named": named,
            "mode": used, "results": results, "warnings": warnings}


def _unique(items) -> list:
    out: list = []
    for x in items:
        if x not in out:
            out.append(x)
    return out


def _best_ranks(rankings: list[list[tuple[str, float]]]) -> dict[str, int]:
    """Each passage's best (lowest) place across several rankings."""
    best: dict[str, int] = {}
    for ranking in rankings:
        for n, (i, _) in enumerate(ranking, start=1):
            best[i] = min(n, best.get(i, n))
    return best


def _diversify(conn: Connection, order: list[tuple[str, float]], limit: int) -> list[tuple[str, float]]:
    """The first `limit`, taking at most PER_DOCUMENT from one document while others remain.

    One long source (the pest table has a row per crop and pest) would otherwise fill
    every slot; the answer is better grounded in several sources. Passages held back
    still fill the list if nothing else is left. The order within each pass is kept.
    """
    head = order[:limit * 4]
    if not head:
        return []
    doc_of = dict(conn.execute(text(f"SELECT id, document_slug FROM {t.kb_chunks.name} "
                                    "WHERE id = ANY(CAST(:ids AS text[]))"),
                               {"ids": [i for i, _ in head]}).all())
    taken, held, per_doc = [], [], {}
    for item in head:
        doc = doc_of.get(item[0])
        doc = "agro-reference" if doc and REFERENCE_FAMILY.match(doc) else doc
        if per_doc.get(doc, 0) < PER_DOCUMENT:
            per_doc[doc] = per_doc.get(doc, 0) + 1
            taken.append(item)
        else:
            held.append(item)
    return (taken + held)[:limit]


def _fuse(*rankings: list[str]) -> list[tuple[str, float]]:
    """Reciprocal Rank Fusion of several best-first id lists. Ties keep the id order stable."""
    scores: dict[str, float] = {}
    for ranking in rankings:
        for rank, chunk_id in enumerate(ranking, start=1):
            scores[chunk_id] = scores.get(chunk_id, 0.0) + 1.0 / (RRF_K + rank)
    return sorted(scores.items(), key=lambda kv: (-kv[1], kv[0]))


def _text_ranked(conn: Connection, terms: list[str], where: str, params: dict,
                 k: int) -> list[tuple[str, float]]:
    # Terms are letters and digits only (WORD), so joining them with | is valid
    # to_tsquery syntax; they still travel as a bound parameter.
    rows = conn.execute(text(f"""
        WITH q AS (SELECT to_tsquery('english', :expr) || to_tsquery('simple', :expr) AS query)
        SELECT c.id, ts_rank(c.tsv, q.query, 1) AS score
          FROM {t.kb_chunks.name} c
          JOIN {t.kb_documents.name} d ON d.slug = c.document_slug
          CROSS JOIN q
         WHERE c.tsv @@ q.query AND {where}
         ORDER BY score DESC, c.id
         LIMIT :k
    """), {**params, "expr": " | ".join(terms), "k": k}).all()
    return [(r[0], float(r[1])) for r in rows]


def _candidate_ids(conn: Connection, where: str, params: dict) -> list[str]:
    """Every passage the filters allow; the vector ranking is limited to these."""
    return list(conn.scalars(text(f"""
        SELECT c.id FROM {t.kb_chunks.name} c JOIN {t.kb_documents.name} d ON d.slug = c.document_slug
         WHERE {where}
    """), params))


def _rows(conn: Connection, ids: list[str]) -> dict[str, dict]:
    if not ids:
        return {}
    rows = conn.execute(text(f"""
        SELECT c.id, c.lang, c.crops, c.content, c.meta, c.page_start, c.page_end, c.section,
               d.slug, d.title, d.publisher, d.country, d.edition, d.doc_type
          FROM {t.kb_chunks.name} c JOIN {t.kb_documents.name} d ON d.slug = c.document_slug
         WHERE c.id = ANY(CAST(:ids AS text[]))
    """), {"ids": ids}).mappings().all()
    return {r["id"]: r for r in rows}


def _citation(r) -> dict:
    return {"document": r["slug"], "title": r["title"], "publisher": r["publisher"],
            "country": r["country"], "edition": r["edition"], "doc_type": r["doc_type"],
            "page_start": r["page_start"], "page_end": r["page_end"], "section": r["section"]}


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
    r = _rows(conn, [chunk_id]).get(chunk_id)
    if r is None:
        return None
    return {"id": r["id"], "lang": r["lang"], "crops": list(r["crops"]), "content": r["content"],
            "meta": r["meta"] or {}, "citation": _citation(r)}
