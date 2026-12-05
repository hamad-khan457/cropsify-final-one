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

English twins (ASSISTANT_USE_TWINS=1, docs/assistant-contracts.md section 7). A Urdu
passage may have an English translation stored as its own row, its twin; the two form a
twin group named by the original's id. With the flag on, every ranking counts a group
once, at its best place, and RRF runs over groups. The lists are: English full text and
the meaning comparison on the English phrasings (the gateway's English rewrite), Urdu full
text as a backup on the Urdu phrasings (the original question when it is Urdu) and on the
glossary's Urdu names for the topics and crop the question names (urdu_keywords), and the
crop-restricted meaning ranking as before.

Every passage is indexed by its index text (kb_embed.index_text): the document's title,
the crop names and the heading in front of the content, a Urdu passage through
normalize_urdu - and every question is normalised the same way (query_terms, kb_embed). The per-document cap depends on the source: up
to 4 passages from a Pakistani production plan or crop guide of the crop asked, 1 from a
foreign source, 2 from any other. A result is the original passage (its id, text and
citation) with its twin's English text beside it. With the flag off, twins are left out
of every list, so search behaves as it did before they existed.
"""
from __future__ import annotations

import os
import re
from dataclasses import dataclass
from typing import Iterable, Mapping, Sequence

from sqlalchemy import text
from sqlalchemy.engine import Connection

from app import tables as t
from app.services import kb_crops, kb_embed, kb_rerank, kb_topics
from app.text_tools import load_glossary, normalize_urdu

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
URDU_STOPWORDS = frozenset(normalize_urdu(
    "کا کی کے میں سے کو اور ہے ہیں پر یہ وہ کیا کر کرنے کریں کرے ایک بھی تو نہیں ہو جو کہ "
    "لیے لئے ساتھ کب کیسے کون کتنا کتنی کتنے چاہیے چاہئے ہوتا ہوتی ہوتے والا والی والے اس ان "
    "مجھے میرا میری میرے ہم آپ گا گی گے تھا تھی تھے").split())
# Urdu glossary words that match far more than they mean: جو is barley but also "which",
# پنجاب is in nearly every Punjab plan passage. Used as keywords only within a crop's passages.
AMBIGUOUS_URDU = frozenset({"جو", "پنجاب"})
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

# Twin-grouped ranking (ASSISTANT_USE_TWINS). Per-document caps replacing PER_DOCUMENT:
PLAN_CAP = 4          # a Pakistani production plan / crop guide of the crop asked
FOREIGN_CAP = 1       # a source from another country (not PK, not ZZ)
# Documents that are a crop's own Pakistani guidance, so a question about that crop may
# take PLAN_CAP passages from one of them.
PLAN_DOC_TYPES = frozenset({"production_plan", "production_technology", "crop_detail", "magazine"})
REFERENCE_KEY = "agro-reference"
TWINS_FLAG = "ASSISTANT_USE_TWINS"


def twins_enabled() -> bool:
    """The ASSISTANT_USE_TWINS flag, read on each call so an evaluation can switch it."""
    return os.getenv(TWINS_FLAG, "0").strip() == "1"


# Phase 2 (contracts section 12): decomposition of broad questions, HyDE.
DECOMPOSITION_FLAG = "ASSISTANT_USE_DECOMPOSITION"
HYDE_FLAG = "ASSISTANT_USE_HYDE"
FULL_GUIDE = ("varieties", "sowing_time", "seed_rate", "land_preparation", "fertilizer", "irrigation",
              "weeds", "pests", "diseases", "harvest")
MAX_BROAD = 10        # results of a decomposed broad question (TOPIC_QUOTA per topic)
SUB_LIMIT = 6         # how deep each topic's sub-search looks for its best passage
# A broad question's heavy topics - schedules that run over several passages - take two.
TOPIC_QUOTA = {"fertilizer": 2, "irrigation": 2, "pests": 2}

# Neighbour expansion (ASSISTANT_USE_EXPAND): a Pakistani plan's passage brings the passages
# just after and before it in the same section, so a schedule or table cut by the chunking
# reaches the model whole. Bounded so a prompt stays bounded.
EXPAND_FLAG = "ASSISTANT_USE_EXPAND"
EXPAND_PER_HIT = 1800    # characters a result may gain
EXPAND_TOTAL = 9000      # characters all results together may gain

# Reranking (ASSISTANT_USE_RERANK, kb_rerank): RERANK_POOL fused candidates are read with the
# question by the cross-encoder; those scoring RERANK_MIN_SCORE or more are kept (never fewer
# than RERANK_MIN_KEEP, never more than the limit). Settings are read on each search, so an
# evaluation can sweep them.
RERANK_FLAG = "ASSISTANT_USE_RERANK"
RERANK_TEXT_CHARS = 2000


def rerank_enabled() -> bool:
    return os.getenv(RERANK_FLAG, "0").strip() == "1"


def rerank_settings() -> tuple[int, float | None, int]:
    """(pool, threshold or None for no cut, minimum kept) from RERANK_POOL, RERANK_MIN_SCORE
    and RERANK_MIN_KEEP."""
    threshold = os.getenv("RERANK_MIN_SCORE", "").strip()
    return (int(os.getenv("RERANK_POOL", "20")), float(threshold) if threshold else None,
            int(os.getenv("RERANK_MIN_KEEP", "3")))


def decomposition_enabled() -> bool:
    return os.getenv(DECOMPOSITION_FLAG, "0").strip() == "1"


def hyde_enabled() -> bool:
    return os.getenv(HYDE_FLAG, "0").strip() == "1"


def expand_enabled() -> bool:
    return os.getenv(EXPAND_FLAG, "0").strip() == "1"


@dataclass(frozen=True)
class Boost:
    """The extra rankings of section 12: topic-tagged passages (of the crops in play), and
    the HyDE passage's meaning ranking. Empty fields add nothing."""
    topics: list[str]
    crops: list[str]
    hypothetical: str = ""


def preferred_crops(prefer: Sequence[str], queries: Sequence[str]) -> list[str]:
    """The crops the search leans towards, each with the crops that share its guides (rice).
    `queries[0]` is the farmer's own question: when it names a crop, those crops win over
    the model's crop and the rewrites' - the model has read کماد (sugarcane) as "maize"
    (Gate 2). Otherwise the model's crop together with the crops the rewrites name. It is a
    ranking boost, never a filter (search): "What crop should I sow after rice?" read as
    crop = wheat still finds rice's passages (Gate 1), and "a crop for saline soil where
    wheat fails" still finds barley's (Gate 2)."""
    out: list[str] = []
    in_question = kb_crops.detect(queries[0]) if queries else []
    chosen = in_question or [*prefer, *(c for q in queries[1:] for c in kb_crops.detect(q))]
    for crop in chosen:
        for c in (crop, *kb_crops.ALSO.get(crop, ())):
            if c not in out:
                out.append(c)
    return out


def boost_topics(topics: Sequence[str] | None) -> list[str]:
    """The topic ids worth a ranking: known ones (section 6), not "general"."""
    known = load_glossary().topics
    return _unique(t for t in topics or () if t in known and t != kb_topics.GENERAL)


def topic_query(topic: str, crops: Sequence[str]) -> str:
    """The English phrasing of one topic of a broad question: "wheat sowing time"."""
    glossary = load_glossary()
    children = {x for p in crops if p in kb_crops.ALSO for x in kb_crops.ALSO[p]}
    names = _unique(kb_crops.ALIASES[c][0] if c in kb_crops.ALIASES
                    else (glossary.crops.get(c, {}).get("en") or [c.replace("_", " ")])[0]
                    for c in crops if c not in children)
    topic_en = (glossary.topics.get(topic, {}).get("en") or [topic.replace("_", " ")])[0]
    return " ".join([*names, topic_en])


def merge_topic_results(per_topic: Sequence[tuple[str, dict]], max_results: int = MAX_BROAD) -> list[dict]:
    """A broad question's results: in the order of the topics, the best results of each
    topic's sub-search that are tagged with that topic and not already taken (TOPIC_QUOTA
    of them, else one), each with its `topic`; a topic with no such result is left out.
    Every topic gets its first passage before any takes a second, so a quota never crowds a
    later topic out. At most max_results."""
    taken: dict[str, list[dict]] = {}
    seen: set[str] = set()
    total = 0
    for round_ in (1, 2):
        for topic, sub in per_topic:
            if total >= max_results:
                break
            if round_ > TOPIC_QUOTA.get(topic, 1) or len(taken.get(topic, [])) >= round_:
                continue
            for r in sub.get("results") or []:
                if r["id"] not in seen and topic in (r.get("topics") or []):
                    taken.setdefault(topic, []).append({**r, "topic": topic})
                    seen.add(r["id"])
                    total += 1
                    break
    return [r for topic, _ in per_topic for r in taken.get(topic, [])]


def _boost_rankings(conn: Connection, queries: Sequence[str], where: str, params: dict, used: str,
                    boost: Boost | None) -> tuple[str, list[list[tuple[str, float]]]]:
    """The extra rankings for `boost`. The topic ranking is the question's meaning within
    the topic-tagged passages of the crops in play (in text mode, its words there); HyDE
    compares the hypothetical passage with every allowed passage, in memory."""
    if boost is None or not (boost.topics or boost.hypothetical):
        return used, []
    extra: list[list[tuple[str, float]]] = []
    tparams = {**params, "boost_topics": boost.topics, "boost_crops": boost.crops}
    twhere = f"{where} AND c.topics && CAST(:boost_topics AS text[])"
    if boost.crops:
        twhere += " AND c.crops && CAST(:boost_crops AS text[])"
    if used != "text":
        try:
            if boost.topics:
                tagged = _candidate_ids(conn, twhere, tparams)
                if tagged:
                    extra.append(kb_embed.ranked(conn, queries[0], tagged, CANDIDATES, min_similarity=-1.0))
            if boost.hypothetical:
                extra.append(kb_embed.ranked(conn, boost.hypothetical, _candidate_ids(conn, where, params),
                                             CANDIDATES))
            return used, extra
        except kb_embed.EmbeddingsUnavailable:
            used, extra = "text", []
    if boost.topics:
        words = _unique(w for q in queries for w in query_terms(q))[:MAX_TERMS]
        if words:
            extra.append(_text_ranked(conn, words, twhere, tparams, CANDIDATES))
    return used, extra


def _decomposed(conn: Connection, query: str, queries: list[str], terms: list[str],
                topics: Sequence[str] | None, *, crops, lang, doc_types, countries, mode, twins,
                prefer_crops, hypothetical, hyde, rerank: bool = False) -> dict:
    """A broad question as one sub-search per topic (B6): the given topics, else the
    full-guide order; each sub-search adds "<crop> <topic>" as a phrasing and boosts the
    topic's passages; merge_topic_results keeps the best of each."""
    order = boost_topics(topics) or list(FULL_GUIDE)
    in_play = list(crops or preferred_crops(prefer_crops or [], queries))
    per_topic = []
    for topic in order:
        sub = search(conn, query, rewrites=[*queries[1:], topic_query(topic, in_play)], crops=crops,
                     lang=lang, doc_types=doc_types, countries=countries, mode=mode, limit=SUB_LIMIT,
                     twins=twins, prefer_crops=prefer_crops, topics=[topic], is_broad=False,
                     hypothetical=hypothetical, hyde=hyde, expand=False,
                     # Ten sub-searches: each reranks only its own SUB_LIMIT candidates, to keep a
                     # broad question's CPU time bounded.
                     rerank=rerank, rerank_pool=SUB_LIMIT)
        per_topic.append((topic, sub))
    results = merge_topic_results(per_topic)
    warnings = _unique(w for _, sub in per_topic for w in sub["warnings"] if w != NO_MATCH_WARNING)
    if not results:
        warnings.insert(0, NO_MATCH_WARNING)
    first = per_topic[0][1] if per_topic else {}
    return {"query": query, "rewrites": queries[1:], "terms": terms,
            "crops_named": first.get("crops_named", []), "mode": first.get("mode", mode),
            "results": results, "warnings": warnings}


class EmptyQuery(ValueError):
    """The question has no searchable word left once filler words are dropped."""


def query_terms(query: str) -> list[str]:
    """The words searched for: normalised (normalize_urdu, as Urdu passages are indexed),
    filler words dropped, each once, at most MAX_TERMS."""
    seen: list[str] = []
    for word in WORD.findall(normalize_urdu(query).lower()):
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
           mode: str = "hybrid", limit: int = 6, twins: bool | None = None,
           prefer_crops: list[str] | None = None, topics: list[str] | None = None,
           is_broad: bool = False, hypothetical: str | None = None,
           decomposition: bool | None = None, hyde: bool | None = None,
           expand: bool | None = None, rerank: bool | None = None,
           rerank_pool: int | None = None) -> dict:
    """Passages for the question. `rewrites` are other phrasings of it (the gateway's
    English and Urdu rewrite): each is searched like the question and every ranking fused.
    `twins`, `decomposition` and `hyde` override their flags (None: the flag decides).

    Contracts section 12, all optional; without them the search is what it was:
    - `crops` stays a hard filter. `prefer_crops` is soft: the passages of those crops, of
      the crops the question itself names, and passages with no crop tag (preferred_crops).
    - `topics` adds a ranking of the passages tagged with them (not for a broad question).
    - `is_broad` with ASSISTANT_USE_DECOMPOSITION: one sub-search per topic, the best
      passage of each, in the full-guide order, at most MAX_BROAD, each with its `topic`.
    - `hypothetical` (HyDE) with ASSISTANT_USE_HYDE: one more meaning ranking, made from
      the model's hypothetical passage. It is compared in memory only: never in a query
      sent to the database, never in the response.
    - `expand` (ASSISTANT_USE_EXPAND): each Pakistani plan result is joined with its
      neighbouring passages of the same section (expand_neighbours); the broad question's
      results once, after merging.
    - `rerank` (ASSISTANT_USE_RERANK), twin-grouped search only: the fused candidates
      (`rerank_pool`, else RERANK_POOL) are scored by the cross-encoder (kb_rerank) and cut
      at RERANK_MIN_SCORE; each result's `match.rerank` holds its score."""
    if mode not in MODES:
        raise ValueError(f"mode must be one of {MODES}")
    queries = _unique([query, *(r.strip() for r in rewrites or [] if r.strip())])
    query_words = [query_terms(q) for q in queries]
    terms = _unique(w for ws in query_words for w in ws)[:MAX_TERMS]
    if not terms:
        raise EmptyQuery("the question has no searchable words")
    expand_on = expand_enabled() if expand is None else expand
    rerank_on = rerank_enabled() if rerank is None else rerank
    if is_broad and (decomposition_enabled() if decomposition is None else decomposition):
        return _expanded(conn, expand_on, _decomposed(conn, query, queries, terms, topics, crops=crops, lang=lang, doc_types=doc_types,
                           countries=countries, mode=mode, twins=twins, prefer_crops=prefer_crops,
                           hypothetical=hypothetical, hyde=hyde, rerank=rerank_on))
    where, params = _filters(crops, lang, doc_types, list(countries))

    # Crops the question names, when the caller did not filter by crop: hybrid adds a
    # ranking of the question's meaning within those crops' passages only.
    named = [] if crops else _unique(c for q in queries for c in kb_crops.detect(q))
    if prefer_crops is not None and not crops:
        # A boost (the crop-restricted ranking and Boost.crops below), not a filter: a filter
        # dropped the barley passage that answers "a crop for saline soil where wheat fails".
        named = preferred_crops(prefer_crops, queries)
    boost = Boost(topics=[] if is_broad else boost_topics(topics), crops=list(crops or named),
                  hypothetical=(hypothetical or "").strip()
                  if (hyde_enabled() if hyde is None else hyde) else "")
    if twins_enabled() if twins is None else twins:
        found = _grouped(conn, queries, where, params, named, list(crops or named), mode, limit, boost,
                         rerank=rerank_on, rerank_pool=rerank_pool)
        return _expanded(conn, expand_on, _response(conn, query, queries, terms, named, crops, countries, *found))
    # Without twins, search exactly as before they existed: translations are not searched.
    where += " AND NOT c.is_translation"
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
    used, extra = _boost_rankings(conn, queries, where, params, used, boost)
    rankings = [r for r in rankings + extra if r]
    if len(rankings) == 1:
        order = rankings[0]                       # one list: keep its own score
    else:
        order = _fuse(*([i for i, _ in r] for r in rankings))
    order = _diversify(conn, order, limit)
    rows = _rows(conn, [i for i, _ in order])
    hits = [(rows[i], score, None) for i, score in order]
    return _expanded(conn, expand_on, _response(conn, query, queries, terms, named, crops, countries, used, hits,
                                                _best_ranks(textual), _best_ranks(vector), _best_ranks(by_crop),
                                                _best_similarity(vector)))


