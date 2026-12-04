"""Measure knowledge-base retrieval: full text vs vector vs hybrid, on labelled questions.

data/eval/questions.jsonl holds questions in English, Urdu and Roman Urdu, each with
the documents that answer it ("expected", a passage from any of them is a hit) and,
for off-topic questions, an empty list - those should find nothing at all.

Reported per mode, overall and per language, over the answerable questions:
  recall@5   share with a passage from an expected document in the top 5
  MRR@10     mean of 1 / rank of the first such passage (0 if none in the top 10)
  ms         mean search time
and, apart from them, the off-topic questions as a refusal test: "declined x/5" counts
those that returned no passage at all (the classifier is what turns most of them away;
full text matches some word of almost any question).

--sweep prints, for the vector ranking alone, recall@5 and rejection at a range of
similarity floors, which is how kb_embed.MIN_SIMILARITY was chosen.

--rewrites FILE also sends each question's English and Urdu rewrite (search's
`rewrites`), as the gateway does after its LLM rewrites the question.
data/eval/rewrites_oracle.jsonl holds hand-written rewrites: an upper bound on what the
LLM step can add, not a measurement of it.

--live-rewrites CACHE runs the service's real rewrite (the configured model) for each
question instead, and keeps its output in CACHE (JSONL) so a rerun never calls the model
twice; with a free tier of 50 calls a day it resumes where it stopped.

--live-rewrites-v2 CACHE does the same with rewrite v2 (answer.understand_or_raise:
English query, crop, topics) and searches as the service does with it
(answer.v2_search_args: the English query as a rewrite, the crop as a filter). The cache
holds the understanding without `hypothetical`, in its own file; a failed call - the
model unreachable, or JSON still unusable after the retry - is never cached, so the next
run asks again. A question with no understanding yet is searched as asked, and counted.

--twins on|off passes search(twins=...) explicitly (English twins, contracts section 7);
without it the ASSISTANT_USE_TWINS flag decides, and the report says which applied.
--decomposition on|off and --hyde on|off do the same for ASSISTANT_USE_DECOMPOSITION and
ASSISTANT_USE_HYDE (contracts section 12). With --live-rewrites-v2 each question is searched
with the section 12 arguments (v2_kwargs: answer.v2_search_kwargs once the service has it):
prefer_crops, topics, is_broad and, with --hyde on, the hypothetical passage - kept in its
own file beside the cache (CACHE stem + .hyde.jsonl), never in the cache. The cache keeps
the model that wrote each rewrite.

Broad questions ("broad": true in questions.jsonl) carry "topic_gold": topic -> passage ids.
Their topic coverage - the share of those topics with a gold passage in the first MAX_BROAD results -
is reported apart ("broad"). Without a v2 understanding, a broad question's label stands in
for the model's is_broad.

--as-served searches with the limit the service itself sends the model (answer.PASSAGES,
or answer.BROAD_PASSAGES for a broad question) instead of K_MRR, and measures coverage and
noise over everything returned: what the model would read. Without it, they are measured
over the first 5.

  gold_cov   share of a question's gold passages (--gold) the model reads: |gold & read| /
             min(|gold|, k). Read passages include the neighbours joined to a result
             (`expanded_ids`, ASSISTANT_USE_EXPAND). gold.json lists every passage that
             contains the answer, often several saying the same, so this is a proxy for
             completeness; graded answers (scripts/eval_answers.py) are the ground truth.
  noise      share of the passages read that are neither gold nor from an expected document

--rerank-sweep searches with the reranker and no cut, RERANK_POOL candidates deep, then
reports gold_cov and noise as if each RERANK_MIN_SCORE applied (kb_rerank.select, as the
service keeps them, up to its own limit). Pick the threshold where noise falls without
gold_cov falling, and set RERANK_MIN_SCORE to it.

--expand on|off and --rerank on|off override ASSISTANT_USE_EXPAND and ASSISTANT_USE_RERANK.

--only PREFIX... keeps the answerable questions whose id starts with one of the prefixes
(Gate 1: --only wheat rice agro-wheat agro-after-rice); off-topic questions always run.

--gold FILE adds the strict metric: FILE maps question id -> the passage ids that contain
the answer (not just any passage of the right document). Reported as strict@5 and
strict_mrr@10 next to the lenient numbers. gold.json holds ORIGINAL passage ids and a
search result always carries its original's id, so a strict hit is found the same way
whether the passage was reached through its Urdu text or through its English twin.

--compare OLD NEW reads two --out files and lists, per mode and question, what changed:
the strict and lenient rank and the top 5 ids. It needs no database.

    python scripts/eval_retrieval.py [--modes text vector hybrid] [--twins on|off]
        [--decomposition on|off] [--hyde on|off] [--expand on|off] [--rerank on|off]
        [--as-served] [--only P ...]
        [--rewrites FILE | --live-rewrites CACHE | --live-rewrites-v2 CACHE] [--gold FILE] [--out FILE]
    python scripts/eval_retrieval.py --compare OLD.json NEW.json
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import time
from dataclasses import replace
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from app.db import get_engine  # noqa: E402
from app.services import kb_embed, kb_search  # noqa: E402

QUESTIONS = ROOT / "data" / "eval" / "questions.jsonl"
K_RECALL, K_MRR = 5, 10
V2_FIELDS = ("en", "crop", "topics", "is_broad", "model")   # never `hypothetical`
BROAD_K = kb_search.MAX_BROAD   # a broad question's topic coverage: within the results it sends (10)


def read_questions(path: Path) -> list[dict]:
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


def select_questions(questions: list[dict], only: list[str] | None) -> list[dict]:
    """The answerable questions whose id starts with one of `only`, and every off-topic one."""
    if not only:
        return questions
    return [q for q in questions if not q["expected"] or any(q["id"].startswith(p) for p in only)]


def first_relevant(results: list[dict], expected: set[str]) -> int | None:
    for rank, r in enumerate(results, start=1):
        if r["citation"]["document"] in expected:
            return rank
    return None


def first_gold(results: list[dict], gold: set[str]) -> int | None:
    # Results carry the original passage's id even when its English twin matched (contracts
    # section 7), and gold.json lists original ids: one comparison covers both ways in.
    for rank, r in enumerate(results, start=1):
        if r["id"] in gold:
            return rank
    return None


def read_ids(result: dict) -> list[str]:
    """The passages a result puts in front of the model: its own and its joined neighbours'."""
    return [result["id"], *(result.get("expanded_ids") or [])]


