"""Translate the Urdu passages of the knowledge base into English, offline (contracts section 3).

Reads data/knowledge_base/chunks.jsonl and appends one record per Urdu passage to
data/translations/<document>.jsonl, which ml/knowledge/build_kb_corpus.py turns into English
twins. Run by a person; the Docker build and the service never run it.

Resumable: a passage that already has a record with its content_hash is skipped, and every
record is written as soon as it is made. A record whose passage has changed since is replaced.
On HTTP 429 the script waits and tries again; when the quota for the day is used up, or the
waits run out, it stops cleanly (exit code 3) with everything done so far on disk.

Each translation is checked by code, not trusted: numbers_match (one retry that names the
missing and extra numbers, then the record is flagged), the glossary spellings, and a required
end mark - a translation without it was cut off, and a cut-off translation is never saved.

Only the passage text is sent, through app.services.llm (purpose "translate").

Daily run (free tier: it translates until the day's quota is gone, exit code 3, and the next
run carries on), from the repository root, with GEMINI_API_KEY taken from .env and never printed:

    export GEMINI_API_KEY="$(grep -E '^GEMINI_API_KEY=' .env | cut -d= -f2- | tr -d '"
 ')"
    S="$(cd ml/assistant-service && pwd -W)"; MSYS_NO_PATHCONV=1 docker run --rm -e GEMINI_API_KEY       -e LLM_PROVIDER=openrouter -e LLM_TIMEOUT_S=120 -v "$S/app:/srv/app" -v "$S/scripts:/srv/scripts"       -v "$S/data:/srv/data" -w /srv cropsify-assistant-test:latest       python scripts/translate_kb.py --chain gemini:gemini-3.5-flash-lite

Without --documents it takes every passage still without a record, the most useful documents
first (DOCUMENT_ORDER). Then commit data/translations/ and refresh the review list with
--review-list ../../docs/translation-review-list.md (or as in the run above, mounting docs/).

    python scripts/translate_kb.py [--documents SLUG ...] [--limit N] [--dry-run]
        [--chain gemini:gemini-3.5-flash-lite] [--out DIR] [--passages ID ...] [--pause SECONDS]
        [--recheck] [--review-list FILE.md]
"""
from __future__ import annotations

import argparse
import json
import logging
import os
import re
import sys
import time
from collections import Counter
from collections.abc import Callable
from functools import lru_cache
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from app import config  # noqa: E402
from app.services import llm  # noqa: E402
from app.text_tools import extract_numbers, load_glossary, normalize_urdu, numbers_match  # noqa: E402

CHUNKS = ROOT / "data" / "knowledge_base" / "chunks.jsonl"
OUT_DIR = ROOT / "data" / "translations"
END_MARK = "<<<END>>>"
EXIT_QUOTA = 3
MAX_WAITS = 5               # waits on one call before giving up
MAX_WAIT_S = 120.0
MIN_LENGTH_RATIO = 0.4      # English shorter than this share of the Urdu was cut off
MAX_URDU_SHARE = 0.2        # more Urdu letters than this in the "translation": not translated

SYSTEM = f"""You translate passages of Pakistani government farming guides from Urdu into plain English.

Rules:
- Translate everything, faithfully. Add nothing, drop nothing, explain nothing, correct nothing.
- Write every number as digits, also the Urdu number words and fractions: آدھا 0.5, پون / پونا 0.75, سوا 1.25, سوا دو 2.25, ڈیڑھ 1.5, پونے دو 1.75, اڑھائی / ڈھائی 2.5, پونے تین 2.75, ساڑھے تین 3.5, یکم 1.
- Never convert units and never calculate: بوری is bag, من is maund, ایکڑ is acre, انچ is inch, فٹ is foot.
- Write a range as "low-high" (20 تا 25 دن is 20-25 days) and dates as day and month (1-20 November).
- Keep the Markdown: headings, bullets, bold, and tables with the same rows, the same columns and the same order. Put each table row on its own line.
- Use the given English spellings for names and terms.
- Output only the translation, then the line {END_MARK}"""