def _expanded(conn: Connection, on: bool, body: dict) -> dict:
    if on and body.get("results"):
        body["results"] = expand_neighbours(conn, body["results"])
    return body


def expandable(result: dict) -> bool:
    """A Pakistani production plan or crop guide: its passages run on into each other."""
    c = result["citation"]
    return c["country"] == "PK" and c.get("doc_type") in PLAN_DOC_TYPES


def expand_neighbours(conn: Connection, results: list[dict], per_hit: int = EXPAND_PER_HIT,
                      total: int = EXPAND_TOTAL) -> list[dict]:
    """The results, each expandable one joined with the original passages right after and
    before it (seq + 1, then seq - 1) in the same document and section, in reading order.

    - A neighbour already among the results is not joined: it is read there.
    - A Urdu passage is joined only with neighbours that have an English twin when it has
      one, so its Urdu and English texts still say the same.
    - A result gains at most `per_hit` characters, all results together `total`.
    - `id`, the citation's document and section stay the selected passage's; its pages
      widen to cover the neighbours; `expanded_ids` lists them."""
    wanted = [r for r in results if expandable(r)]
    if not wanted:
        return results
    k = t.kb_chunks
    own = conn.execute(text(f"""
        SELECT id, document_slug, seq, section FROM {k.name} WHERE id = ANY(CAST(:ids AS text[]))
    """), {"ids": [r["id"] for r in wanted]}).mappings().all()
    place = {r["id"]: r for r in own}
    slugs, seqs = [], []
    for r in own:
        for seq in (r["seq"] + 1, r["seq"] - 1):
            slugs.append(r["document_slug"])
            seqs.append(seq)
    if not slugs:
        return results
    rows = conn.execute(text(f"""
        SELECT c.id, c.document_slug, c.seq, c.section, c.lang, c.content, c.page_start, c.page_end, tw.content AS twin
          FROM {k.name} c
          JOIN unnest(CAST(:slugs AS text[]), CAST(:seqs AS int[])) AS w(slug, seq)
            ON c.document_slug = w.slug AND c.seq = w.seq
          LEFT JOIN {k.name} tw ON tw.twin_group_id = c.id AND tw.is_translation
         WHERE NOT c.is_translation
    """), {"slugs": slugs, "seqs": seqs}).mappings().all()
    at = {(r["document_slug"], r["seq"]): r for r in rows}
    shown = {r["id"] for r in results}
    budget = total
    out = []
    for r in results:
        me = place.get(r["id"]) if expandable(r) else None
        if me is None:
            out.append(r)
            continue
        before, after, used = [], [], 0
        for seq, side in ((me["seq"] + 1, after), (me["seq"] - 1, before)):
            n = at.get((me["document_slug"], seq))
            if (n is None or n["id"] in shown or n["section"] != me["section"]
                    or (r.get("lang") == "ur" and r.get("english_text") and not n["twin"])):
                continue
            size = len(n["content"])
            if used + size > per_hit or size > budget:
                continue
            side.append(n)
            used += size
            budget -= size
            shown.add(n["id"])
        if not (before or after):
            out.append(r)
            continue
        out.append(_joined(r, before, after))
    return out