def gold_coverage(results: list[dict], gold: set[str], k: int) -> float | None:
    """Share of the gold passages among what the first k results put in front of the model,
    out of at most k (k results cannot hold more than k gold passages of their own)."""
    if not gold:
        return None
    read = {i for r in results[:k] for i in read_ids(r)}
    return round(min(1.0, len(gold & read) / min(len(gold), k)), 3)


def noise(results: list[dict], gold: set[str], expected: set[str], k: int) -> float | None:
    """Share of the first k results that are neither gold nor from an expected document."""
    shown = results[:k]
    if not shown:
        return None
    off = [r for r in shown if r["id"] not in gold and r["citation"]["document"] not in expected]
    return round(len(off) / len(shown), 3)


def served_limit(question: dict, args: dict) -> int:
    """How many passages the service sends the model for this question."""
    from app.services import answer
    broad = args.get("is_broad", bool(question.get("broad")))
    return answer.BROAD_PASSAGES if broad else answer.PASSAGES


def live_rewrites(questions: list[dict], cache: Path) -> dict[str, list[str] | None]:
    """The real rewrite step for each question, cached in `cache` (one JSON line each)."""
    from app.services import answer, llm  # the model client is only needed here
    done = {r["id"]: r for r in read_questions(cache)} if cache.exists() else {}
    with cache.open("a", encoding="utf-8") as fh:
        for q in questions:
            if q["id"] in done:
                continue
            try:
                rw = answer.rewrite_or_raise(q["question"], [], None)
            except llm.LlmError as err:            # out of quota: stop, keep what we have
                print(f"rewrite stopped at {q['id']}: {err}", file=sys.stderr)
                break
            done[q["id"]] = {"id": q["id"], "rewrites": rw}
            fh.write(json.dumps(done[q["id"]], ensure_ascii=False) + "\n")
            fh.flush()
    missing = [q["id"] for q in questions if q["id"] not in done]
    if missing:
        print(f"{len(missing)} questions have no live rewrite yet (run again later)", file=sys.stderr)
    return {k: v["rewrites"] for k, v in done.items()}