_HEADING = re.compile(r"^\s*#{1,6}\s+(.+?)\s*#*\s*$", re.M)
_LIST_NUMBER = re.compile(r"^\(?\d{1,3}(?:[.)۔]|-(?=\s))\s*")
_REVIEW_WORDS = ("شرح بیج", "وقت کاشت", "وقت منتقلی", "بیج فی ایکڑ", "زہر", "زہریں", "زہروں", "سپرے", "پھپھوندی کش",
                 "جڑی بوٹی مار", "کیڑے مار", "محلول", "فیومیگیشن")
_DOSE_UNITS = {"kg", "g", "mg", "ml", "l", "bag", "ppm"}


# Which documents to translate first: the production plans (most asked about), then the farm
# calendars, the technology leaflets, the rest. Matched in order as prefixes of the slug.
DOCUMENT_ORDER = ("pb-pp-wheat", "pb-pp-rice", "pb-pp-cotton", "pb-pp-maize", "pb-pp-potato", "pb-pp-gram",
                  "pb-pp-lentil", "pb-pp-mung-mash", "pb-pp-oilseeds", "pb-pp-sunflower", "pb-pp-chilli",
                  "pb-pp-tomato", "pb-pp-kharif-fodder", "pb-pp-", "pb-zarat-nama-", "pb-brassica-tech",
                  "pb-pearl-millet-tech", "pb-sorghum-tech", "pb-summer-vegetables", "pb-rice-varieties",
                  "pb-crs-", "pb-pwqcp")


def by_value(passages: list[dict]) -> list[dict]:
    """The passages in DOCUMENT_ORDER (an unknown document last), each document in passage order."""
    def rank(slug: str) -> int:
        return next((i for i, prefix in enumerate(DOCUMENT_ORDER) if slug.startswith(prefix)), len(DOCUMENT_ORDER))
    return sorted(passages, key=lambda p: (rank(p["document"]), p["document"], p["seq"]))


class QuotaGone(RuntimeError):
    """The provider's free quota is used up: stop, keep what is done."""


# ---------------------------------------------------------------------------
# Calling the model
# ---------------------------------------------------------------------------

class _HttpErrors(logging.Handler):
    """app.services.llm reports a failed call as one LlmError without the HTTP status; the
    status and the provider's message are in its log record (provider, status, model, detail)."""

    def __init__(self):
        super().__init__(level=logging.ERROR)
        self.clear()

    def clear(self) -> None:
        self.status: int | None = None
        self.detail = ""

    def emit(self, record: logging.LogRecord) -> None:
        args = record.args if isinstance(record.args, tuple) else ()
        if len(args) >= 4 and isinstance(args[1], int):
            self.status, self.detail = args[1], str(args[3])


def _suggested_wait(detail: str) -> float | None:
    m = re.search(r"(?:retry|try again) in (?:(\d+)m)?\s*([\d.]+)s", detail, re.I)
    return int(m.group(1) or 0) * 60 + float(m.group(2)) if m else None


def _daily_quota(detail: str) -> bool:
    return bool(re.search(r"per\s?day|PerDay|\bRPD\b|\bTPD\b", detail, re.I))


class Translator:
    """llm.chat with the 429 rules, and a count of the calls it made."""

    def __init__(self, *, pause: float = 0.0, sleep: Callable[[float], None] = time.sleep):
        self.pause, self.sleep = pause, sleep
        self.calls = 0
        self.http_errors: Counter = Counter()
        self._errors = _HttpErrors()

    def __enter__(self) -> "Translator":
        logging.getLogger(llm.__name__).addHandler(self._errors)
        return self

    def __exit__(self, *exc) -> None:
        logging.getLogger(llm.__name__).removeHandler(self._errors)

    def chat(self, messages: list[dict], max_tokens: int) -> llm.Completion:
        waits = 0
        while True:
            if self.calls and self.pause:
                self.sleep(self.pause)
            self.calls += 1
            self._errors.clear()
            try:
                return llm.chat(messages, purpose="translate", temperature=0, max_tokens=max_tokens)
            except llm.LlmError as err:
                status, detail = self._errors.status, self._errors.detail
                self.http_errors[str(status or err.code)] += 1
                if err.code == "LLM_NOT_CONFIGURED" or status in (400, 401, 403, 404, 413):
                    raise                       # trying again cannot help
                if status == 429 and _daily_quota(detail):
                    raise QuotaGone(detail[:200]) from err
                if not err.retryable or waits >= MAX_WAITS:
                    if status == 429:
                        raise QuotaGone(f"still HTTP 429 after {waits} waits: {detail[:200]}") from err
                    raise
                wait = min(MAX_WAIT_S, max(_suggested_wait(detail) or 0.0, 10.0 * 2 ** waits))
                print(f"    HTTP {status or 'error'}: waiting {wait:.0f} s", flush=True)
                self.sleep(wait)
                waits += 1


