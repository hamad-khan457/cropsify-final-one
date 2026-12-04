"""Build the AI assistant's RAG corpus from the PDFs in ml/agentic Ai/knowledge.

    python build_corpus.py extract              # text PDFs -> corpus/pages/<id>.jsonl
    python build_corpus.py ocr --only pp-wheat-2023-24 --pages 1-3   # try a few pages first
    python build_corpus.py ocr                  # every OCR source; resumable, pages already done are skipped
    python build_corpus.py chunk                # all pages -> corpus/chunks.jsonl
    python build_corpus.py status

sources.json decides which PDF is used and how:
  text  the PDF carries real prose text (the Pest Warning annual report).
  ocr   the Urdu documents, whose text is either a scan or InPage glyphs that
        extract as private-use codes (U+F0xx), never as Urdu; and the English
        documents laid out as tables, which extract one cell per line. Each page
        is rendered to an image and a vision model on OpenRouter transcribes it,
        tables as Markdown tables.
  skip  not used; sources.json says why.

OCR needs OPENROUTER_API_KEY and OPENROUTER_OCR_MODEL, read from the
environment or the project's root .env. The key is never printed or logged.
Transcriptions are cached one file per page under corpus/ocr/<id>/, so a run
can be stopped and resumed, and a page can be redone by deleting its file.

OCR can misread digits. Before the corpus is used for advice, someone who
reads Urdu should check doses, dates and quantities against the original page
(corpus/ocr/<id>/pNNN.md beside page NNN of the PDF).
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import re
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

import httpx
import pymupdf

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
SRC_DIR = ROOT / "ml" / "agentic Ai" / "knowledge"
OUT = HERE / "corpus"
PAGES_DIR = OUT / "pages"
OCR_DIR = OUT / "ocr"
CHUNKS = OUT / "chunks.jsonl"

OPENROUTER_URL = "https://openrouter.ai/api/v1/chat/completions"
OCR_DPI = 200
EMPTY = "EMPTY_PAGE"

# Target chunk size in characters. Urdu runs ~4-5 characters per word, so this
# is roughly 200-250 words: one topic (seed rate, a pest, a sowing window).
CHUNK_CHARS = 1100
MIN_PAGE_CHARS = 80

OCR_PROMPT = f"""You are transcribing one page of a Pakistani agriculture publication.

Transcribe ALL text on the page exactly as printed, in Unicode, in the language it is printed in
(Urdu in Nastaliq, or English). Keep variety names, chemical names and numbers exactly as printed.