def cacheable_v2(understood: dict) -> dict:
    """What the v2 cache keeps of an understanding (with the model that wrote it): never
    the hypothetical passage."""
    return {k: understood[k] for k in V2_FIELDS if k in understood}


def hypotheticals_file(cache: Path) -> Path:
    """Where --hyde on keeps the hypothetical passages: beside the cache, never in it."""
    return cache.with_name(cache.stem + ".hyde.jsonl")


def live_rewrites_v2(questions: list[dict], cache: Path, understand=None,
                     keep_hypothetical: bool = False) -> tuple[dict[str, dict], dict[str, str]]:
    """Rewrite v2 for each question, cached in `cache`: ({id: understanding}, {id: hypothetical}).

    A failed call (LlmError: stop here; None, unusable JSON: go on) is not written, so it is
    asked again. The hypothetical passages are kept only with keep_hypothetical (--hyde on),
    in their own file (hypotheticals_file); a question cached before without one is asked
    again for it."""
    from app.services import answer, llm
    understand = understand or answer.understand_or_raise
    done = {r["id"]: r["understood"] for r in read_questions(cache)} if cache.exists() else {}
    side = hypotheticals_file(cache)
    hyps = ({r["id"]: r["hypothetical"] for r in read_questions(side)}
            if keep_hypothetical and side.exists() else {})
    unusable = []
    with cache.open("a", encoding="utf-8") as fh, \
            (side.open("a", encoding="utf-8") if keep_hypothetical else _Null()) as hfh:
        for q in questions:
            if q["id"] in done and (not keep_hypothetical or q["id"] in hyps):
                continue
            try:
                understood = understand(q["question"], [], None)
            except llm.LlmError as err:
                print(f"rewrite v2 stopped at {q['id']}: {err}", file=sys.stderr)
                break
            if not understood:
                unusable.append(q["id"])
                continue
            if q["id"] not in done:
                done[q["id"]] = cacheable_v2(understood)
                fh.write(json.dumps({"id": q["id"], "understood": done[q["id"]]}, ensure_ascii=False) + "\n")
                fh.flush()
            if keep_hypothetical:
                hyps[q["id"]] = understood.get("hypothetical") or ""
                hfh.write(json.dumps({"id": q["id"], "hypothetical": hyps[q["id"]]}, ensure_ascii=False) + "\n")
                hfh.flush()
    if unusable:
        print(f"rewrite v2 gave no usable JSON for {', '.join(unusable)} (not cached)", file=sys.stderr)
    missing = [q["id"] for q in questions if q["id"] not in done]
    if missing:
        print(f"{len(missing)} questions have no v2 rewrite yet and are searched as asked "
              "(run again later)", file=sys.stderr)
    return done, hyps


class _Null:
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False

    def write(self, _):
        pass

    def flush(self):
        pass