# ---------------------------------------------------------------------------
# The prompt and the checks
# ---------------------------------------------------------------------------

_SEP = r"[\s\-–۔.]*"


@lru_cache(maxsize=4096)
def _urdu_re(spelling: str) -> re.Pattern:
    parts = [p for p in re.split(r"[\s\-–۔.]+", normalize_urdu(spelling)) if p]
    return re.compile(r"(?<!\w)" + _SEP.join(map(re.escape, parts)) + r"(?!\w)")


@lru_cache(maxsize=4096)
def _english_re(name: str) -> re.Pattern:
    parts = [p for p in re.split(r"[\s\-–.]+", name) if p]
    # An acronym such as CAN or NP is matched as written, so the verb "can" is not CAN.
    return re.compile(r"(?<!\w)" + r"[\s\-–.]*".join(map(re.escape, parts)) + r"(?:e?s)?(?!\w)",
                      0 if name.isupper() else re.IGNORECASE)


def _after_number(text: str, at: int) -> bool:
    """A number right before position `at`: 40 من, دس من, ڈیڑھ من."""
    before = text[:at].rstrip()
    if before[-1:].isdigit():
        return True
    words = re.findall(r"[\w]+", before[-20:])
    return bool(words) and bool(extract_numbers(words[-1], "ur"))


def _found(text: str, spellings: list[tuple[str, str]]) -> list[str]:
    """The keys whose spelling is in the text, longest spelling first, each stretch used once."""
    taken = [False] * len(text)
    keys: list[str] = []
    for spelling, key in sorted(spellings, key=lambda s: -len(s[0])):
        short = len(normalize_urdu(spelling)) <= 2      # من: the maund only after a number, not من پسند
        for m in _urdu_re(spelling).finditer(text):
            if short and not _after_number(text, m.start()):
                continue
            if not any(taken[m.start():m.end()]):
                taken[m.start():m.end()] = [True] * (m.end() - m.start())
                if key not in keys:
                    keys.append(key)
    return keys


def glossary_for(passage: dict) -> dict[str, list[str]]:
    """Urdu spelling group -> the English accepted for it, for what this passage names.

    Varieties come from the passage's own crops. A one-word name without a number (the potato
    "Punjab", پنجاب; "Ravi"; "Potohar") is usually the place, so it is left out."""
    g, text = load_glossary(), normalize_urdu(passage["content"])
    varieties = [(s, "v:" + name) for crop in passage.get("crops") or []
                 for name, forms in g.varieties.get(crop, {}).items() for s in forms
                 if not re.fullmatch(r"[\d]+", s) and (re.search(r"\d", s) or " " in s.strip())]
    terms = [(s, "t:" + tid) for tid, t in g.terms.items() for s in t["ur"]]
    out = {}
    for key in _found(text, varieties + terms):
        kind, _, name = key.partition(":")
        out[name] = [name] if kind == "v" else g.terms[name]["en"]
    return out


def glossary_missing(english: str, wanted: dict[str, list[str]]) -> list[str]:
    """The names and terms of the passage whose English form is not in the translation."""
    return [name for name, forms in wanted.items() if not any(_english_re(f).search(english) for f in forms)]


def is_table(text: str) -> bool:
    return bool(re.search(r"\|\s*:?-{3,}", text))


