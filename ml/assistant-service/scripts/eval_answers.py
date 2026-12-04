"""Answer evaluation: run fixed questions through the whole knowledge pipeline, for grading.

Retrieval metrics (scripts/eval_retrieval.py) say whether the right passages were found; only
the answers say whether the farmer was helped. This runs each question of
data/eval/answer_questions.jsonl (the 32 Gate 2 questions of docs/answer-samples.md and two
follow-ups with an earlier answer in the history) through answer.KnowledgeTurn exactly as
POST /answer/knowledge does - rewrite, search, prompt, model, number check, safety line - and
writes every answer with its passages, citations, warnings, model and time.

It calls the configured language models: run it by hand, never in tests. Records are kept in
artifacts/eval/answers_<label>.jsonl and a run resumes where it stopped: a question already
answered with the same flags and model chain is skipped. An answer made from extracts because
every model failed is not kept, so the next run asks again; two such failures in a row stop
the run (the quota is probably gone).

    python scripts/eval_answers.py --label baseline
    ASSISTANT_PROMPT_V2=1 ASSISTANT_USE_EXPAND=1 python scripts/eval_answers.py --label v2
    python scripts/eval_answers.py --compare baseline v2      # writes answers_baseline_vs_v2.md

The comparison puts the two answers to each question side by side with empty grading lines
(correct / complete / conditions / organised), for grading by hand against the passages.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

QUESTIONS = ROOT / "data" / "eval" / "answer_questions.jsonl"
OUT_DIR = ROOT / "artifacts" / "eval"
# The settings that change an answer. A record made under other values is answered again.
FLAGS = ("ASSISTANT_REWRITE_V2", "ASSISTANT_USE_TWINS", "ASSISTANT_USE_DECOMPOSITION", "ASSISTANT_USE_HYDE",
         "ASSISTANT_NUMBER_CHECK", "ASSISTANT_PROMPT_V2", "ASSISTANT_ROMAN_FROM_URDU", "ASSISTANT_USE_EXPAND",
         "ASSISTANT_USE_RERANK", "RERANK_MIN_SCORE")
CHAINS = ("ASSISTANT_REWRITE_CHAIN", "ASSISTANT_ANSWER_CHAIN", "ASSISTANT_MODEL")
GRADES = ("correct", "complete", "conditions", "organised")
MAX_FAILURES_IN_A_ROW = 2


def read_jsonl(path: Path) -> list[dict]:
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


def settings(env=os.environ) -> dict:
    """The flags and model chains in effect (chains name provider:model, never a key)."""
    return {name: env.get(name, "") for name in (*FLAGS, *CHAINS)}


def cache_key(question: dict, env=os.environ) -> str:
    """One question under one set of settings: the question itself, its flags and chains."""
    blob = json.dumps({"q": question, "settings": settings(env)}, sort_keys=True, ensure_ascii=False)
    return hashlib.sha256(blob.encode("utf-8")).hexdigest()[:16]


def answer_one(question: dict) -> dict:
    """Run one question through KnowledgeTurn, as the answer endpoint does."""
    from app.models_answer import KnowledgeRequest
    from app.services import answer

    req = KnowledgeRequest(question=question["question"], lang=question["lang"],
                           history=question.get("history", []), crop_hint=question.get("crop_hint"),
                           scan=question.get("scan"))
    started = time.perf_counter()
    turn = answer.KnowledgeTurn(req)
    turn.prepare()
    "".join(turn.tokens())
    result = turn.result or {}
    return {
        "content": result.get("content", ""), "citations": result.get("citations", []),
        "warnings": result.get("warnings", []), "model": result.get("model"),
        "rewrites": result.get("rewrites", []), "understanding": turn.understanding,
        "finish_reason": turn.finish_reason,
        "passages": [{"n": n, "id": h["id"], "document": h["citation"]["document"],
                      "country": h["citation"]["country"], "expanded_ids": h.get("expanded_ids") or [],
                      "rerank": (h.get("match") or {}).get("rerank")}
                     for n, h in enumerate(turn.hits, start=1)],
        "seconds": round(time.perf_counter() - started, 1),
    }


def run(questions: list[dict], out: Path, *, answer=answer_one, env=os.environ, pause: float = 0.0,
        sleep=time.sleep) -> tuple[int, int]:
    """Answer every question not yet answered under these settings; returns (answered, skipped).
    `pause` seconds between questions keeps a run under a per-minute token limit (Groq's free
    tier: 8,000 tokens a minute, and one answer with its rewrite takes 3,000-5,000)."""
    done = {r["key"] for r in read_jsonl(out)}
    answered = skipped = failures = 0
    out.parent.mkdir(parents=True, exist_ok=True)
    with out.open("a", encoding="utf-8") as fh:
        for q in questions:
            key = cache_key(q, env)
            if key in done:
                skipped += 1
                continue
            if pause and (answered or failures):
                sleep(pause)
            record = {"id": q["id"], "key": key, "lang": q["lang"], "question": q["question"],
                      "settings": settings(env), **answer(q)}
            if record["model"] is None:          # every model failed: extracts, not an answer
                failures += 1
                print(f"{q['id']}: no model answered", file=sys.stderr)
                if failures >= MAX_FAILURES_IN_A_ROW:
                    print("stopping: models keep failing (quota?); run again later", file=sys.stderr)
                    break
                continue
            failures = 0
            fh.write(json.dumps(record, ensure_ascii=False) + "\n")
            fh.flush()
            answered += 1
            cut = " · CUT OFF (token limit)" if record.get("finish_reason") == "length" else ""
            print(f"{q['id']}: {record['model']} · {record['seconds']} s · {len(record['citations'])} cited{cut}")
    return answered, skipped


def latest(records: list[dict]) -> dict[str, dict]:
    """Per question id, its last record."""
    return {r["id"]: r for r in records}


def compare(a_label: str, a: list[dict], b_label: str, b: list[dict]) -> str:
    """Markdown with the two answers to each question side by side, and grading lines."""
    left, right = latest(a), latest(b)
    lines = [f"# Answers: {a_label} vs {b_label}", "",
             "Grade each answer against its passages: " + ", ".join(GRADES) + " (yes / partly / no).", ""]
    for qid in [*left, *(i for i in right if i not in left)]:
        ra, rb = left.get(qid), right.get(qid)
        head = ra or rb
        lines += [f"## {qid} ({head['lang']}): {head['question']}", ""]
        for label, r in ((a_label, ra), (b_label, rb)):
            if r is None:
                lines += [f"### {label}", "", "*(not answered)*", ""]
                continue
            passages = ", ".join(f"[{p['n']}] {p['id']}" + (f" +{len(p['expanded_ids'])}" if p["expanded_ids"] else "")
                                 for p in r["passages"])
            cut = " · **cut off at the token limit**" if r.get("finish_reason") == "length" else ""
            lines += [f"### {label}",
                      f"*{r['model']} · {r['seconds']} s · rewrite: {'; '.join(r['rewrites']) or '-'}*{cut}", "",
                      r["content"], ""]
            if r["warnings"]:
                lines += ["Warnings: " + " / ".join(r["warnings"]), ""]
            lines += [f"Passages: {passages or '-'}", "",
                      " · ".join(f"{g}: ___" for g in GRADES), ""]
    return "\n".join(lines)


def real_provider(env=os.environ) -> bool:
    """False under the fake model (tests, or an image built for them): its canned answers would
    be recorded as if a model had written them."""
    return env.get("LLM_PROVIDER", "openrouter").strip().lower() != "fake"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--label", help="name of this run: artifacts/eval/answers_<label>.jsonl")
    parser.add_argument("--questions", type=Path, default=QUESTIONS)
    parser.add_argument("--only", nargs="+", metavar="ID", help="only these question ids (or id prefixes)")
    parser.add_argument("--compare", nargs=2, metavar=("A", "B"), help="side-by-side markdown of two labels")
    parser.add_argument("--pause", type=float, default=0.0,
                        help="seconds between questions, for per-minute token limits (Groq free tier: 45)")
    args = parser.parse_args(argv)
    if args.compare:
        a, b = args.compare
        md = compare(a, read_jsonl(OUT_DIR / f"answers_{a}.jsonl"), b, read_jsonl(OUT_DIR / f"answers_{b}.jsonl"))
        path = OUT_DIR / f"answers_{a}_vs_{b}.md"
        path.write_text(md, encoding="utf-8")
        print(path)
        return 0
    if not args.label:
        parser.error("--label is required (or --compare A B)")
    if not real_provider():
        parser.error("LLM_PROVIDER is fake: these would be canned answers, not a model's. "
                     "Set LLM_PROVIDER=openrouter (the provider chains then apply).")
    questions = read_jsonl(args.questions)
    if args.only:
        questions = [q for q in questions if any(q["id"].startswith(p) for p in args.only)]
    out = OUT_DIR / f"answers_{args.label}.jsonl"
    answered, skipped = run(questions, out, pause=args.pause)
    print(f"{answered} answered, {skipped} already answered with these settings -> {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