def v2_kwargs(question: str, understood: dict, hypothetical: str = "") -> dict:
    """search()'s arguments for one understood question, as the service makes them
    (contracts section 12): answer.v2_search_kwargs when it exists, else the same built here -
    the English query as a rewrite; prefer_crops = the model's crop (with the crops sharing its
    guides) and the crops the question and the English query name; topics; is_broad;
    hypothetical."""
    from app.services import answer
    u = {**understood, "hypothetical": hypothetical or ""}
    if hasattr(answer, "v2_search_kwargs"):
        kwargs = dict(answer.v2_search_kwargs(u, question, None))
        # The service leaves out is_broad when false and passes the hypothetical only when
        # ASSISTANT_USE_HYDE is on in its own environment; the evaluation switches HyDE per
        # run (--hyde), and search() uses the passage only when HyDE is on, so pass it always.
        kwargs.setdefault("is_broad", bool(u.get("is_broad")))
        kwargs["hypothetical"] = u["hypothetical"] or None
    else:
        crop = u.get("crop")
        prefer = kb_search.preferred_crops([crop] if crop else [], [question, u["en"]])
        kwargs = {"prefer_crops": prefer, "topics": list(u.get("topics") or []),
                  "is_broad": bool(u.get("is_broad")), "hypothetical": u["hypothetical"] or None}
    kwargs.setdefault("rewrites", [u["en"]])
    return kwargs


def v2_arguments(understood: dict[str, dict], questions: list[dict],
                 hypotheticals: dict[str, str] | None = None) -> dict[str, dict]:
    """Per question id: search's keyword arguments from its v2 understanding."""
    text = {q["id"]: q["question"] for q in questions}
    return {qid: v2_kwargs(text[qid], u, (hypotheticals or {}).get(qid, ""))
            for qid, u in understood.items() if qid in text}


def topic_coverage(results: list[dict], topic_gold: dict[str, list[str]], k: int = BROAD_K) -> float:
    """Share of a broad question's topics with a gold passage among the first k results."""
    ids = {r["id"] for r in results[:k]}
    return round(sum(1 for gold in topic_gold.values() if ids & set(gold)) / len(topic_gold), 3)


def run(conn, questions: list[dict], mode: str, rewrites: dict[str, list[str]] | None = None,
        gold: dict[str, list[str]] | None = None, crops: dict[str, list[str] | None] | None = None,
        twins: bool | None = None, kwargs: dict[str, dict] | None = None,
        decomposition: bool | None = None, hyde: bool | None = None, *, as_served: bool = False,
        expand: bool | None = None, rerank: bool | None = None) -> dict:
    rows = []
    # Passed only when set, so the search's own flags decide otherwise.
    overrides = {k: v for k, v in (("expand", expand), ("rerank", rerank)) if v is not None}
    for q in questions:
        args = {"rewrites": (rewrites or {}).get(q["id"]), "crops": (crops or {}).get(q["id"]) or None}
        if kwargs is not None and q["id"] in kwargs:
            args.update(kwargs[q["id"]])
        elif q.get("broad"):
            args["is_broad"] = True          # no understanding: the question's label stands in for it
        limit = served_limit(q, args) if as_served else K_MRR
        started = time.perf_counter()
        try:
            body = kb_search.search(conn, q["question"], mode=mode, limit=limit,
                                    countries=q.get("countries", list(kb_search.DEFAULT_COUNTRIES)),
                                    twins=twins, decomposition=decomposition, hyde=hyde, **overrides, **args)
            results, used = body["results"], body["mode"]
        except kb_search.EmptyQuery:
            results, used = [], mode
        ms = (time.perf_counter() - started) * 1000
        rank = first_relevant(results, set(q["expected"]))
        row = {"id": q["id"], "lang": q["lang"], "answerable": bool(q["expected"]),
               "rank": rank, "found": len(results), "ms": ms, "mode_used": used,
               "top": [r["citation"]["document"] for r in results[:3]],
               "top_ids": [r["id"] for r in results[:5]]}
        if rewrites is not None or kwargs is not None:
            row["rewritten"] = q["id"] in (kwargs if kwargs is not None else rewrites)
        k = len(results) if as_served else K_RECALL
        q_gold = set((gold or {}).get(q["id"], []))
        if gold is not None and q["id"] in gold:
            row["strict_rank"] = first_gold(results, q_gold)
            row["gold_cov"] = gold_coverage(results, q_gold, k)
        if q["expected"]:
            row["noise"] = noise(results, q_gold, set(q["expected"]), k)
            row["read"] = sum(len(read_ids(r)) for r in results[:k])
        if q.get("topic_gold"):
            row["topic_coverage"] = topic_coverage(results, q["topic_gold"])
            row["topics_found"] = [r.get("topic") for r in results[:BROAD_K]]
        rows.append(row)
    return {"mode": mode, "rows": rows, "summary": summarise(rows), "refusal": refusal(rows),
            "coverage": coverage(rows)}