Rules:
- Do NOT translate, summarise, correct or add anything. Copy only what is on the page.
- Numbers, units, doses, dates and ranges (e.g. 50-45, 1.5, کلوگرام فی ایکڑ) must be exact.
- Follow the reading order of the page (Urdu is right to left; columns top to bottom).
- Headings as Markdown headings (## ...). Bullet points as "- ".
- Tables as Markdown tables with a header row, one table row per printed row, columns in the
  printed right-to-left order.
- If a word or number cannot be read, write [؟] in its place. Never guess a number.
- Ignore page borders, decorative images and background photos. Write a one-line [تصویر: ...] note
  only if an image carries information (a labelled diagram).
- If the page has no text at all (a photo or blank page), output exactly: {EMPTY}

Output only the transcription, nothing else."""


# ── sources and config ──────────────────────────────────────────────────────

def load_sources() -> list[dict]:
    data = json.loads((HERE / "sources.json").read_text(encoding="utf-8"))
    sources = data["sources"]
    for s in sources:
        if not (SRC_DIR / s["file"]).is_file():
            sys.exit(f"sources.json: {s['id']}: file not found in {SRC_DIR}: {s['file']}")
    return sources


def env_value(name: str) -> str | None:
    """From the environment, else the root .env. Never printed."""
    if os.environ.get(name):
        return os.environ[name]
    env_file = ROOT / ".env"
    if env_file.is_file():
        for line in env_file.read_text(encoding="utf-8").splitlines():
            m = re.match(rf"\s*{re.escape(name)}\s*=\s*(.*)$", line)
            if m:
                return m.group(1).strip().strip('"').strip("'") or None
    return None


def parse_pages(spec: str | None, count: int) -> list[int]:
    """'1-3,7' -> [1, 2, 3, 7] (1-based, clipped to the document)."""
    if not spec:
        return list(range(1, count + 1))
    pages: set[int] = set()
    for part in spec.split(","):
        a, _, b = part.partition("-")
        lo, hi = int(a), int(b or a)
        pages.update(range(max(lo, 1), min(hi, count) + 1))
    return sorted(pages)


# ── text extraction ─────────────────────────────────────────────────────────

def clean_text(text: str) -> str:
    text = text.replace("\u00ad", "")
    text = re.sub(r"(\w)-\n(\w)", r"\1\2", text)          # words hyphenated across lines
    lines = [ln.strip() for ln in text.splitlines()]
    lines = [ln for ln in lines if ln and not re.fullmatch(r"\d{1,3}", ln)]  # bare page numbers
    # Rejoin wrapped lines: a line that does not end a sentence continues on the next.
    out: list[str] = []
    for ln in lines:
        if out and not re.search(r"[.:;!?)\]]$", out[-1]) and not re.match(r"^([•\-*]|\d+[.)])\s", ln) \
                and len(out[-1]) > 40:
            out[-1] += " " + ln
        else:
            out.append(ln)
    return "\n".join(out).strip()


def numeric_share(text: str) -> float:
    tokens = text.split()
    if not tokens:
        return 1.0
    return sum(1 for t in tokens if re.fullmatch(r"[\d.,%()\-/:]+", t)) / len(tokens)


def fragment_share(text: str) -> float:
    """Share of lines under 25 characters: organograms and tables extract one cell per line."""
    lines = text.splitlines()
    return sum(1 for ln in lines if len(ln) < 25) / len(lines) if lines else 1.0


def cmd_extract(sources: list[dict], args) -> None:
    PAGES_DIR.mkdir(parents=True, exist_ok=True)
    for s in sources:
        if s["method"] != "text" or (args.only and s["id"] not in args.only):
            continue
        doc = pymupdf.open(SRC_DIR / s["file"])
        kept = dropped = 0
        with open(PAGES_DIR / f"{s['id']}.jsonl", "w", encoding="utf-8") as fh:
            for i, page in enumerate(doc, start=1):
                text = clean_text(page.get_text("text"))
                # Chart axes and statistics tables extract as columns of bare numbers:
                # nothing an answer could quote. Drop them rather than index noise.
                # Organograms and tables come out one cell per line: unreadable as a passage.
                if len(text) < MIN_PAGE_CHARS or numeric_share(text) > 0.5 or fragment_share(text) > 0.6:
                    dropped += 1
                    continue
                fh.write(json.dumps({"source_id": s["id"], "page": i, "method": "text", "text": text},
                                    ensure_ascii=False) + "\n")
                kept += 1
        print(f"extract  {s['id']:<26} {kept:>3} pages kept, {dropped} dropped (empty, numbers or table fragments)")


# ── OCR through OpenRouter ──────────────────────────────────────────────────

def page_image(doc, page_no: int) -> bytes:
    pix = doc[page_no - 1].get_pixmap(dpi=OCR_DPI)
    return pix.tobytes("jpeg", jpg_quality=85)


def ocr_page(client: httpx.Client, key: str, model: str, image: bytes) -> tuple[str, dict]:
    body = {
        "model": model,
        "temperature": 0,
        "max_tokens": 6000,
        "usage": {"include": True},
        "messages": [{"role": "user", "content": [
            {"type": "text", "text": OCR_PROMPT},
            {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + base64.b64encode(image).decode()}},
        ]}],
    }
    delay = 5
    for attempt in range(6):
        try:
            r = client.post(OPENROUTER_URL, json=body, headers={"Authorization": f"Bearer {key}"})
        except httpx.HTTPError as err:
            if attempt == 5:
                raise RuntimeError(f"network error: {type(err).__name__}") from None
            time.sleep(delay); delay *= 2
            continue
        if r.status_code in (429, 500, 502, 503, 504) and attempt < 5:
            time.sleep(delay); delay *= 2
            continue
        if r.status_code != 200:
            # The body is OpenRouter's error message; it never echoes the key.
            raise RuntimeError(f"OpenRouter HTTP {r.status_code}: {r.text[:300]}")
        data = r.json()
        if data.get("error"):
            raise RuntimeError(f"OpenRouter error: {str(data['error'])[:300]}")
        choice = data["choices"][0]
        text = (choice["message"].get("content") or "").strip()
        usage = data.get("usage") or {}
        if choice.get("finish_reason") == "length":
            usage["truncated"] = True
        return text, usage
    raise RuntimeError("OpenRouter kept rate-limiting; try again later or lower --workers")


def cmd_ocr(sources: list[dict], args) -> None:
    jobs: list[tuple[dict, int]] = []
    for s in sources:
        if s["method"] != "ocr" or (args.only and s["id"] not in args.only):
            continue
        count = pymupdf.open(SRC_DIR / s["file"]).page_count
        for p in parse_pages(args.pages, count):
            if args.force or not (OCR_DIR / s["id"] / f"p{p:03d}.md").exists():
                jobs.append((s, p))
    if args.limit:
        jobs = jobs[: args.limit]
    print(f"ocr: {len(jobs)} page(s) to transcribe")
    if not jobs or args.dry_run:
        return

    key = env_value("OPENROUTER_API_KEY")
    model = args.model or env_value("OPENROUTER_OCR_MODEL") or env_value("OPENROUTER_MODEL")
    if not key:
        sys.exit("OPENROUTER_API_KEY is not set (environment or root .env).")
    if not model:
        sys.exit("Set OPENROUTER_OCR_MODEL in the root .env (or pass --model), e.g. a vision model "
                 "from https://openrouter.ai/models such as anthropic/claude-haiku-5.5.")

    docs: dict[str, pymupdf.Document] = {}
    total_cost = 0.0
    failed = 0

    def run(s: dict, p: int):
        doc = docs.setdefault(s["id"], pymupdf.open(SRC_DIR / s["file"]))
        image = page_image(doc, p)
        with httpx.Client(timeout=180) as client:
            return ocr_page(client, key, model, image)

    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        futures = {pool.submit(run, s, p): (s, p) for s, p in jobs}
        for fut in as_completed(futures):
            s, p = futures[fut]
            try:
                text, usage = fut.result()
            except Exception as err:  # noqa: BLE001 — report and carry on with the other pages
                failed += 1
                print(f"  FAIL {s['id']} p{p}: {err}")
                continue
            folder = OCR_DIR / s["id"]
            folder.mkdir(parents=True, exist_ok=True)
            (folder / f"p{p:03d}.md").write_text(text + "\n", encoding="utf-8")
            cost = float(usage.get("cost") or 0)
            total_cost += cost
            with open(folder / "log.jsonl", "a", encoding="utf-8") as log:
                log.write(json.dumps({"page": p, "model": model, "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                                      "prompt_tokens": usage.get("prompt_tokens"),
                                      "completion_tokens": usage.get("completion_tokens"),
                                      "cost_usd": cost, "truncated": usage.get("truncated", False)}) + "\n")
            flag = "  (TRUNCATED — rerun with --force)" if usage.get("truncated") else ""
            print(f"  ok   {s['id']} p{p}: {len(text)} chars, ${cost:.4f}{flag}")
    print(f"ocr done: {len(jobs) - failed} ok, {failed} failed, cost ${total_cost:.3f}")


# ── chunking ────────────────────────────────────────────────────────────────

def ocr_pages(s: dict):
    folder = OCR_DIR / s["id"]
    for f in sorted(folder.glob("p*.md")):
        text = f.read_text(encoding="utf-8").strip()
        if text and text != EMPTY:
            yield {"source_id": s["id"], "page": int(f.stem[1:]), "method": "ocr", "text": text}


def text_pages(s: dict):
    f = PAGES_DIR / f"{s['id']}.jsonl"
    if f.is_file():
        for line in f.read_text(encoding="utf-8").splitlines():
            yield json.loads(line)


def blocks(text: str) -> list[str]:
    """Paragraphs, headings and whole Markdown tables, in order."""
    out: list[str] = []
    cur: list[str] = []
    in_table = False
    for line in text.splitlines():
        is_row = line.strip().startswith("|")
        if (not line.strip()) or line.startswith("#") or (is_row != in_table and cur):
            if cur:
                out.append("\n".join(cur)); cur = []
        if line.strip():
            if line.startswith("#"):
                out.append(line.strip())
            else:
                cur.append(line)
        in_table = is_row
    if cur:
        out.append("\n".join(cur))
    return out


def split_table(table: str, limit: int) -> list[str]:
    """A long table is split by rows, repeating the header so each part still reads."""
    rows = table.splitlines()
    head = rows[:2] if len(rows) > 2 and re.fullmatch(r"\|[\s:\-|]+\|", rows[1].strip()) else rows[:1]
    parts, cur = [], list(head)
    for row in rows[len(head):]:
        if len("\n".join(cur + [row])) > limit and len(cur) > len(head):
            parts.append("\n".join(cur)); cur = list(head)
        cur.append(row)
    parts.append("\n".join(cur))
    return parts


def split_prose(block: str, limit: int) -> list[str]:
    """A long paragraph is split at line breaks, then at sentence ends (. ۔ ? !)."""
    units: list[str] = []
    for line in block.splitlines():
        if len(line) <= limit:
            units.append(line)
        else:
            units.extend(u for u in re.split(r"(?<=[.۔?!؟])\s+", line) if u)
    parts, cur = [], ""
    for u in units:
        if cur and len(cur) + 1 + len(u) > limit:
            parts.append(cur); cur = u
        else:
            cur = f"{cur}\n{u}" if cur else u
    if cur:
        parts.append(cur)
    return parts


def chunk_page(text: str) -> list[tuple[str, str]]:
    """(heading, chunk) pairs. Each chunk keeps the latest heading above it."""
    chunks: list[tuple[str, str]] = []
    heading, buf = "", []

    def flush():
        if buf:
            chunks.append((heading, "\n\n".join(buf))); buf.clear()

    for b in blocks(text):
        if b.startswith("#"):
            flush()
            heading = b.lstrip("#").strip()
            continue
        if len(b) <= CHUNK_CHARS:
            pieces = [b]
        elif b.lstrip().startswith("|"):
            pieces = split_table(b, CHUNK_CHARS)
        else:
            pieces = split_prose(b, CHUNK_CHARS)
        for piece in pieces:
            if buf and len("\n\n".join(buf + [piece])) > CHUNK_CHARS:
                flush()
            buf.append(piece)
    flush()
    return chunks


def cmd_chunk(sources: list[dict], args) -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    n = 0
    per_source: dict[str, int] = {}
    with open(CHUNKS, "w", encoding="utf-8") as fh:
        for s in sources:
            if s["method"] == "skip":
                continue
            pages = text_pages(s) if s["method"] == "text" else ocr_pages(s)
            for page in pages:
                for i, (heading, text) in enumerate(chunk_page(page["text"]), start=1):
                    if len(text) < 40:
                        continue
                    fh.write(json.dumps({
                        "id": f"{s['id']}:p{page['page']}:c{i}",
                        "source_id": s["id"], "title": s["title"], "publisher": s.get("publisher"),
                        "year": s.get("year"), "lang": s["lang"], "crops": s.get("crops", []),
                        "page": page["page"], "heading": heading, "method": page["method"],
                        "text": text,
                    }, ensure_ascii=False) + "\n")
                    n += 1
                    per_source[s["id"]] = per_source.get(s["id"], 0) + 1
    for sid, c in per_source.items():
        print(f"chunk    {sid:<26} {c:>4} chunks")
    print(f"wrote {n} chunks to {CHUNKS.relative_to(ROOT)}")


# ── status ──────────────────────────────────────────────────────────────────

def cmd_status(sources: list[dict], args) -> None:
    print(f"{'source':<26} {'method':<5} {'pages':>5} {'done':>5}  note")
    todo = 0
    for s in sources:
        count = pymupdf.open(SRC_DIR / s["file"]).page_count
        if s["method"] == "ocr":
            done = len(list((OCR_DIR / s["id"]).glob("p*.md")))
            todo += count - done
        elif s["method"] == "text":
            f = PAGES_DIR / f"{s['id']}.jsonl"
            done = len(f.read_text(encoding="utf-8").splitlines()) if f.is_file() else 0
        else:
            done = 0
        note = s.get("reason") or s.get("note") or ""
        print(f"{s['id']:<26} {s['method']:<5} {count:>5} {done:>5}  {note[:70]}")
    chunks = len(CHUNKS.read_text(encoding="utf-8").splitlines()) if CHUNKS.is_file() else 0
    print(f"\nOCR pages still to do: {todo}   chunks built: {chunks}")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("command", choices=["extract", "ocr", "chunk", "status"])
    ap.add_argument("--only", nargs="*", help="source ids from sources.json")
    ap.add_argument("--pages", help="OCR only these pages, e.g. 1-3,7")
    ap.add_argument("--limit", type=int, help="OCR at most this many pages")
    ap.add_argument("--workers", type=int, default=3, help="parallel OCR requests (default 3)")
    ap.add_argument("--model", help="OpenRouter model id; overrides OPENROUTER_OCR_MODEL")
    ap.add_argument("--force", action="store_true", help="redo pages already transcribed")
    ap.add_argument("--dry-run", action="store_true", help="count OCR pages without calling the API")
    args = ap.parse_args()
    sources = load_sources()
    {"extract": cmd_extract, "ocr": cmd_ocr, "chunk": cmd_chunk, "status": cmd_status}[args.command](sources, args)


if __name__ == "__main__":
    main()