def needs_review(text: str) -> bool:
    """Tables, and passages on doses, seed rates, sowing dates and pesticides."""
    norm = normalize_urdu(text)
    if is_table(text) or any(normalize_urdu(w) in norm for w in _REVIEW_WORDS):
        return True
    spans = extract_numbers(text, "ur")
    if any(s.unit in _DOSE_UNITS for s in spans):
        return True
    return "کاشت" in norm and any(s.unit and s.unit.startswith("month:") and s.low > 0 for s in spans)


def build_messages(passage: dict, wanted: dict[str, list[str]]) -> list[dict]:
    lines = []
    g = load_glossary()
    text = normalize_urdu(passage["content"])
    for name, forms in wanted.items():
        spellings = g.terms[name]["ur"] if name in g.terms else next(
            (s for c in g.varieties.values() for n, s in c.items() if n == name), [])
        present = [s for s in spellings if _urdu_re(s).search(text)] or spellings[:1]
        lines.append(f"{' / '.join(dict.fromkeys(present))} = {forms[0]}")
    parts = []
    if lines:
        parts.append("Spellings to use:\n" + "\n".join(lines))
    section = (passage.get("section") or "").strip()
    if section:
        parts.append("First write one line \"SECTION: \" and the English of this heading, then the translation.\n"
                     f"Heading: {section}")
    parts.append("Passage:\n" + passage["content"])
    return [{"role": "system", "content": SYSTEM}, {"role": "user", "content": "\n\n".join(parts)}]


def parse_output(text: str, passage: dict) -> tuple[str, str | None] | None:
    """(English text, section_en), or None when the output was cut off (no end mark, or far too
    short). A passage with no section of its own takes its first heading, if it opens with one."""
    if END_MARK not in text:
        return None
    body = text.split(END_MARK, 1)[0].strip()
    body = re.sub(r"^```\w*\n|\n```$", "", body).strip()
    section = None
    m = re.match(r"SECTION:\s*(.+)\n?", body)
    if m and passage.get("section"):
        section, body = m.group(1).strip(), body[m.end():].strip()
    elif not passage.get("section") and passage["content"].lstrip().startswith("#"):
        h = _HEADING.search(body)
        if h and body.lstrip().startswith("#"):
            section = _LIST_NUMBER.sub("", h.group(1).strip("* ")).strip() or None
    if not body or len(body) < MIN_LENGTH_RATIO * len(passage["content"]) or not is_english(body):
        return None
    return body, section


def untranslated_lines(text: str) -> int:
    """Lines of the translation that are still mostly Urdu, as a table header Gemini once left
    untranslated (maize 0001). Urdu kept in brackets next to its English, "Jassid (چست تیلہ)", is fine."""
    count = 0
    for line in text.splitlines():
        line = re.sub(r"\([^()]*\)", "", line)
        latin = len(re.findall(r"[A-Za-z]", line))
        urdu = len(re.findall(r"[\u0600-\u06FF]", line))
        count += urdu > 5 and urdu > latin
    return count


def is_english(text: str) -> bool:
    """Mostly Latin letters. A model asked to fix its numbers once answered with the Urdu
    passage itself - whose numbers match trivially (pilot, rice 0024)."""
    latin = len(re.findall(r"[A-Za-z]", text))
    urdu = len(re.findall(r"[\u0600-\u06FF]", text))
    return urdu <= MAX_URDU_SHARE * (latin + urdu)


def _max_tokens(passage: dict) -> int:
    """Room for the English and for a little reasoning, small enough for a free tier's tokens a minute."""
    return min(4000, 900 + len(passage["content"]))


def _problems(details: dict) -> int:
    return len(details["missing"]) + len(details["extra"])