def coverage(rows: list[dict]) -> dict:
    """Broad questions: mean topic coverage, and each question's."""
    broad = [r for r in rows if "topic_coverage" in r]
    if not broad:
        return {"questions": 0}
    return {"questions": len(broad),
            "topic_coverage": round(sum(r["topic_coverage"] for r in broad) / len(broad), 3),
            "by_question": {r["id"]: r["topic_coverage"] for r in broad}}


def summarise(rows: list[dict]) -> dict:
    """recall@5, MRR@10 and the strict pair, overall and per language, over answerable questions."""
    def block(subset):
        out = {"questions": len(subset)}
        if subset:
            out["recall@5"] = round(sum(1 for r in subset if r["rank"] and r["rank"] <= K_RECALL)
                                    / len(subset), 3)
            out["mrr@10"] = round(sum(1 / r["rank"] for r in subset if r["rank"]) / len(subset), 3)
            graded = [r for r in subset if "strict_rank" in r]
            if graded:
                out["strict@5"] = round(sum(1 for r in graded if r["strict_rank"] and r["strict_rank"] <= K_RECALL)
                                        / len(graded), 3)
                out["strict_mrr@10"] = round(sum(1 / r["strict_rank"] for r in graded if r["strict_rank"])
                                             / len(graded), 3)
            for key in ("gold_cov", "noise"):
                vals = [r[key] for r in subset if r.get(key) is not None]
                if vals:
                    out[key] = round(sum(vals) / len(vals), 3)
            out["ms"] = round(sum(r["ms"] for r in subset) / len(subset), 1)
        return out
    answerable = [r for r in rows if r["answerable"]]
    langs = sorted({r["lang"] for r in answerable})
    return {"all": block(answerable), **{lang: block([r for r in answerable if r["lang"] == lang])
                                         for lang in langs}}


def refusal(rows: list[dict]) -> dict:
    """The off-topic questions: how many found nothing (declined), and which found something."""
    offtopic = [r for r in rows if not r["answerable"]]
    return {"declined": sum(1 for r in offtopic if r["found"] == 0), "questions": len(offtopic),
            "answered": [r["id"] for r in offtopic if r["found"]]}


def sweep(conn, questions: list[dict], floors: list[float], twins: bool | None = None) -> list[dict]:
    """Vector ranking with no floor, then recall@5 and rejection as if each floor applied."""
    enc = kb_embed.encoder()
    kb_embed.use_encoder(replace(enc, min_similarity=-1.0))
    try:
        scored = []
        for q in questions:
            body = kb_search.search(conn, q["question"], mode="vector", limit=K_RECALL,
                                    countries=q.get("countries", list(kb_search.DEFAULT_COUNTRIES)),
                                    twins=twins)
            scored.append((q, [(r["citation"]["document"], r["match"]["similarity"])
                               for r in body["results"]]))
    finally:
        kb_embed.use_encoder(enc)
    out = []
    for floor in floors:
        answerable = [(q, hits) for q, hits in scored if q["expected"]]
        offtopic = [(q, hits) for q, hits in scored if not q["expected"]]
        recall = sum(1 for q, hits in answerable
                     if any(doc in q["expected"] and sim >= floor for doc, sim in hits)) / len(answerable)
        rejected = (sum(1 for _, hits in offtopic if not any(sim >= floor for _, sim in hits)) / len(offtopic)
                    if offtopic else 0.0)
        out.append({"floor": floor, "recall@5": round(recall, 3), "rejected": round(rejected, 3)})
    return out


