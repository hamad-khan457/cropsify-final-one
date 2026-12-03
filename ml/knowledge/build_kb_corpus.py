"""Builds the AI assistant's knowledge-base corpus (SRS M9 FE-4) from the source documents.

    ml/agentic Ai/knowledge/*.pdf, *.csv     (listed in kb_sources.json)
      -> ml/assistant-service/data/knowledge_base/documents.json   one record per source
      -> ml/assistant-service/data/knowledge_base/chunks.jsonl     the searchable passages
      -> ml/assistant-service/data/knowledge_base/COVERAGE.md      what is in, what is not, and why

The agro service loads the two data files into agro_kb (scripts/load_knowledge_base.py)
and searches them (POST /api/v1/kb/search).

Where a page's text comes from, in order:
  1. a transcript in ml/knowledge/kb_ocr/<slug>/p0001.md (page 1), if one exists -
     written by reading the scan page by page, or split out of a checked Gemini
     conversion by import_gemini_ocr.py (which lists the conversions it refused);
  2. the PDF's own text layer, if it is real text.
Anything else is left out and listed in COVERAGE.md with its reason. Two reasons occur:
  image   - a scan with no text layer;
  garbled - a text layer that does not spell the words: InPage-style Urdu fonts map their
            glyphs to private-use or Latin-1 code points, so "extracting" them yields
            symbols such as "µ n ‚]æ]…" that no search can match.
A page is never guessed at. The search can only cite what this file put in.

Every chunk carries its document slug and page range, so an answer can say where it came
from. Chunk ids are "<slug>:<seq>"; content_hash changes when the text does.

English twins (docs/assistant-contracts.md sections 3-4): a Urdu passage translated
offline (ml/assistant-service/scripts/translate_kb.py writes
ml/assistant-service/data/translations/<slug>.jsonl) gets a second record right after it,
id "<slug>:<seq>~en", lang "en", with the original's document, seq, pages and crops - a
citation of a twin is a citation of the original page. Every record carries
twin_group_id (the original's id), is_translation, translation_model, verified and topics.
A translation whose numbers do not match the Urdu is held back until a person reviews it.

Topics (contracts section 6) are tagged by keyword rules on each passage's headings, or
its first lines where they name none (ml/assistant-service/app/services/kb_topics.py);
a twin gets its original's. --topic-table prints the crop x topic passage counts.

Pest-control rows keep their chemical status in the text itself: a chemical the source
names but nobody has checked against Pakistan's registrations is said to be unchecked,
and a blocked one is said to be blocked - so an LLM reading the passage cannot lift a
spray recommendation out of it without the warning.

Run from the repo root after changing a source, kb_sources.json or a transcript:

    python ml/knowledge/build_kb_corpus.py

Needs PyMuPDF (pip install pymupdf) - a build-time tool only; no service depends on it.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import re
import statistics
import sys
import unicodedata
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path

import pymupdf

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
# Topic tags come from the assistant's own rules (app/services/kb_topics.py, pure Python over
# data/glossary.json), so the build and the search tag alike.
sys.path.insert(0, str(ROOT / "ml" / "assistant-service"))
from app.services import kb_topics  # noqa: E402
SOURCES = HERE / "kb_sources.json"
SRC_DIR = ROOT / "ml" / "agentic Ai" / "knowledge"
# Sources with no readable page (scans, glyph-coded Urdu) are kept apart in this subfolder
# until they have transcripts in kb_ocr/; a file is looked for in both places.
NEEDS_OCR = "needs_ocr"
OCR_DIR = HERE / "kb_ocr"
OUT_DIR = ROOT / "ml" / "assistant-service" / "data" / "knowledge_base"
CROPS_PATH = ROOT / "ml" / "assistant-service" / "data" / "crops.json"
# The agro service's reference data, copied in as passages (kb_sources.json "datasets").
AGRO_DIR = ROOT / "cropsify-agro-service" / "data"
# English translations of Urdu passages (contract section 3); absent = no twins.
TRANSLATIONS_DIR = ROOT / "ml" / "assistant-service" / "data" / "translations"
TWIN_SUFFIX = "~en"

TARGET_CHARS = 1100      # a chunk is flushed once it reaches this ...
MAX_CHARS = 1800         # ... and a paragraph longer than this is split at sentences
MIN_TAIL_CHARS = 250     # a last chunk shorter than this joins the one before it
MIN_PAGE_LETTERS = 40    # fewer letters than this: the page is a picture

# Words that name a crop in text. Values are agro_kb crop ids; each entry is a regex,
# matched as a whole word, case-insensitive. Left out on purpose, because they tag the
# wrong crop more often than the right one:
#   "IRRI"  - in Punjab's statistics it means *irrigated*, not the rice institute;
#   "جو"    - barley, but also the everyday Urdu "which/that";
#   "گنا"   - sugarcane, but also "-fold" (دو گنا, double).
# "gram" is chickpea except after a number ("10 gram per kg"), which is stripped first;
# "مونگ" is mung except in "مونگ پھلی" (groundnut).
CROP_ALIASES = {
    "wheat": ["wheat", "گندم"],
    "rice_basmati": ["rice", "paddy", "basmati", "دھان", "چاول"],
    "rice_coarse": ["rice", "paddy", "دھان", "چاول"],
    "maize": ["maize", "corn", "مکئی"],
    "cotton": ["cotton", "کپاس"],
    "sugarcane": ["sugarcane", "کماد", "گنے"],
    "chickpea": ["chickpea", "gram", "چنا", "چنے"],
    "lentil": ["lentil", "masoor", "مسور"],
    "mungbean": ["mungbean", "mung", "moong", r"مونگ(?!\s*پھلی)"],
    "mustard_rapeseed": ["mustard", "rapeseed", "canola", "raya", "sarson", "toria", "سرسوں", "رایا", "کینولا"],
    "sunflower": ["sunflower", r"سورج\s*مکھی"],
    "groundnut": ["groundnut", "peanut", r"مونگ\s*پھلی"],
    "potato": ["potato", "potatoes", "آلو"],
    "onion": ["onion", "onions", "پیاز"],
    "tomato": ["tomato", "tomatoes", "ٹماٹر"],
    "chilli": ["chilli", "chillies", "chilies", "chili", "مرچ"],
    "sorghum": ["sorghum", "jowar", "جوار"],
    "pearl_millet": ["millet", "bajra", "باجرہ"],
    "barley": ["barley"],
    "soybean": ["soybean", "soybeans", "soya", "سویابین", "سوئابین"],
    "berseem": ["berseem", "برسیم"],
}
GRAM_UNIT = re.compile(r"\d\s*grams?\b", re.IGNORECASE)
# The pest table's crop ids that are not agro_kb ids.
CSV_CROP_IDS = {"mustard": ["mustard_rapeseed"]}


# --------------------------------------------------------------------------- #
# Page text
# --------------------------------------------------------------------------- #

def page_quality(text: str, language: str) -> str:
    """'text', 'image' or 'garbled' - see the module docstring."""
    letters = [c for c in text if c.isalpha()]
    if len(letters) < MIN_PAGE_LETTERS:
        return "image"
    private = sum(0xE000 <= ord(c) <= 0xF8FF for c in text)
    odd_latin = sum(0x80 <= ord(c) <= 0x2FF for c in text)   # Ú ß ƒ Š ... glyph codes
    words = re.findall(r"[^\W\d_]+", text)
    single = sum(len(w) == 1 for w in words)
    if private > 0.05 * len(letters) or odd_latin > 0.05 * len(letters):
        return "garbled"
    if words and single / len(words) > 0.35:
        return "garbled"
    # An Urdu document whose page has (almost) no Urdu letters is a glyph-coded page,
    # however readable its stray English (emails, phone numbers) looks.
    if language == "ur" and sum("؀" <= c <= "ۿ" for c in letters) < 0.3 * len(letters):
        return "garbled"
    return "text"


@dataclass
class Block:
    text: str
    page: int
    heading: bool = False


def _clean(text: str) -> str:
    text = unicodedata.normalize("NFKC", text)
    text = re.sub(r"([a-z])-\n([a-z])", r"\1\2", text)       # re-join hyphenated words
    text = re.sub(r"[ \t ]+", " ", text)
    return "\n".join(line.strip() for line in text.splitlines()).strip()


def _line_key(line: str) -> str:
    return re.sub(r"\d+", "#", line.strip().lower())


def pdf_blocks(doc: pymupdf.Document, slug: str, language: str
               ) -> tuple[list[Block], dict[int, str], dict[str, int]]:
    """Text blocks of every usable page, the reason each unusable page was skipped, and
    how many pages came from each source."""
    pages: dict[int, list[tuple[str, float, bool]]] = {}
    skipped: dict[int, str] = {}
    used = Counter()
    sizes: list[float] = []

    for index, page in enumerate(doc, start=1):
        transcript = OCR_DIR / slug / f"p{index:04d}.md"
        if transcript.exists():
            body = transcript.read_text(encoding="utf-8").strip()
            # "[no text: blank page]" / "[no text: photo of ...]": transcribed, nothing to index.
            if re.fullmatch(r"\[no text[^\]]*\]", body):
                pages[index] = []
                used["ocr_no_text"] += 1
                continue
            if body:
                pages[index] = [(_clean(p), 0.0, False) for p in re.split(r"\n\s*\n", body) if p.strip()]
                used["ocr"] += 1
                continue
        quality = page_quality(page.get_text(), language)
        if quality != "text":
            skipped[index] = quality
            continue
        blocks = []
        for b in page.get_text("dict", sort=True)["blocks"]:
            if b.get("type") != 0:
                continue
            spans = [s for line in b["lines"] for s in line["spans"] if s["text"].strip()]
            if not spans:
                continue
            text = _clean("\n".join("".join(s["text"] for s in line["spans"]) for line in b["lines"]))
            if not text:
                continue
            size = max(s["size"] for s in spans)
            bold = all(s["flags"] & 16 for s in spans)
            sizes.extend(s["size"] for s in spans)
            blocks.append((text, size, bold))
        pages[index] = blocks
        used["text"] += 1

    # Running headers and footers: a short line, in a page's first or last two blocks,
    # repeated on half the pages or more. Only those positions - a table's row labels
    # (district names, say) repeat on every page too, and are content.
    def edges(blocks):
        return blocks[:2] + blocks[-2:] if len(blocks) > 4 else blocks

    counts = Counter()
    for blocks in pages.values():
        counts.update({_line_key(line) for text, _, _ in edges(blocks) for line in text.splitlines()})
    repeated = {k for k, n in counts.items()
                if len(pages) >= 3 and n >= max(3, len(pages) // 2) and len(k) < 120}

    body_size = statistics.median(sizes) if sizes else 0.0
    out: list[Block] = []
    for index in sorted(pages):
        blocks = pages[index]
        edge_ids = {id(b) for b in edges(blocks)}
        for block in blocks:
            text, size, bold = block
            lines = [l for l in text.splitlines()
                     if not (id(block) in edge_ids and _line_key(l) in repeated)
                     and not re.fullmatch(r"(page\s*)?\d{1,3}", l.strip(), re.I)]
            text = " ".join(lines).strip()
            if not text:
                continue
            # A heading is short, set larger or bold, and is not a label ("Note:") or
            # a unit line ("(Area in '000 hect)").
            heading = (len(text) <= 100 and body_size > 0 and (size >= body_size * 1.15 or bold)
                       and not text.endswith((".", ":")) and not text.startswith("(")
                       and sum(c.isalpha() for c in text) >= 4)
            out.append(Block(text, index, heading))
    return out, skipped, dict(used)


# --------------------------------------------------------------------------- #
# Chunking
# --------------------------------------------------------------------------- #

@dataclass
class Chunk:
    text: str
    page_start: int | None
    page_end: int | None
    section: str | None
    extra: dict = field(default_factory=dict)


def _sentences(text: str) -> list[str]:
    parts = re.split(r"(?<=[.!?۔])\s+", text)
    out, buf = [], ""
    for p in parts:
        if len(buf) + len(p) > MAX_CHARS and buf:
            out.append(buf)
            buf = ""
        buf = f"{buf} {p}".strip()
    if buf:
        out.append(buf)
    # A single "sentence" longer than the limit (a flattened table): cut at spaces.
    final = []
    for s in out:
        while len(s) > MAX_CHARS:
            cut = s.rfind(" ", 0, MAX_CHARS)
            cut = cut if cut > MAX_CHARS // 2 else MAX_CHARS
            final.append(s[:cut].strip())
            s = s[cut:].strip()
        if s:
            final.append(s)
    return final


def chunk_blocks(blocks: list[Block], patterns: dict[str, re.Pattern]) -> list[Chunk]:
    """Paragraphs into chunks of about TARGET_CHARS, never across a heading once a chunk
    has some body. Each chunk keeps its heading as `section`, and the crops the latest
    crop-naming heading was about (a manual's "RICE" chapter is about rice on every
    page, whether the page says so or not)."""
    chunks: list[Chunk] = []
    section: str | None = None
    context: set[str] = set()
    buf: list[str] = []
    first = last = None
    buf_section = None
    buf_context: set[str] = set()

    def flush():
        nonlocal buf, first, last
        if buf:
            chunks.append(Chunk("\n".join(buf), first, last, buf_section,
                                {"context_crops": sorted(buf_context)}))
        buf, first, last = [], None, None

    for b in blocks:
        if b.heading:
            if sum(map(len, buf)) >= MIN_TAIL_CHARS:
                flush()
            section = b.text
            named = crops_in(b.text, patterns)
            if named:
                context = named
            if not buf:
                buf_section, buf_context = section, set(context)
            continue
        for piece in (_sentences(b.text) if len(b.text) > MAX_CHARS else [b.text]):
            if buf and sum(map(len, buf)) + len(piece) > MAX_CHARS:
                flush()
            if not buf:
                buf_section, buf_context = section, set(context)
                first = b.page
            buf.append(piece)
            last = b.page
            if sum(map(len, buf)) >= TARGET_CHARS:
                flush()
    flush()

    if len(chunks) >= 2 and len(chunks[-1].text) < MIN_TAIL_CHARS:
        tail = chunks.pop()
        prev = chunks[-1]
        prev.text = f"{prev.text}\n{tail.text}"
        prev.page_end = tail.page_end
    return chunks


# --------------------------------------------------------------------------- #
# The pest-control table
# --------------------------------------------------------------------------- #

def _v(row: dict, key: str) -> str:
    return (row.get(key) or "").strip()


def table_chunks(path: Path) -> list[Chunk]:
    chunks = []
    with path.open(encoding="utf-8-sig", newline="") as fh:
        for row in csv.DictReader(fh):
            name = _v(row, "standard_name") or _v(row, "name_on_kp_portal")
            crop = _v(row, "kp_crop_name") or _v(row, "crop_id")
            lines = [f"{name} ({_v(row, 'category').lower()}) on {crop}."]
            if _v(row, "causal_agent_or_species"):
                lines.append(f"Cause: {_v(row, 'causal_agent_or_species')}.")
            for key, label in [("symptoms_damage", "Symptoms and damage"),
                               ("etl", "Action threshold"),
                               ("cultural_control", "Cultural control"),
                               ("biological_control", "Biological control")]:
                if _v(row, key):
                    lines.append(f"{label}: {_v(row, key)}")

            status = _v(row, "chemical_status")
            if _v(row, "chemical_control_text"):
                lines.append(f"Chemical control as the source states it: {_v(row, 'chemical_control_text')}")
            if _v(row, "chemicals_blocked_do_not_recommend"):
                lines.append("BLOCKED - do not recommend (banned or not registered in Pakistan): "
                             f"{_v(row, 'chemicals_blocked_do_not_recommend')}.")
            if status == "check":
                names = _v(row, "chemicals_to_check") or _v(row, "chemicals_found")
                lines.append("NOT VERIFIED for this crop in Pakistan - check registration before advising"
                             + (f": {names}." if names else "."))
            if status == "listed" and _v(row, "chemicals_listed"):
                lines.append(f"On the Punjab recommended list for this crop: {_v(row, 'chemicals_listed')}.")
            lines.append("Doses are not given here: apply only registered products at the label dose "
                         "and observe the pre-harvest interval.")
            if _v(row, "review_flags"):
                lines.append(f"Data note: {_v(row, 'review_flags')}.")

            raw_ids = [c for c in _v(row, "crop_id").split("|") if c]
            crops = sorted({cid for c in raw_ids for cid in CSV_CROP_IDS.get(c, [c])})
            chunks.append(Chunk(
                text="\n".join(lines), page_start=None, page_end=None,
                section=f"{crop}: {name}",
                extra={"record_id": _v(row, "record_id"), "crops": crops,
                       "chemical_status": status or None,
                       "source_urls": [u.strip() for u in re.split(r"\s;\s|;\s", _v(row, "content_sources")) if u.strip()],
                       "content_source_type": _v(row, "content_source_type") or None}))
    return chunks


# --------------------------------------------------------------------------- #
# The agro service's reference datasets
# --------------------------------------------------------------------------- #
# The crop-recommendation service keeps structured reference data (crop calendars,
# climate and water needs, agro-ecological zones, rotations) in cropsify-agro-service/
# data/*.json. The assistant may not read that service's database, so the build copies
# the data in as passages: plain English, one per crop or zone, with the crop's Urdu
# name, so a question in either language finds it. Numbers are copied, never computed.

MONTHS = ["", "January", "February", "March", "April", "May", "June", "July", "August",
          "September", "October", "November", "December"]
RATINGS = [("primary", "Main growing areas"), ("suitable", "Also suitable"),
           ("marginal", "Marginal (possible with care)"), ("not_recommended", "Not recommended")]
VERDICTS = [("beneficial", "Good to follow with"), ("discouraged", "Better avoided"),
            ("blocked", "Do not follow with")]


def _load_agro(data_dir: Path, name: str) -> dict:
    return json.loads((data_dir / f"{name}.json").read_text(encoding="utf-8"))


def _span(rng: dict, unit: str) -> str:
    lo, hi = rng.get("min"), rng.get("max")
    return f"{lo}{unit}" if lo == hi or hi is None else f"{lo}-{hi}{unit}"


def _crop_names(data_dir: Path) -> dict[str, dict]:
    return {c["id"]: c for c in _load_agro(data_dir, "crops")["crops"]}


def _named(crops: dict, crop_id: str) -> str:
    c = crops.get(crop_id)
    return f"{c['name_en']} ({c['name_ur']})" if c else crop_id.replace("_", " ")


def calendar_chunks(data_dir: Path) -> list[Chunk]:
    crops = _crop_names(data_dir)
    by_crop: dict[str, list[dict]] = {}
    for e in _load_agro(data_dir, "crop_calendar")["entries"]:
        by_crop.setdefault(e["crop_id"], []).append(e)
    chunks = []
    for crop_id, entries in by_crop.items():
        c = crops[crop_id]
        lines = [f"{_named(crops, crop_id)} sowing time and harvest time in Pakistan, by province "
                 f"(crop calendar; season: {c['season']}). When to sow, plant and harvest {c['name_en'].lower()}:"]
        for e in entries:
            where = e["province"] + (f", {e['variant']}" if e.get("variant") else "")
            g = e["growth"]
            lines.append(f"- {where}: sow {e['sowing']['label']}; the crop grows {MONTHS[g['start_month']]} "
                         f"to {MONTHS[g['end_month']]}; harvest {e['harvest']['label']}.")
        lines.append("Source: Pakistan Meteorological Department, National Agromet Centre, seasonal crop "
                     "calendars, checked against provincial agriculture departments. These are the full "
                     "provincial windows; a production plan may name a narrower best window.")
        chunks.append(Chunk(text="\n".join(lines), page_start=None, page_end=None,
                            section=f"{c['name_en']}: sowing and harvest calendar",
                            extra={"crops": [crop_id], "dataset": "crop_calendar"}))
    return chunks


def requirement_chunks(data_dir: Path) -> list[Chunk]:
    chunks = []
    for c in _load_agro(data_dir, "crops")["crops"]:
        t, st = c["temperature_c"], c["stage_days"]
        ky = c["yield_response_factor_ky"]
        lines = [
            f"{c['name_en']} ({c['name_ur']}, {c['scientific_name']}): weather, climate, water and soil "
            f"needs. A {c['category']} crop of the {c['season']} season.",
            f"Temperature and weather: grows best at {t['optimum_min']:g}-{t['optimum_max']:g} °C; growth "
            f"stops below {t['base']:g} °C; the crop is damaged below {t['absolute_min']:g} °C or above "
            f"{t['absolute_max']:g} °C.",
            f"Growing period: about {c['total_growing_period_days']['typical']} days "
            f"({_span(c['total_growing_period_days'], ' days')}): initial stage about "
            f"{st['initial']['typical']} days, development {st['development']['typical']}, mid-season "
            f"{st['mid_season']['typical']}, late season {st['late_season']['typical']}.",
            f"Water: needs {_span(c['water_requirement_mm'], ' mm')} of water over the season. Roots reach "
            f"{_span(c['rooting_depth_m'], ' m')}. Irrigate before about {round(c['depletion_fraction_p'] * 100)}% "
            f"of the water the root zone can hold is used up. Crop coefficient (Kc): {c['kc']['initial']:g} at "
            f"the start, {c['kc']['mid']:g} at mid-season, {c['kc']['end']:g} at the end. Yield response to "
            f"water shortage (Ky) {ky:g}: "
            + ("yield falls faster than the water deficit, so avoid stress." if ky > 1
               else "fairly tolerant of short water shortage."),
            f"Soil: pH {_span(c['soil_ph'], '')}; best on {', '.join(c['soil_texture_preferred'])} soils; yield "
            f"starts to fall when soil salinity exceeds EC {c['salinity_threshold_ec_ds_m']:g} dS/m.",
        ]
        if c.get("notes"):
            lines.append(f"Note: {c['notes']}")
        lines.append("Source: FAO Irrigation and Drainage Paper 56 and FAO crop information sheets; "
                     "typical values for the plains of Pakistan.")
        chunks.append(Chunk(text="\n".join(lines), page_start=None, page_end=None,
                            section=f"{c['name_en']}: climate, water and soil needs",
                            extra={"crops": [c["id"]], "dataset": "crops"}))
    return chunks


def zone_chunks(data_dir: Path) -> list[Chunk]:
    crops = _crop_names(data_dir)
    names = lambda ids: ", ".join(_named(crops, i) for i in ids)  # noqa: E731
    # A zone passage is about a place: it carries no crop tag, or the crop boost would lift
    # every zone that lists wheat above the wheat production plan for any wheat question.
    chunks = []
    for z in _load_agro(data_dir, "zones_national")["zones"]:
        t = z["temperature_c"]
        lines = [f"Agro-ecological zone {z['id']} of Pakistan: {z['name']} ({', '.join(z['provinces'])}).",
                 f"Districts: {', '.join(z['districts'])}.",
                 f"Climate: {z['climate']}. Annual rainfall {_span(z['annual_rainfall_mm'], ' mm')}; "
                 f"summer maximum about {t['summer_max']} °C, winter minimum about {t['winter_min']} °C.",
                 f"Soils: {', '.join(z['dominant_soils'])}. Irrigation: {z['irrigation']}.",
                 f"Problems: {', '.join(z['constraints'])}.",
                 f"Main crops: {names(z['dominant_crops'])}. Suitable crops: {names(z['suitable_crops'])}.",
                 "Source: PARC agro-ecological regions of Pakistan (FAO GAEZ layer)."]
        chunks.append(Chunk(text="\n".join(lines), page_start=None, page_end=None,
                            section=f"Zone {z['id']}: {z['name']}",
                            extra={"crops": [], "dataset": "zones_national"}))
    for z in _load_agro(data_dir, "zones_punjab")["zones"]:
        t = z["temperature_c"]
        soil = ", ".join(f"{k} {v}%" for k, v in z["soil_texture"].items())
        lines = [f"Punjab agro-ecological zone {z['roman']}: {z['name']}.",
                 f"Districts (indicative): {', '.join(z['districts'])}.",
                 f"Annual rainfall about {z['annual_rainfall_mm']} mm; summer (kharif) maximum about "
                 f"{t['kharif_max']} °C, winter (rabi) maximum about {t['rabi_max']} °C.",
                 f"Soil: mostly {z['dominant_soil']} ({soil}).",
                 f"Main crops: {names(z['dominant_crops'])}. Suitable crops: {names(z['suitable_crops'])}.",
                 "Source: FAO and University of Agriculture Faisalabad, Agro-ecological zones of Punjab (2019)."]
        chunks.append(Chunk(text="\n".join(lines), page_start=None, page_end=None,
                            section=f"Punjab zone {z['roman']}: {z['name']}",
                            extra={"crops": [], "dataset": "zones_punjab"}))
    by_crop: dict[str, list[dict]] = {}
    for s in _load_agro(data_dir, "zone_crop_suitability")["suitability"]:
        by_crop.setdefault(s["crop_id"], []).append(s)
    for crop_id, rows in by_crop.items():
        lines = [f"Where {_named(crops, crop_id)} grows best in Pakistan: which zones and districts suit it."]
        for rating, label in RATINGS:
            hits = [r for r in rows if r["rating"] == rating]
            if not hits:
                continue
            if rating in ("primary", "suitable"):
                lines.append(f"{label}: " + ", ".join(f"{r['zone_name']} ({r['zone_id']})" for r in hits) + ".")
            else:   # say what holds the crop back there; the positive reasons add nothing
                lines.append(f"{label}: " + "; ".join(
                    f"{r['zone_name']} ({r['zone_id']}) - " + (", ".join(
                        x for x in r["reasons"] if not x.startswith("listed") and "is a preferred" not in x)
                        or "not a usual crop of the zone") for r in hits) + ".")
        lines.append("Source: Cropsify zone-crop suitability screen, built from the PARC and Punjab "
                     "agro-ecological zones and FAO crop needs.")
        chunks.append(Chunk(text="\n".join(lines), page_start=None, page_end=None,
                            section=f"{crops[crop_id]['name_en']}: suitable zones",
                            extra={"crops": [crop_id], "dataset": "zone_crop_suitability"}))
    return chunks


def rotation_chunks(data_dir: Path) -> list[Chunk]:
    crops = _crop_names(data_dir)
    by_prev: dict[str, list[dict]] = {}
    for r in _load_agro(data_dir, "rotation_rules")["rules"]:
        by_prev.setdefault(r["previous_crop_id"], []).append(r)
    chunks = []
    for prev, rules in by_prev.items():
        lines = [f"Crop rotation after {_named(crops, prev)}: which crop to sow next on the same field."]
        for verdict, label in VERDICTS:
            for r in (r for r in rules if r["verdict"] == verdict):
                lines.append(f"{label} {_named(crops, r['next_crop_id'])}: {r['reason']}.")
        lines.append("NOT VERIFIED: these are Cropsify starter rotation rules, not yet checked against "
                     "PARC crop-rotation guidance.")
        chunks.append(Chunk(text="\n".join(lines), page_start=None, page_end=None,
                            section=f"{crops[prev]['name_en']}: crop rotation",
                            extra={"crops": sorted({prev, *(r["next_crop_id"] for r in rules)}),
                                   "dataset": "rotation_rules"}))
    return chunks


def key_fact_chunks(data_dir: Path) -> list[Chunk]:
    """English key facts from the Urdu production plans (pb_key_facts.json, kept here)."""
    chunks = []
    for p in json.loads((data_dir / "pb_key_facts.json").read_text(encoding="utf-8"))["passages"]:
        chunks.append(Chunk(text=p["topic_ur"] + "\n" + p["text"], page_start=None, page_end=None,
                            section=f"{p['crop'].replace('_', ' ').capitalize()}: {p['topic']}",
                            extra={"crops": [p["crop"]], "summarises": p["source"], "pages": p["pages"]}))
    return chunks


DATASET_BUILDERS = {"crop_calendar": calendar_chunks, "crops": requirement_chunks,
                    "zones": zone_chunks, "rotation_rules": rotation_chunks, "key_facts": key_fact_chunks}


# --------------------------------------------------------------------------- #
# Tagging and output
# --------------------------------------------------------------------------- #

def crop_patterns() -> dict[str, re.Pattern]:
    crops = json.loads(CROPS_PATH.read_text(encoding="utf-8"))["crops"]
    known = {c["id"] for c in crops}
    unknown = set(CROP_ALIASES) - known
    if unknown:
        sys.exit(f"CROP_ALIASES names crop ids agro_kb does not have: {sorted(unknown)}")
    patterns = {}
    for crop_id, words in CROP_ALIASES.items():
        alts = "|".join(sorted(words, key=len, reverse=True))
        # \b does not work around Urdu letters; use explicit non-letter guards instead.
        patterns[crop_id] = re.compile(rf"(?<![^\W\d_])(?:{alts})(?![^\W\d_])", re.IGNORECASE)
    return patterns


def crops_in(text: str, patterns: dict[str, re.Pattern]) -> set[str]:
    text = GRAM_UNIT.sub(" ", text)
    return {cid for cid, rx in patterns.items() if rx.search(text)}


def language_of(text: str) -> str:
    letters = [c for c in text if c.isalpha()]
    urdu = sum("؀" <= c <= "ۿ" for c in letters)
    return "ur" if letters and urdu / len(letters) > 0.3 else "en"


def page_ranges(pages: list[int]) -> str:
    out, start, prev = [], None, None
    for p in sorted(pages):
        if start is None:
            start = prev = p
        elif p == prev + 1:
            prev = p
        else:
            out.append(f"{start}" if start == prev else f"{start}-{prev}")
            start = prev = p
    if start is not None:
        out.append(f"{start}" if start == prev else f"{start}-{prev}")
    return ", ".join(out)


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for block in iter(lambda: fh.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def content_hash(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()[:16]


def read_translations(folder: Path) -> dict[str, dict]:
    """Urdu passage id -> its translation record, from every *.jsonl in the folder (none if absent)."""
    found: dict[str, dict] = {}
    if not folder.is_dir():
        return found
    for path in sorted(folder.glob("*.jsonl")):
        with path.open(encoding="utf-8") as fh:
            for n, line in enumerate(fh, start=1):
                if not line.strip():
                    continue
                rec = json.loads(line)
                pid = rec.get("urdu_passage_id")
                if not pid:
                    sys.exit(f"{path.name} line {n}: no urdu_passage_id")
                if pid in found:
                    sys.exit(f"{path.name} line {n}: a second translation of {pid}")
                found[pid] = rec
    return found


def twin_section(rec: dict, original: dict) -> str | None:
    """The twin's heading: an English one from the record if it has one, else the original's
    heading when that is English already; a Urdu heading is not copied into an English row."""
    if rec.get("section_en"):
        return rec["section_en"].strip()
    section = original["section"]
    return section if section and language_of(section) == "en" else None


def with_twins(records: list[dict], translations: dict[str, dict]) -> tuple[list[dict], dict]:
    """The records with the twin fields, each translated Urdu passage followed by its English twin.

    Held back (and counted): a translation whose numbers do not match the Urdu and that no
    person has reviewed (`numbers_match` false and `reviewed` not true) - a wrong dose or
    date in English is worse than no English; one whose passage is gone, is not Urdu, is in
    another document, or whose content_hash (required) is not the Urdu text's any more; and
    an empty one.

    Every passage gets its topics (kb_topics.passage_topics, from its headings); a twin
    gets its original's, so the two rows of a group always agree.
    """
    stats = {"twins": 0, "reviewed": 0, "numbers_held": 0, "stale": [], "urdu": 0}
    by_id = {r["id"]: r for r in records}
    for pid, rec in translations.items():
        original = by_id.get(pid)
        if (original is None or original["lang"] != "ur" or rec.get("doc_id") != original["document"]
                or rec.get("content_hash") != original["content_hash"]):
            stats["stale"].append(pid)
    stale = set(stats["stale"])
    out = []
    for r in records:
        topics = kb_topics.passage_topics(r["section"], r["content"])
        out.append({**r, "twin_group_id": r["id"], "is_translation": False, "translation_model": None,
                    "verified": False, "topics": topics})
        if r["lang"] == "ur":
            stats["urdu"] += 1
        rec = translations.get(r["id"])
        if rec is None or r["id"] in stale:
            continue
        english = (rec.get("english_text") or "").strip()
        reviewed = rec.get("reviewed") is True
        if not english:
            stats["stale"].append(r["id"])
            continue
        if rec.get("numbers_match") is not True and not reviewed:
            stats["numbers_held"] += 1
            continue
        out.append({
            "id": r["id"] + TWIN_SUFFIX,
            "document": r["document"],
            "seq": r["seq"],
            "page_start": r["page_start"],
            "page_end": r["page_end"],
            "section": twin_section(rec, r),
            "lang": "en",
            "crops": r["crops"],
            "content": english,
            "content_hash": content_hash(english),
            "meta": dict(r["meta"]),
            "twin_group_id": r["id"],
            "is_translation": True,
            "translation_model": rec.get("model"),
            "verified": reviewed,
            "topics": topics,
        })
        stats["twins"] += 1
        stats["reviewed"] += reviewed
    stats["stale"].sort()
    return out, stats


DOC_FIELDS = ("slug", "title", "title_ur", "publisher", "country", "region", "language",
              "edition", "doc_type", "crops", "metadata_from", "skip_reason")


REASONS = ("image", "garbled", "excluded")


def build(src_dir: Path, out_dir: Path,
          translations_dir: Path = TRANSLATIONS_DIR) -> tuple[list[dict], list[dict]]:
    sources = json.loads(SOURCES.read_text(encoding="utf-8"))
    patterns = crop_patterns()
    entries = sources["documents"] + sources["tables"] + sources.get("datasets", [])
    slugs = [d["slug"] for d in entries]
    if len(slugs) != len(set(slugs)):
        sys.exit("kb_sources.json: duplicate slug")

    documents, records, report = [], [], []
    for entry in entries:
        dataset = entry.get("builder")
        data_dir = HERE if entry.get("dir") == "knowledge" else AGRO_DIR
        path = (data_dir if dataset else src_dir) / entry["file"]
        if not path.exists() and not dataset:
            path = src_dir / NEEDS_OCR / entry["file"]
        if not path.exists():
            sys.exit(f"{entry['slug']}: missing source file {path}")
        is_table = dataset is not None or path.suffix.lower() == ".csv"
        if dataset:
            chunks, skipped, used, total = DATASET_BUILDERS[dataset](data_dir), {}, {"dataset": 1}, None
        elif entry.get("index", True) is False:
            with pymupdf.open(path) as doc:
                total = doc.page_count
            chunks, used = [], {}
            skipped = {p: "excluded" for p in range(1, total + 1)}
        elif is_table:
            chunks, skipped, used, total = table_chunks(path), {}, {"table": 1}, None
        else:
            with pymupdf.open(path) as doc:
                blocks, skipped, used = pdf_blocks(doc, entry["slug"], entry["language"])
                total = doc.page_count
            chunks = chunk_blocks(blocks, patterns)

        doc_crops = entry.get("crops") or []
        for seq, ch in enumerate(chunks, start=1):
            if is_table:
                # A row is about its own crop; the text may name others in passing
                # ("avoid planting next to infested cotton").
                crops = sorted(set(ch.extra.pop("crops")))
            else:
                crops = sorted(set(doc_crops) | set(ch.extra.pop("context_crops"))
                               | crops_in(ch.text, patterns))
            text = ch.text.strip()
            records.append({
                "id": f"{entry['slug']}:{seq:04d}",
                "document": entry["slug"],
                "seq": seq,
                "page_start": ch.page_start,
                "page_end": ch.page_end,
                "section": ch.section,
                "lang": language_of(text),
                "crops": crops,
                "content": text,
                "content_hash": content_hash(text),
                "meta": ch.extra,
            })

        indexed = (total - len(skipped)) if total is not None else None
        documents.append({
            **{k: entry.get(k) for k in DOC_FIELDS},
            "source_file": entry["file"],
            "sha256": sha256(path),
            "pages_total": total,
            "pages_indexed": indexed,
            "pages_from": used,
            "pages_missing": {reason: page_ranges([p for p, r in skipped.items() if r == reason])
                              for reason in REASONS if reason in skipped.values()},
            "chunks": len(chunks),
        })
        report.append((entry, total, indexed, skipped, len(chunks)))

    originals = records
    records, twins = with_twins(records, read_translations(translations_dir))

    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "documents.json").write_text(json.dumps(
        {"generated_by": "ml/knowledge/build_kb_corpus.py", "documents": documents},
        ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    with (out_dir / "chunks.jsonl").open("w", encoding="utf-8", newline="\n") as fh:
        for r in records:
            fh.write(json.dumps(r, ensure_ascii=False) + "\n")
    (out_dir / "COVERAGE.md").write_text(coverage(report, originals, twins), encoding="utf-8", newline="\n")

    pages = sum(r[1] or 0 for r in report)
    got = sum(r[2] or 0 for r in report)
    print(f"{len(documents)} sources, {len(originals)} chunks + {twins['twins']} English twins; "
          f"{got}/{pages} PDF pages indexed ({got / pages:.0%}) -> {out_dir}")
    return documents, records


def coverage(report, records, twins: dict | None = None) -> str:
    lines = [
        "# Knowledge base coverage",
        "",
        "Generated by `ml/knowledge/build_kb_corpus.py` - do not edit by hand.",
        "",
        "A page is **missing** when it has no usable text: *image* is a scan with no text layer,",
        "*garbled* is an InPage-style Urdu font whose text layer does not spell the words. Both",
        "need a transcript in `ml/knowledge/kb_ocr/<slug>/p0001.md` before they can be searched.",
        "*excluded* is a source left out on purpose; its reason is listed below the table.",
        "",
        "| Source | Lang | Country | Pages | Indexed | Missing | Chunks |",
        "|---|---|---|---|---|---|---|",
    ]
    pages_total = pages_in = 0
    for entry, total, indexed, skipped, n in report:
        if total is None:
            pages_col, idx_col, miss = "table", "all rows", ""
        else:
            pages_total += total
            pages_in += indexed
            pages_col, idx_col = str(total), str(indexed)
            miss = "; ".join(f"{reason} {page_ranges([p for p, r in skipped.items() if r == reason])}"
                             for reason in REASONS if reason in skipped.values())
        lines.append(f"| `{entry['slug']}` {entry['title']} | {entry['language']} | {entry['country']} "
                     f"| {pages_col} | {idx_col} | {miss} | {n} |")
    excluded = [(e["slug"], e["skip_reason"]) for e, *_ in report if e.get("skip_reason")]
    if excluded:
        lines += ["", "**Excluded on purpose:**", ""] + [f"- `{s}`: {why}" for s, why in excluded]
    by_lang = Counter(r["lang"] for r in records)
    lines += ["", f"**PDF pages indexed: {pages_in} of {pages_total} ({pages_in / pages_total:.0%}).** "
              f"Chunks: {len(records)} ({', '.join(f'{k} {v}' for k, v in sorted(by_lang.items()))}).", ""]
    if twins is not None:
        held = []
        if twins["numbers_held"]:
            held.append(f"{twins['numbers_held']} held back because their numbers do not match the Urdu "
                        "(emitted once a person marks them reviewed)")
        if twins["stale"]:
            held.append(f"{len(twins['stale'])} ignored because their passage changed or is gone: "
                        + ", ".join(f"`{i}`" for i in twins["stale"][:10])
                        + (" ..." if len(twins["stale"]) > 10 else ""))
        lines += [f"**English twins:** {twins['twins']} of {twins['urdu']} Urdu passages have an English "
                  f"translation in the build ({twins['reviewed']} reviewed by a person)"
                  + (f"; {'; '.join(held)}" if held else "") + ".", ""]
    return "\n".join(lines)


def topic_table(records: list[dict], documents: list[dict], countries=("PK", "ZZ")) -> str:
    """Markdown: for each crop, how many passages carry each topic - original passages of the
    sources searched by default (Pakistani and international), one count per crop tag. A
    passage tagged with two crops or two topics counts in each cell; "passages" is the row's
    distinct passage count. Shows where a crop's guidance has no passage on a topic."""
    country = {d["slug"]: d["country"] for d in documents}
    topics = list(kb_topics._phrases()) + [kb_topics.GENERAL]
    cells: dict[str, Counter] = {}
    for r in records:
        if r["is_translation"] or country.get(r["document"]) not in countries:
            continue
        for crop in r["crops"]:
            row = cells.setdefault(crop, Counter())
            row["passages"] += 1
            row.update(r["topics"])
    lines = ["| crop | passages | " + " | ".join(topics) + " |",
             "|---|---:|" + "---:|" * len(topics)]
    for crop in sorted(cells, key=lambda c: (-cells[c]["passages"], c)):
        row = cells[crop]
        lines.append(f"| {crop} | {row['passages']} | " + " | ".join(str(row[t]) for t in topics) + " |")
    return "\n".join(lines) + "\n"


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--src", type=Path, default=SRC_DIR, help="folder holding the source files")
    ap.add_argument("--out", type=Path, default=OUT_DIR, help="output folder")
    ap.add_argument("--translations", type=Path, default=TRANSLATIONS_DIR,
                    help="folder of English translation records (*.jsonl); missing = no twins")
    ap.add_argument("--topic-table", action="store_true",
                    help="after building, print the crop x topic passage counts (Markdown)")
    args = ap.parse_args()
    sys.stdout.reconfigure(encoding="utf-8")
    pymupdf.TOOLS.mupdf_display_errors(False)
    documents, records = build(args.src, args.out, args.translations)
    if args.topic_table:
        print(topic_table(records, documents))


if __name__ == "__main__":
    main()
