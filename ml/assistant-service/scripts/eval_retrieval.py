"""Measure knowledge-base retrieval: full text vs vector vs hybrid, on labelled questions.

data/eval/questions.jsonl holds questions in English, Urdu and Roman Urdu, each with
the documents that answer it ("expected", a passage from any of them is a hit) and,
for off-topic questions, an empty list - those should find nothing at all.

Reported per mode, overall and per language:
  recall@5   share of answerable questions with a passage from an expected document in the top 5
  MRR@10     mean of 1 / rank of the first such passage (0 if none in the top 10)
  rejected   share of off-topic questions that returned no passage
  ms         mean search time

--sweep prints, for the vector ranking alone, recall@5 and rejection at a range of
similarity floors, which is how kb_embed.MIN_SIMILARITY was chosen.

--rewrites FILE also sends each question's English and Urdu rewrite (search's
`rewrites`), as the gateway does after its LLM rewrites the question.
data/eval/rewrites_oracle.jsonl holds hand-written rewrites: an upper bound on what the
LLM step can add, not a measurement of it.

--live-rewrites CACHE runs the service's real rewrite (the configured model) for each
question instead, and keeps its output in CACHE (JSONL) so a rerun never calls the model
twice; with a free tier of 50 calls a day it resumes where it stopped.

--gold FILE adds the strict metric: FILE maps question id -> the passage ids that contain
the answer (not just any passage of the right document). Reported as strict@5 and
strict_mrr@10 next to the lenient numbers.

    python scripts/eval_retrieval.py [--modes text vector hybrid] [--sweep] [--rewrites FILE] [--out FILE]
"""
from __future__ import annotations

import argparse
import json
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


def read_questions(path: Path) -> list[dict]:
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


def first_relevant(results: list[dict], expected: set[str]) -> int | None:
    for rank, r in enumerate(results, start=1):
        if r["citation"]["document"] in expected:
            return rank
    return None


def first_gold(results: list[dict], gold: set[str]) -> int | None:
    for rank, r in enumerate(results, start=1):
        if r["id"] in gold:
            return rank
    return None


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


def run(conn, questions: list[dict], mode: str, rewrites: dict[str, list[str]] | None = None,
        gold: dict[str, list[str]] | None = None) -> dict:
    rows = []
    for q in questions:
        started = time.perf_counter()
        try:
            body = kb_search.search(conn, q["question"], mode=mode, limit=K_MRR,
                                    rewrites=(rewrites or {}).get(q["id"]),
                                    countries=q.get("countries", list(kb_search.DEFAULT_COUNTRIES)))
            results, used = body["results"], body["mode"]
        except kb_search.EmptyQuery:
            results, used = [], mode
        ms = (time.perf_counter() - started) * 1000
        rank = first_relevant(results, set(q["expected"]))
        row = {"id": q["id"], "lang": q["lang"], "answerable": bool(q["expected"]),
               "rank": rank, "found": len(results), "ms": ms, "mode_used": used,
               "top": [r["citation"]["document"] for r in results[:3]],
               "top_ids": [r["id"] for r in results[:5]]}
        if gold is not None and q["id"] in gold:
            row["strict_rank"] = first_gold(results, set(gold[q["id"]]))
        rows.append(row)
    return {"mode": mode, "rows": rows, "summary": summarise(rows)}


def summarise(rows: list[dict]) -> dict:
    def block(subset):
        answerable = [r for r in subset if r["answerable"]]
        offtopic = [r for r in subset if not r["answerable"]]
        out = {"questions": len(subset)}
        if answerable:
            out["recall@5"] = round(sum(1 for r in answerable if r["rank"] and r["rank"] <= K_RECALL)
                                    / len(answerable), 3)
            out["mrr@10"] = round(sum(1 / r["rank"] for r in answerable if r["rank"]) / len(answerable), 3)
            graded = [r for r in answerable if "strict_rank" in r]
            if graded:
                out["strict@5"] = round(sum(1 for r in graded if r["strict_rank"] and r["strict_rank"] <= K_RECALL)
                                        / len(graded), 3)
                out["strict_mrr@10"] = round(sum(1 / r["strict_rank"] for r in graded if r["strict_rank"])
                                             / len(graded), 3)
        if offtopic:
            out["rejected"] = round(sum(1 for r in offtopic if r["found"] == 0) / len(offtopic), 3)
        out["ms"] = round(sum(r["ms"] for r in subset) / len(subset), 1)
        return out
    langs = sorted({r["lang"] for r in rows})
    return {"all": block(rows), **{lang: block([r for r in rows if r["lang"] == lang]) for lang in langs}}


def sweep(conn, questions: list[dict], floors: list[float]) -> list[dict]:
    """Vector ranking with no floor, then recall@5 and rejection as if each floor applied."""
    enc = kb_embed.encoder()
    kb_embed.use_encoder(replace(enc, min_similarity=-1.0))
    try:
        scored = []
        for q in questions:
            body = kb_search.search(conn, q["question"], mode="vector", limit=K_RECALL,
                                    countries=q.get("countries", list(kb_search.DEFAULT_COUNTRIES)))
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
        rejected = sum(1 for _, hits in offtopic if not any(sim >= floor for _, sim in hits)) / len(offtopic)
        out.append({"floor": floor, "recall@5": round(recall, 3), "rejected": round(rejected, 3)})
    return out


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--questions", type=Path, default=QUESTIONS)
    parser.add_argument("--modes", nargs="+", default=list(kb_search.MODES), choices=kb_search.MODES)
    parser.add_argument("--sweep", action="store_true", help="calibrate the vector similarity floor")
    parser.add_argument("--out", type=Path, help="write the full results as JSON")
    parser.add_argument("--rewrites", type=Path, help="JSONL of {id, en, ur} rewrites to send too")
    parser.add_argument("--live-rewrites", type=Path, metavar="CACHE",
                        help="run the real rewrite model, caching its output in this JSONL file")
    parser.add_argument("--gold", type=Path, help="JSON {question id: [passage ids]} for the strict metric")
    parser.add_argument("--show-misses", action="store_true", help="list answerable questions missed at 5")
    args = parser.parse_args(argv)
    if args.rewrites and args.live_rewrites:
        parser.error("--rewrites and --live-rewrites are alternatives")

    questions = read_questions(args.questions)
    rewrites = ({r["id"]: [r["en"], r["ur"]] for r in read_questions(args.rewrites)}
                if args.rewrites else None)
    if args.live_rewrites:
        rewrites = live_rewrites(questions, args.live_rewrites)
    gold = json.loads(args.gold.read_text(encoding="utf-8")) if args.gold else None
    report: dict = {"questions": len(questions),
                    "rewrites": str(args.rewrites or args.live_rewrites or "") or None,
                    "gold": str(args.gold) if args.gold else None, "modes": {}}
    with get_engine().connect() as conn:
        if args.sweep:
            floors = [round(0.70 + 0.01 * n, 2) for n in range(19)]
            report["sweep"] = sweep(conn, questions, floors)
            print("floor  recall@5  rejected")
            for row in report["sweep"]:
                print(f"{row['floor']:.2f}   {row['recall@5']:.3f}     {row['rejected']:.3f}")
            print()
        for mode in args.modes:
            result = run(conn, questions, mode, rewrites, gold)
            report["modes"][mode] = result
            used = {r["mode_used"] for r in result["rows"]}
            print(f"== {mode}" + (f" (ran as {', '.join(sorted(used))})" if used != {mode} else ""))
            for lang, s in result["summary"].items():
                cells = "  ".join(f"{k} {v}" for k, v in s.items())
                print(f"  {lang:9} {cells}")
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