def translate_passage(passage: dict, tr: Translator) -> dict | None:
    """The passage's record, or None when every attempt was cut off."""
    source = passage["content"]
    wanted = glossary_for(passage)
    messages = build_messages(passage, wanted)
    max_tokens = _max_tokens(passage)

    done, parsed = None, None
    for attempt in range(2):                                # a cut-off answer is tried once more, with more room
        done = tr.chat(messages, max_tokens * (attempt + 1))
        used = (done.usage or {}).get("completion")
        parsed = None if used and used >= max_tokens * (attempt + 1) else parse_output(done.text, passage)
        if parsed is not None:
            break
    if parsed is None:
        return None
    english, section = parsed
    model = done.model
    ok, details = numbers_match(source, english)
    first = {"numbers_match": ok, "glossary_ok": not glossary_missing(english, wanted), "number_details": details}

    if not ok:
        ask = ["Compare your translation with the Urdu again; its numbers differ."]
        if details["missing"]:
            ask.append("In the Urdu but not in your translation: " + "; ".join(details["missing"]))
        if details["extra"]:
            ask.append("In your translation but not in the Urdu: " + "; ".join(details["extra"]))
        ask.append(f"Write the whole corrected translation, then {END_MARK}. Follow the Urdu; do not invent a number.")
        second = tr.chat(messages + [{"role": "assistant", "content": f"{english}\n{END_MARK}"},
                                     {"role": "user", "content": "\n".join(ask)}], max_tokens)
        again = parse_output(second.text, passage)
        if again is not None:
            ok2, details2 = numbers_match(source, again[0])
            if ok2 or _problems(details2) < _problems(details):
                english, section = again[0], again[1] or section
                ok, details, model = ok2, details2, second.model

    missing = glossary_missing(english, wanted)
    return {
        "urdu_passage_id": passage["id"],
        "doc_id": passage["document"],
        "page": passage["page_start"],
        "english_text": english,
        "model": model,
        "numbers_match": ok,
        "number_details": details,
        "glossary_ok": not missing,
        "glossary_missing": missing,
        "first_try": first,
        "untranslated_lines": untranslated_lines(english),
        "needs_review": needs_review(source) or not ok or bool(missing) or untranslated_lines(english) > 0,
        "reviewed": False,
        "content_hash": passage["content_hash"],
        "section_en": section,
    }


# ---------------------------------------------------------------------------
# Files
# ---------------------------------------------------------------------------

