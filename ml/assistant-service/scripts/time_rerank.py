"""How long the reranker takes on this machine: no database, no API key, no service running.

    python scripts/time_rerank.py                 # KB_RERANK_DEVICE from the environment (cpu)
    python scripts/time_rerank.py --device auto   # the GPU if torch sees one
    python scripts/time_rerank.py --device cuda --pool 10 --rounds 10

It prints what torch sees (CUDA build, GPU, memory), loads KB_RERANK_MODEL exactly as the service
does (kb_rerank: same device choice, fp16 rule, length limit), then scores real English passages
from data/knowledge_base/chunks.jsonl, cut as search cuts them (kb_search.RERANK_TEXT_CHARS):
- one search:   `--pool` candidates (the service's RERANK_POOL, 10 chosen), median of `--rounds`
- a full guide: ten topic sub-searches of kb_search.SUB_LIMIT candidates each ("wheat plan for
  Punjab" runs this; on a laptop CPU it took 6-7 minutes of reranking)
The target for farmers is under 3-5 seconds for one search.
"""
from __future__ import annotations

import argparse
import json
import os
import statistics
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

QUESTIONS = [
    "When should wheat be sown in irrigated Punjab and what seed rate is used?",
    "How much DAP and urea does wheat need per acre on medium soil?",
    "When should cotton be irrigated after sowing?",
    "How do I control aphids in wheat?",
    "What is the recommended sowing time for rice nursery in Punjab?",
]


def passages(n: int, chars: int) -> list[str]:
    """The first `n` English passages long enough to be typical, cut like search cuts them."""
    found: list[str] = []
    with open(ROOT / "data" / "knowledge_base" / "chunks.jsonl", encoding="utf-8") as fh:
        for line in fh:
            row = json.loads(line)
            if row.get("lang") == "en" and len(row.get("content", "")) >= 600:
                head = row.get("section") or ""
                found.append(f"{head}\n{row['content']}"[:chars])
                if len(found) >= n:
                    break
    if not found:
        sys.exit("no English passages in data/knowledge_base/chunks.jsonl")
    while len(found) < n:                       # a small corpus: repeat, timing is what matters
        found += found[: n - len(found)]
    return found


def torch_report() -> None:
    import torch
    print(f"torch {torch.__version__}  CUDA build: {torch.version.cuda or 'none (CPU-only torch)'}")
    if torch.cuda.is_available():
        p = torch.cuda.get_device_properties(0)
        print(f"GPU: {p.name}  compute capability {p.major}.{p.minor}  memory {p.total_memory / 2**30:.1f} GB")
    else:
        print("GPU: none visible to torch")


def timed(fn) -> float:
    started = time.perf_counter()
    fn()
    sync()
    return time.perf_counter() - started


def sync() -> None:
    import torch
    if torch.cuda.is_available():
        torch.cuda.synchronize()


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--device", help="cpu | cuda | auto (default: KB_RERANK_DEVICE, else cpu)")
    ap.add_argument("--fp16", help="auto | 1 | 0 (default: KB_RERANK_FP16, else auto)")
    ap.add_argument("--pool", type=int, default=int(os.getenv("RERANK_POOL", "10")),
                    help="candidates per search (default RERANK_POOL, else 10)")
    ap.add_argument("--rounds", type=int, default=5, help="searches to time (default 5)")
    ap.add_argument("--no-guide", action="store_true", help="skip the full-guide timing")
    args = ap.parse_args()

    from app import config
    from app.services import kb_rerank, kb_search
    if args.device:
        config.KB_RERANK_DEVICE = args.device.strip().lower()
    if args.fp16:
        config.KB_RERANK_FP16 = args.fp16.strip().lower()

    torch_report()
    print(f"model {config.KB_RERANK_MODEL}  KB_RERANK_DEVICE={config.KB_RERANK_DEVICE}  "
          f"KB_RERANK_FP16={config.KB_RERANK_FP16}")
    started = time.perf_counter()
    try:
        model = kb_rerank.reranker()
    except kb_rerank.RerankUnavailable as exc:
        sys.exit(f"the reranking model did not load: {exc}")
    print(f"loaded on {model.device} in {time.perf_counter() - started:.1f} s (includes the warm-up)")

    texts = passages(max(args.pool, kb_search.SUB_LIMIT), kb_search.RERANK_TEXT_CHARS)
    times = []
    for i in range(args.rounds):
        q = QUESTIONS[i % len(QUESTIONS)]
        times.append(timed(lambda: model.score(q, texts[: args.pool])))
        print(f"  search {i + 1}: {times[-1]:.2f} s")
    print(f"\none search, {args.pool} candidates: median {statistics.median(times):.2f} s "
          f"(min {min(times):.2f}, max {max(times):.2f})")

    if not args.no_guide:
        guide = timed(lambda: [model.score(q, texts[: kb_search.SUB_LIMIT])
                               for q in [QUESTIONS[0]] * len(kb_search.FULL_GUIDE)])
        print(f"full guide, {len(kb_search.FULL_GUIDE)} sub-searches x {kb_search.SUB_LIMIT}: {guide:.1f} s")

    import torch
    if model.device.startswith("cuda"):
        print(f"peak GPU memory: {torch.cuda.max_memory_allocated() / 2**30:.2f} GB")
    verdict = "OK for farmers" if statistics.median(times) <= 5 else "too slow for farmers (target <= 5 s)"
    print(f"verdict: {verdict}")


if __name__ == "__main__":
    main()