def rerank_sweep(conn, questions: list[dict], thresholds: list[float], gold: dict[str, list[str]] | None = None,
                 kwargs: dict[str, dict] | None = None, twins: bool | None = None) -> list[dict]:
    """Rerank with no cut, then gold_cov and noise of what would be kept at each threshold."""
    from app.services import kb_rerank
    pool, _, min_keep = kb_search.rerank_settings()
    saved = os.environ.pop("RERANK_MIN_SCORE", None)
    try:
        scored = []
        for q in (q for q in questions if q["expected"]):
            args = dict((kwargs or {}).get(q["id"], {}))
            args.pop("is_broad", None)                 # a broad question's sub-searches rerank alone
            try:
                body = kb_search.search(conn, q["question"], limit=pool, twins=twins, rerank=True, expand=False,
                                        countries=q.get("countries", list(kb_search.DEFAULT_COUNTRIES)), **args)
            except kb_search.EmptyQuery:
                continue
            scored.append((q, body["results"], served_limit(q, {})))
    finally:
        if saved is not None:
            os.environ["RERANK_MIN_SCORE"] = saved
    out = []
    for threshold in thresholds:
        covs, noises, kept_n = [], [], []
        for q, results, limit in scored:
            by_id = {r["id"]: r for r in results}
            pairs = [(r["id"], r["match"].get("rerank") or 0.0) for r in results]
            kept = [by_id[i] for i, _ in kb_rerank.select(pairs, threshold=threshold, min_keep=min_keep,
                                                         max_keep=limit)]
            q_gold = set((gold or {}).get(q["id"], []))
            if q_gold:
                covs.append(gold_coverage(kept, q_gold, len(kept) or 1) or 0.0)
            n = noise(kept, q_gold, set(q["expected"]), len(kept))
            if n is not None:
                noises.append(n)
            kept_n.append(len(kept))
        mean = lambda xs: round(sum(xs) / len(xs), 3) if xs else None  # noqa: E731
        out.append({"threshold": threshold, "gold_cov": mean(covs), "noise": mean(noises), "kept": mean(kept_n)})
    return out


def _at5(rank: int | None) -> bool:
    return bool(rank) and rank <= K_RECALL