def read_passages(path: Path = CHUNKS) -> list[dict]:
    rows = [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    return [r for r in rows if r["lang"] == "ur" and not r.get("is_translation")]


def read_records(path: Path) -> list[dict]:
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


def save_record(path: Path, record: dict) -> None:
    """Append the record; a stale record of the same passage is replaced (one record per passage)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    line = json.dumps(record, ensure_ascii=False) + "\n"
    old = read_records(path)
    if any(r["urdu_passage_id"] == record["urdu_passage_id"] for r in old):
        kept = [r for r in old if r["urdu_passage_id"] != record["urdu_passage_id"]]
        tmp = path.with_suffix(".jsonl.tmp")
        tmp.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in kept) + line,
                       encoding="utf-8", newline="\n")
        os.replace(tmp, path)
        return
    with path.open("a", encoding="utf-8", newline="\n") as fh:
        fh.write(line)
        fh.flush()


def pending(passages: list[dict], out_dir: Path) -> list[dict]:
    """The passages without a record for their present text."""
    done: set[tuple[str, str]] = set()
    for doc in {p["document"] for p in passages}:
        done |= {(r["urdu_passage_id"], r.get("content_hash")) for r in read_records(out_dir / f"{doc}.jsonl")}
    return [p for p in passages if (p["id"], p["content_hash"]) not in done]


def recheck(passages: list[dict], out_dir: Path) -> Counter:
    """Score the saved records again with the present checker and glossary - no model call, the
    English untouched. A record that is not English is dropped, so the next run translates it."""
    by_id = {p["id"]: p for p in passages}
    stats: Counter = Counter()
    for doc in dict.fromkeys(p["document"] for p in passages):
        path = out_dir / f"{doc}.jsonl"
        kept = []
        for r in read_records(path):
            p = by_id.get(r["urdu_passage_id"])
            if p is None or r.get("content_hash") != p["content_hash"]:
                kept.append(r)                          # stale or another selection: left alone
                continue
            if not is_english(r["english_text"]):
                print(f"  {r['urdu_passage_id']}: not English, dropped")
                stats["dropped"] += 1
                continue
            ok, details = numbers_match(p["content"], r["english_text"])
            missing = glossary_missing(r["english_text"], glossary_for(p))
            stats["numbers now match"] += ok and not r["numbers_match"]
            urdu_left = untranslated_lines(r["english_text"])
            r.update(numbers_match=ok, number_details=details, glossary_ok=not missing, glossary_missing=missing,
                     untranslated_lines=urdu_left,
                     needs_review=needs_review(p["content"]) or not ok or bool(missing) or urdu_left > 0)
            kept.append(r)
        if path.exists():
            tmp = path.with_suffix(".jsonl.tmp")
            tmp.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in kept),
                           encoding="utf-8", newline="\n")
            os.replace(tmp, path)
    return stats


def _quote(text: str) -> str:
    """A passage inside a Markdown table cell: one line, pipes escaped."""
    return text.replace("|", "\\|").replace("\n", "<br>")


def review_list(passages: list[dict], out_dir: Path, title: str) -> str:
    """Markdown for a person: every record that needs review, Urdu beside English, number
    mismatches first, then glossary misses, then the rest in passage order. Nothing is changed."""
    by_id = {p["id"]: p for p in passages}
    records = [r for doc in dict.fromkeys(p["document"] for p in passages)
               for r in read_records(out_dir / f"{doc}.jsonl") if r["urdu_passage_id"] in by_id]
    todo = [r for r in records if r.get("needs_review") and not r.get("reviewed")]
    todo.sort(key=lambda r: (r["numbers_match"], not r.get("untranslated_lines"), r["glossary_ok"],
                             r["urdu_passage_id"]))
    first = sum(r.get("first_try", {}).get("numbers_match", r["numbers_match"]) for r in records)
    lines = [f"# {title}", "",
             f"{len(records)} translated passages: numbers match {sum(r['numbers_match'] for r in records)} "
             f"(first try {first}), glossary spellings kept {sum(r['glossary_ok'] for r in records)}. "
             f"**{len(todo)} need review**: {sum(not r['numbers_match'] for r in todo)} with a number "
             f"mismatch (listed first; held out of the corpus until reviewed), "
             f"{sum(1 for r in todo if r.get('untranslated_lines'))} with lines left in Urdu (next), "
             f"{sum(1 for r in todo if not r['glossary_ok'])} with a glossary spelling not used; all the others "
             "because they hold tables, doses, seed rates, sowing dates or pesticides.", "",
             "To accept a translation set `\"reviewed\": true` in its record in `ml/assistant-service/data/"
             "translations/<document>.jsonl`; to correct one, edit `english_text` there and then set it.", ""]
    for r in todo:
        p = by_id[r["urdu_passage_id"]]
        flags = []
        if not r["numbers_match"]:
            d = r["number_details"]
            flags.append("**numbers differ**" + (f" - missing: {'; '.join(d['missing'])}" if d["missing"] else "")
                         + (f" - extra: {'; '.join(d['extra'])}" if d["extra"] else ""))
        if r.get("untranslated_lines"):
            flags.append(f"**{r['untranslated_lines']} line(s) left in Urdu**")
        if not r["glossary_ok"]:
            flags.append("spelling not used: " + ", ".join(r.get("glossary_missing") or []))
        lines += [f"## {r['urdu_passage_id']} (page {r['page']})", "",
                  f"Model `{r['model']}`. " + ("; ".join(flags) if flags else "Numbers match.")
                  + (f" Heading: {r['section_en']}." if r.get("section_en") else ""), "",
                  "| Urdu | English |", "| --- | --- |",
                  f"| <div dir=\"rtl\">{_quote(p['content'])}</div> | {_quote(r['english_text'])} |", ""]
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Translate the Urdu passages into English (offline).")
    ap.add_argument("--documents", nargs="+", metavar="SLUG", help="only these documents (default: all)")
    ap.add_argument("--passages", nargs="+", metavar="ID", help="only these passage ids")
    ap.add_argument("--limit", type=int, help="translate at most this many passages")
    ap.add_argument("--chain", help="provider:model links (default: ASSISTANT_TRANSLATE_CHAIN)")
    ap.add_argument("--out", type=Path, default=OUT_DIR, help="folder of the records")
    ap.add_argument("--pause", type=float, default=4.0, help="seconds between calls (free tiers limit calls a minute)")
    ap.add_argument("--dry-run", action="store_true", help="list what would be translated; no call")
    ap.add_argument("--recheck", action="store_true",
                    help="score the saved records again with the present checker and glossary; no call")
    ap.add_argument("--review-list", type=Path, metavar="FILE.md",
                    help="write the review list of the selected documents' records instead; no call")
    args = ap.parse_args(argv)
    if args.chain:
        config.ASSISTANT_TRANSLATE_CHAIN = args.chain

    passages = read_passages()
    unknown = [d for d in args.documents or [] if d not in {p["document"] for p in passages}]
    if unknown:
        ap.error("no Urdu passages in: " + ", ".join(unknown))
    if args.documents:
        passages = [p for p in passages if p["document"] in args.documents]
    if args.passages:
        passages = [p for p in passages if p["id"] in args.passages]
    passages = by_value(passages)
    if args.recheck:
        stats = recheck(passages, args.out)
        print("rechecked: " + ("  ".join(f"{k}: {v}" for k, v in stats.items()) or "no change"))
        return 0
    if args.review_list:
        docs = ", ".join(dict.fromkeys(p["document"] for p in passages)) if args.documents else "all documents"
        args.review_list.write_text(review_list(passages, args.out, f"Translation review list: {docs}") + "\n",
                                    encoding="utf-8", newline="\n")
        print(f"wrote {args.review_list}")
        return 0
    todo = pending(passages, args.out)
    print(f"{len(passages)} Urdu passages, {len(passages) - len(todo)} already translated, {len(todo)} to do")
    if args.limit is not None:
        todo = todo[:args.limit]
    if args.dry_run:
        for p in todo:
            print(f"  {p['id']}  p.{p['page_start']}  {len(p['content'])} chars"
                  f"{'  review' if needs_review(p['content']) else ''}  glossary: {len(glossary_for(p))}")
        return 0
    if llm.provider() != "fake" and not config.ASSISTANT_TRANSLATE_CHAIN:
        ap.error("set ASSISTANT_TRANSLATE_CHAIN or pass --chain")

    stats: Counter = Counter()
    code = 0
    with Translator(pause=0.0 if llm.provider() == "fake" else args.pause) as tr:
        for n, p in enumerate(todo, start=1):
            try:
                record = translate_passage(p, tr)
            except QuotaGone as err:
                print(f"quota used up, stopping at {p['id']}: {err}")
                code = EXIT_QUOTA
                break
            except llm.LlmError as err:
                print(f"  {p['id']}: failed, not saved ({err})")
                stats["failed"] += 1
                if err.code == "LLM_NOT_CONFIGURED" or "misconfigured" in str(err):
                    code = 1
                    break
                continue
            if record is None:
                print(f"  {p['id']}: cut off twice, not saved")
                stats["cut off"] += 1
                continue
            save_record(args.out / f"{p['document']}.jsonl", record)
            stats["saved"] += 1
            stats["numbers match, first try"] += record["first_try"]["numbers_match"]
            stats["numbers match"] += record["numbers_match"]
            stats["glossary ok"] += record["glossary_ok"]
            stats["needs review"] += record["needs_review"]
            stats["lines left in Urdu"] += record["untranslated_lines"] > 0
            print(f"  [{n}/{len(todo)}] {p['id']}  {record['model']}  numbers "
                  f"{'ok' if record['numbers_match'] else 'MISMATCH'}"
                  f"{'' if record['glossary_ok'] else '  glossary: ' + ', '.join(record['glossary_missing'])}", flush=True)
        print("  ".join(f"{k}: {v}" for k, v in stats.items()) or "nothing saved")
        print(f"calls: {tr.calls}  HTTP errors: {dict(tr.http_errors) or 'none'}")
    return code


if __name__ == "__main__":
    sys.exit(main())