def _joined(r: dict, before: list, after: list) -> dict:
    """One result with its neighbours' text around its own, in each language it has."""
    def join(own: str | None, key: str) -> str | None:
        if own is None:
            return None
        return "\n".join([*(n[key] for n in before), own, *(n[key] for n in after)])

    english_key = "content" if r.get("lang") == "en" else "twin"
    pages = [p for n in (*before, *after) for p in (n["page_start"], n["page_end"]) if p is not None]
    citation = dict(r["citation"])
    if pages:
        own_pages = [p for p in (citation.get("page_start"), citation.get("page_end")) if p is not None]
        citation["page_start"], citation["page_end"] = min(pages + own_pages), max(pages + own_pages)
    return {**r, "content": join(r["content"], "content"), "own_content": r["content"],
            "urdu_text": join(r.get("urdu_text"), "content"),
            "english_text": join(r.get("english_text"), english_key),
            "citation": citation, "page": citation.get("page_start"),
            "expanded_ids": [n["id"] for n in (*before, *after)]}


def _response(conn: Connection, query: str, queries: list[str], terms: list[str], named: list[str],
              crops: list[str] | None, countries, used: str, hits: list[tuple],
              text_rank: dict[str, int], vector_rank: dict[str, int], crop_rank: dict[str, int],
              similarity: dict[str, float], rerank: Mapping[str, float] | None = None) -> dict:
    """The search response: `hits` are (passage row, score, twin row or None), best first;
    the rank and similarity maps are keyed by the passage's id."""
    results = []
    for r, score, twin in hits:
        i = r["id"]
        results.append({
            **_passage(r, twin), "score": round(float(score), 6),
            "match": {"text_rank": text_rank.get(i), "vector_rank": vector_rank.get(i),
                      "crop_rank": crop_rank.get(i),
                      "similarity": round(similarity[i], 4) if i in similarity else None,
                      **({"rerank": round(rerank[i], 4) if i in rerank else None} if rerank is not None else {})},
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


def _passage(r, twin=None) -> dict:
    """A passage as search and /kb/chunks return it. The contract-section-7 fields: the twin
    group, the source and its page, its authority, topics, and the text in each language
    (the original's own, and its twin's English when it has one)."""
    topics = _unique([*(r["topics"] or []), *((twin["topics"] or []) if twin is not None else [])])
    english = r["content"] if r["lang"] == "en" else (twin["content"] if twin is not None else None)
    return {"id": r["id"], "lang": r["lang"], "crops": list(r["crops"]), "content": r["content"],
            "meta": r["meta"] or {}, "citation": _citation(r),
            "twin_group_id": r["twin_group_id"] or r["id"], "doc_id": r["slug"], "page": r["page_start"],
            "authority": authority(r["country"]), "topics": topics,
            "urdu_text": r["content"] if r["lang"] == "ur" else None, "english_text": english}


# --------------------------------------------------------------------------- #
# Twin-grouped ranking (ASSISTANT_USE_TWINS)
# --------------------------------------------------------------------------- #

@dataclass(frozen=True)
class SourceDoc:
    """What the per-document cap needs to know about a passage's document."""
    slug: str
    country: str
    doc_type: str
    crops: tuple[str, ...] = ()


def is_urdu_script(s: str) -> bool:
    """Written in Urdu (Arabic) script, as the corpus build decides a passage's language.
    Roman Urdu is Latin script and counts as not Urdu here."""
    letters = [ch for ch in s if ch.isalpha()]
    return bool(letters) and sum("\u0600" <= ch <= "\u06ff" for ch in letters) / len(letters) > 0.3


def urdu_keywords(crops: Sequence[str], topics: Sequence[str]) -> list[str]:
    """Urdu keywords for the backup full-text search over Urdu passages, from the glossary
    (contracts sections 2 and 5: code, never the model): the Urdu names of the topics found
    in the question, then of its crops. None without a topic - a crop name alone ranks every
    passage of the crop alike. An ambiguous word (AMBIGUOUS_URDU) only with a crop, since
    the keyword search is then kept to that crop's passages."""
    glossary = load_glossary()
    topics = [t for t in topics if t in glossary.topics and t != kb_topics.GENERAL]
    if not topics:
        return []
    forms = [*(f for t in topics for f in glossary.topics[t].get("ur", ())),
             *(f for c in crops for f in glossary.crops.get(c, {}).get("ur", ()))]
    out: list[str] = []
    for form in forms:
        form = " ".join(kb_topics.words_of(form))
        if form and form not in out and (crops or form not in AMBIGUOUS_URDU):
            out.append(form)
    return out


def keyword_query(keywords: Sequence[str]) -> list[str]:
    """Keywords as to_tsquery terms: a word as itself, a phrase as its words in a row
    ("وقت <-> کاشت"), so "سفارش کردہ اقسام" does not match every "سفارش" in the corpus.
    Letters and digits only (WORD), so the terms are valid tsquery syntax."""
    terms: list[str] = []
    for keyword in keywords:
        words = WORD.findall(normalize_urdu(keyword).lower())
        term = " <-> ".join(words)
        if term and term not in terms:
            terms.append(term)
    return terms[:MAX_TERMS]


def authority(country: str) -> str:
    """'PK', 'ZZ' (international) or 'foreign' (any other country)."""
    return country if country in ("PK", INTERNATIONAL) else "foreign"


def group_scored(ranking: Sequence[tuple[str, float]], group_of: Mapping[str, str]) -> list[tuple[str, float]]:
    """A best-first ranking of passages as a ranking of twin groups: each group once, at the
    place (and with the score) of its best passage. A passage with no group is its own."""
    seen: set[str] = set()
    out: list[tuple[str, float]] = []
    for chunk_id, score in ranking:
        group = group_of.get(chunk_id, chunk_id)
        if group not in seen:
            seen.add(group)
            out.append((group, score))
    return out


def fuse_groups(rankings: Iterable[Sequence[tuple[str, float]]],
                group_of: Mapping[str, str]) -> list[tuple[str, float]]:
    """RRF (k = RRF_K) over twin groups. A single ranking keeps its own scores."""
    grouped = [g for g in (group_scored(r, group_of) for r in rankings) if g]
    if len(grouped) == 1:
        return grouped[0]
    return _fuse(*([group for group, _ in g] for g in grouped))


def document_cap(doc: SourceDoc | None, asked_crops: Iterable[str]) -> tuple[str | None, int]:
    """The key passages of this document are counted under, and how many may be taken.

    The agro reference datasets (REFERENCE_FAMILY) count as one document of PER_DOCUMENT.
    A Pakistani production plan or crop guide about a crop asked: PLAN_CAP. A foreign
    source: FOREIGN_CAP. Anything else: PER_DOCUMENT.
    """
    if doc is None:
        return None, PER_DOCUMENT
    if REFERENCE_FAMILY.match(doc.slug):
        return REFERENCE_KEY, PER_DOCUMENT
    if authority(doc.country) == "foreign":
        return doc.slug, FOREIGN_CAP
    if doc.country == "PK" and doc.doc_type in PLAN_DOC_TYPES and set(doc.crops) & set(asked_crops):
        return doc.slug, PLAN_CAP
    return doc.slug, PER_DOCUMENT


def cap_per_document(order: Sequence[tuple[str, float]], docs: Mapping[str, SourceDoc],
                     asked_crops: Iterable[str], limit: int) -> list[tuple[str, float]]:
    """The first `limit` groups, at most each document's cap from one document while others
    remain; groups held back still fill the list if nothing else is left (as _diversify)."""
    asked = list(asked_crops)
    taken, held, per_doc = [], [], {}
    for item in order[:limit * 4]:
        key, cap = document_cap(docs.get(item[0]), asked)
        if per_doc.get(key, 0) < cap:
            per_doc[key] = per_doc.get(key, 0) + 1
            taken.append(item)
        else:
            held.append(item)
    return (taken + held)[:limit]


def _best_similarity(rankings: Sequence[Sequence[tuple[str, float]]]) -> dict[str, float]:
    best: dict[str, float] = {}
    for ranking in rankings:
        for i, sim in ranking:
            best[i] = max(sim, best.get(i, -1.0))
    return best


def _grouped(conn: Connection, queries: list[str], where: str, params: dict, named: list[str],
             asked: list[str], mode: str, limit: int, boost: "Boost | None" = None, *,
             rerank: bool = False, rerank_pool: int | None = None) -> tuple:
    """Search with twin groups. Returns what _response takes after `countries`."""
    english = [q for q in queries if not is_urdu_script(q)]
    urdu = [q for q in queries if is_urdu_script(q)]
    used = mode
    vector: list[list[tuple[str, float]]] = []
    by_crop: list[list[tuple[str, float]]] = []
    if mode != "text":
        try:
            candidates = _candidate_ids(conn, where, params)
            in_crop = (_candidate_ids(conn, f"{where} AND c.crops && CAST(:named AS text[])",
                                      {**params, "named": named})
                       if named and mode == "hybrid" else [])
            # Meaning on the English phrasings: an English twin is nearer an English question
            # than its Urdu original is. Without one (a Urdu question, no rewrite), the question.
            for q in english or queries:
                vector.append(kb_embed.ranked(conn, q, candidates, CANDIDATES))
            for q in queries if in_crop else []:
                by_crop.append(kb_embed.ranked(conn, q, in_crop, CANDIDATES, min_similarity=-1.0))
        except kb_embed.EmbeddingsUnavailable:
            used, vector, by_crop = "text", [], []
    textual: list[list[tuple[str, float]]] = []
    if used != "vector":
        en_where, ur_where = f"{where} AND c.lang = 'en'", f"{where} AND c.lang = 'ur'"
        textual += [_text_ranked(conn, ws, en_where, params, CANDIDATES)
                    for ws in (query_terms(q) for q in english) if ws]
        textual += [_text_ranked(conn, ws, ur_where, params, CANDIDATES)
                    for ws in (query_terms(q) for q in urdu) if ws]
        # The glossary's Urdu for the topics and crops the question names, within the crop's
        # passages when it names one: this reaches the Urdu plans from an English question.
        topics = _unique(t for q in queries for t in kb_topics.topics_in(q))
        backup = keyword_query(urdu_keywords(asked, topics))
        if backup:
            kw_where = f"{ur_where} AND c.crops && CAST(:asked AS text[])" if asked else ur_where
            textual.append(_text_ranked(conn, backup, kw_where, {**params, "asked": asked}, CANDIDATES))

    rankings = {"text": textual, "vector": vector, "hybrid": textual + vector + by_crop}[used]
    used, extra = _boost_rankings(conn, english or queries, where, params, used, boost)
    rankings = [r for r in rankings + extra if r]
    group_of, docs = _group_info(conn, {i for r in rankings for i, _ in r})
    fused = fuse_groups(rankings, group_of)
    scores: dict[str, float] | None = None
    if rerank:
        pool, threshold, min_keep = rerank_settings()
        pool = max(limit, rerank_pool or pool)
        order = cap_per_document(fused, docs, asked, pool)
        originals, twins = _group_rows(conn, [g for g, _ in order])
        order = [(g, s) for g, s in order if g in originals]
        try:
            order, scores = _reranked(rerank_query(queries), order, originals, twins,
                                      threshold=threshold, min_keep=min_keep)
        except kb_rerank.RerankUnavailable:
            scores = None
        order = cap_per_document(order, docs, asked, limit)
    else:
        order = cap_per_document(fused, docs, asked, limit)
        originals, twins = _group_rows(conn, [g for g, _ in order])
    hits = [(originals[g], score, twins.get(g)) for g, score in order if g in originals]

    def ranks(lists):
        return _best_ranks([group_scored(r, group_of) for r in lists])

    return (used, hits, ranks(textual), ranks(vector), ranks(by_crop),
            _best_similarity([group_scored(r, group_of) for r in vector]), scores)


def rerank_query(queries: Sequence[str]) -> str:
    """The phrasing the cross-encoder scores passages against: the first English rewrite.
    `queries` starts with the farmer's own words, which may be Roman Urdu ("gandum ki kasht
    kab karein") or a follow-up that only the rewrite resolves; the reranker gave answerable
    Roman Urdu questions 0.0001 when it read those. Without a rewrite, the question itself."""
    english = [q for q in queries[1:] if not is_urdu_script(q)]
    return english[0] if english else queries[0]


def rerank_text(original: Mapping, twin: Mapping | None) -> str:
    """What the cross-encoder reads of a twin group: the document title, the heading of an
    English passage, and the English text (the twin's when the original is Urdu)."""
    heading = original["section"] if original["lang"] == "en" and original["section"] else None
    body = twin["content"] if twin is not None else original["content"]
    head = " | ".join(x for x in (original["title"], heading) if x)
    return f"{head}\n{body}"[:RERANK_TEXT_CHARS]


def _reranked(query: str, order: list[tuple[str, float]], originals: Mapping, twins: Mapping, *,
              threshold: float | None, min_keep: int) -> tuple[list[tuple[str, float]], dict[str, float]]:
    """The fused candidates in the cross-encoder's order, cut at the threshold (kb_rerank.select),
    each still with its fused score; and every candidate's rerank score."""
    groups = [g for g, _ in order]
    scored = list(zip(groups, kb_rerank.reranker().score(query, [rerank_text(originals[g], twins.get(g))
                                                                  for g in groups])))
    fused = dict(order)
    kept = kb_rerank.select(scored, threshold=threshold, min_keep=min_keep, max_keep=len(scored))
    return [(g, fused[g]) for g, _ in kept], dict(scored)


def _group_info(conn: Connection, ids: set[str]) -> tuple[dict[str, str], dict[str, SourceDoc]]:
    """Passage id -> twin group, and twin group -> its document."""
    if not ids:
        return {}, {}
    rows = conn.execute(text(f"""
        SELECT c.id, coalesce(c.twin_group_id, c.id) AS grp, d.slug, d.country, d.doc_type, d.crops
          FROM {t.kb_chunks.name} c JOIN {t.kb_documents.name} d ON d.slug = c.document_slug
         WHERE c.id = ANY(CAST(:ids AS text[]))
    """), {"ids": sorted(ids)}).mappings().all()
    group_of = {r["id"]: r["grp"] for r in rows}
    docs = {r["grp"]: SourceDoc(r["slug"], r["country"], r["doc_type"], tuple(r["crops"] or ()))
            for r in rows}
    return group_of, docs


def _group_rows(conn: Connection, groups: list[str]) -> tuple[dict[str, dict], dict[str, dict]]:
    """The original passage and the twin (if any) of each group."""
    if not groups:
        return {}, {}
    rows = conn.execute(text(f"""
        SELECT {_ROW_COLUMNS}
          FROM {t.kb_chunks.name} c JOIN {t.kb_documents.name} d ON d.slug = c.document_slug
         WHERE c.twin_group_id = ANY(CAST(:ids AS text[])) OR c.id = ANY(CAST(:ids AS text[]))
    """), {"ids": groups}).mappings().all()
    originals = {r["id"]: r for r in rows if not r["is_translation"]}
    twins = {r["twin_group_id"]: r for r in rows if r["is_translation"]}
    return originals, twins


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
    # Terms are letters and digits only (WORD), or such words joined by <-> (keyword_query),
    # so joining them with | is valid to_tsquery syntax; they still travel as a bound parameter.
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


_ROW_COLUMNS = ("c.id, c.lang, c.crops, c.content, c.meta, c.page_start, c.page_end, c.section, "
                "c.twin_group_id, c.is_translation, c.topics, "
                "d.slug, d.title, d.publisher, d.country, d.edition, d.doc_type")


def _rows(conn: Connection, ids: list[str]) -> dict[str, dict]:
    if not ids:
        return {}
    rows = conn.execute(text(f"""
        SELECT {_ROW_COLUMNS}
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
        SELECT d.*, (SELECT count(*) FROM {c.name} c
                      WHERE c.document_slug = d.slug AND NOT c.is_translation) AS chunks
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
    return _passage(r)