def compare(old: dict, new: dict) -> list[str]:
    """Lines saying, per mode and question, what changed between two --out reports."""
    lines = []
    for mode in [m for m in new.get("modes", {}) if m in old.get("modes", {})]:
        before = {r["id"]: r for r in old["modes"][mode]["rows"]}
        changed = []
        for r in new["modes"][mode]["rows"]:
            o = before.get(r["id"])
            if o is None:
                changed.append(f"  {r['id']}: new question")
                continue
            notes = []
            for key, label in (("strict_rank", "strict"), ("rank", "doc")):
                if o.get(key) != r.get(key) and (key in o or key in r):
                    a, b = o.get(key), r.get(key)
                    verdict = ("gained @5" if _at5(b) and not _at5(a) else
                               "LOST @5" if _at5(a) and not _at5(b) else "moved")
                    notes.append(f"{label} {a or '-'} -> {b or '-'} ({verdict})")
            if o.get("gold_cov") != r.get("gold_cov") and "gold_cov" in r:
                notes.append(f"gold coverage {o.get('gold_cov', '-')} -> {r['gold_cov']}")
            if o.get("topic_coverage") != r.get("topic_coverage") and "topic_coverage" in r:
                notes.append(f"topic coverage {o.get('topic_coverage', '-')} -> {r['topic_coverage']}")
            if not r["answerable"] and bool(o["found"]) != bool(r["found"]):
                notes.append("now declined" if not r["found"] else "no longer declined")
            if o.get("top_ids") != r.get("top_ids"):
                gone = [i for i in o.get("top_ids", []) if i not in r.get("top_ids", [])]
                came = [i for i in r.get("top_ids", []) if i not in o.get("top_ids", [])]
                if gone or came:
                    notes.append(f"top5 -{gone} +{came}")
            if notes:
                changed.append(f"  {r['id']}: " + "; ".join(notes))
        gone_ids = sorted(set(before) - {r["id"] for r in new["modes"][mode]["rows"]})
        changed += [f"  {i}: not in the new run" for i in gone_ids]
        so, sn = old["modes"][mode].get("summary", {}).get("all", {}), new["modes"][mode]["summary"]["all"]
        head = "  ".join(f"{k} {so.get(k, '-')} -> {sn[k]}" for k in sn if k not in ("questions",))
        lines.append(f"== {mode}: {head}")
        lines += changed or ["  no question changed"]
    return lines


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--questions", type=Path, default=QUESTIONS)
    parser.add_argument("--modes", nargs="+", default=list(kb_search.MODES), choices=kb_search.MODES)
    parser.add_argument("--sweep", action="store_true", help="calibrate the vector similarity floor")
    parser.add_argument("--rerank-sweep", action="store_true", help="calibrate RERANK_MIN_SCORE")
    parser.add_argument("--out", type=Path, help="write the full results as JSON")
    parser.add_argument("--rewrites", type=Path, help="JSONL of {id, en, ur} rewrites to send too")
    parser.add_argument("--live-rewrites", type=Path, metavar="CACHE",
                        help="run the real rewrite model, caching its output in this JSONL file")
    parser.add_argument("--live-rewrites-v2", type=Path, metavar="CACHE",
                        help="run rewrite v2 (contracts section 5), caching it in this JSONL file")
    parser.add_argument("--twins", choices=("on", "off"),
                        help="search with or without English twins (default: ASSISTANT_USE_TWINS)")
    parser.add_argument("--decomposition", choices=("on", "off"),
                        help="broad questions topic by topic (default: ASSISTANT_USE_DECOMPOSITION)")
    parser.add_argument("--hyde", choices=("on", "off"),
                        help="add the v2 hypothetical passage as a meaning ranking (default: ASSISTANT_USE_HYDE)")
    parser.add_argument("--as-served", action="store_true",
                        help="search with the service's own limit and measure what the model reads")
    parser.add_argument("--expand", choices=("on", "off"),
                        help="join neighbouring passages (default: ASSISTANT_USE_EXPAND)")
    parser.add_argument("--rerank", choices=("on", "off"),
                        help="rerank with the cross-encoder (default: ASSISTANT_USE_RERANK)")
    parser.add_argument("--only", nargs="+", metavar="PREFIX",
                        help="only answerable questions whose id starts with one of these")
    parser.add_argument("--gold", type=Path, help="JSON {question id: [passage ids]} for the strict metric")
    parser.add_argument("--show-misses", action="store_true", help="list answerable questions missed at 5")
    parser.add_argument("--compare", nargs=2, type=Path, metavar=("OLD", "NEW"),
                        help="list what changed between two --out files, then stop")
    args = parser.parse_args(argv)
    if args.compare:
        old, new = (json.loads(p.read_text(encoding="utf-8")) for p in args.compare)
        print("\n".join(compare(old, new)))
        return 0
    if sum(bool(x) for x in (args.rewrites, args.live_rewrites, args.live_rewrites_v2)) > 1:
        parser.error("--rewrites, --live-rewrites and --live-rewrites-v2 are alternatives")

    questions = select_questions(read_questions(args.questions), args.only)
    twins = None if args.twins is None else args.twins == "on"
    decomposition = None if args.decomposition is None else args.decomposition == "on"
    hyde = None if args.hyde is None else args.hyde == "on"
    expand = None if args.expand is None else args.expand == "on"
    rerank = None if args.rerank is None else args.rerank == "on"
    hyde_on = kb_search.hyde_enabled() if hyde is None else hyde
    crops = kwargs = None
    rewrites = ({r["id"]: [r["en"], r["ur"]] for r in read_questions(args.rewrites)}
                if args.rewrites else None)
    if args.live_rewrites:
        rewrites = live_rewrites(questions, args.live_rewrites)
    if args.live_rewrites_v2:
        understood, hypotheticals = live_rewrites_v2(questions, args.live_rewrites_v2,
                                                     keep_hypothetical=hyde_on)
        kwargs = v2_arguments(understood, questions, hypotheticals)
    elif hyde_on:
        print("--hyde has no effect without --live-rewrites-v2: only rewrite v2 writes a hypothetical",
              file=sys.stderr)
    gold = json.loads(args.gold.read_text(encoding="utf-8")) if args.gold else None
    report: dict = {"questions": len(questions), "only": args.only,
                    "rewrites": str(args.rewrites or args.live_rewrites or args.live_rewrites_v2 or "") or None,
                    "rewrite_version": "v2" if args.live_rewrites_v2 else ("v1" if rewrites is not None else None),
                    "twins": kb_search.twins_enabled() if twins is None else twins,
                    "twins_from": "flag" if twins is None else "--twins",
                    "decomposition": kb_search.decomposition_enabled() if decomposition is None else decomposition,
                    "hyde": hyde_on, "as_served": args.as_served,
                    "expand": args.expand or "flag", "rerank": args.rerank or "flag",
                    "rewrite_models": sorted({u.get("model") or "?" for u in understood.values()})
                    if args.live_rewrites_v2 else None,
                    "gold": str(args.gold) if args.gold else None, "modes": {}}
    print(f"{len(questions)} questions; twins {'on' if report['twins'] else 'off'} ({report['twins_from']}); "
          f"decomposition {'on' if report['decomposition'] else 'off'}; hyde {'on' if hyde_on else 'off'}"
          + (f"; rewrites {report['rewrite_version']}" if report["rewrite_version"] else ""))
    with get_engine().connect() as conn:
        if args.sweep:
            floors = [round(0.70 + 0.01 * n, 2) for n in range(19)]
            report["sweep"] = sweep(conn, questions, floors, twins)
            print("floor  recall@5  rejected")
            for row in report["sweep"]:
                print(f"{row['floor']:.2f}   {row['recall@5']:.3f}     {row['rejected']:.3f}")
            print()
        if args.rerank_sweep:
            thresholds = [round(0.05 * n, 2) for n in range(1, 20)]
            report["rerank_sweep"] = rerank_sweep(conn, questions, thresholds, gold, kwargs, twins)
            print("threshold  gold_cov  noise  kept")
            for row in report["rerank_sweep"]:
                print(f"{row['threshold']:.2f}       {row['gold_cov']}     {row['noise']}  {row['kept']}")
            print()
        for mode in args.modes:
            result = run(conn, questions, mode, rewrites, gold, crops, twins, kwargs, decomposition, hyde,
                         as_served=args.as_served, expand=expand, rerank=rerank)
            report["modes"][mode] = result
            used = {r["mode_used"] for r in result["rows"]}
            print(f"== {mode}" + (f" (ran as {', '.join(sorted(used))})" if used != {mode} else ""))
            for lang, s in result["summary"].items():
                cells = "  ".join(f"{k} {v}" for k, v in s.items())
                print(f"  {lang:9} {cells}")
            ref = result["refusal"]
            if ref["questions"]:
                print(f"  refusal   declined {ref['declined']}/{ref['questions']}"
                      + (f" (found passages: {', '.join(ref['answered'])})" if ref["answered"] else ""))
            cov = result["coverage"]
            if cov["questions"]:
                print(f"  broad     topic coverage {cov['topic_coverage']} over {cov['questions']} questions: "
                      + ", ".join(f"{k} {v}" for k, v in cov["by_question"].items()))
            if args.show_misses:
                for r in result["rows"]:
                    if r["answerable"] and not (r["rank"] and r["rank"] <= K_RECALL):
                        print(f"    miss {r['id']}: top {r['top']}")
    if args.out:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
