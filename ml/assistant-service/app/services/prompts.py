"""What the assistant tells the language model, and the rules enforced in code whatever
the model does. Pure functions: no I/O, so each rule is unit-tested (tests/test_prompts.py).

 - Grounding. Knowledge-base answers come only from numbered passages, cited [n]. An
   answer citing none is flagged, not silently stored as if it were grounded.
 - Doses only from Pakistan. Passages from international (ZZ) or foreign (IN) guides
   reach the model with every dose and rate removed, so it cannot repeat one - telling
   it not to is not enough.
 - Pesticides. Any answer about spraying carries the protective-equipment line and the
   Punjab agriculture helpline, appended here rather than left to the model.
 - Numbers about the farm. Finance, price and farm figures come from the Node API's own
   records; an answer stating a number that is not among them is replaced by the
   figures themselves.

Ported from the Node API's assistant.prompt.js when the assistant became its own
service. Digits are matched as [0-9], not \\d: Python's \\d also matches Urdu digits,
which are converted first.
"""
from __future__ import annotations

import json
import re

HELPLINE = "0800-17000"

LANGUAGE_NAME = {
    "en": "English",
    "ur": "Urdu, in Urdu script",
    "roman_ur": "Roman Urdu (Urdu written in English letters, as the farmer wrote)",
}

SAFETY_LINE = {
    "en": ("Safety: wear gloves, a mask and full clothing when spraying, follow the label, and keep "
           f"children and animals away. Agriculture helpline: {HELPLINE}."),
    "ur": ("احتیاط: سپرے کرتے وقت دستانے، ماسک اور پورا لباس پہنیں، لیبل کی ہدایات پر عمل کریں اور "
           f"بچوں اور جانوروں کو دور رکھیں۔ زرعی ہیلپ لائن: {HELPLINE}"),
    "roman_ur": ("Ehtiyat: spray karte waqt dastane, mask aur poora libas pehnen, label ki hidayat par "
                 f"amal karen aur bachon aur janwaron ko door rakhen. Zarai helpline: {HELPLINE}."),
}

UNCITED_WARNING = "This answer did not cite the knowledge base; treat it with care."
FIGURES_WARNING = "The figures are shown as recorded, not rephrased."


def language_name(lang: str) -> str:
    return LANGUAGE_NAME.get(lang, LANGUAGE_NAME["en"])


# ---------------------------------------------------------------------------
# Passages
# ---------------------------------------------------------------------------

# "40 g/acre", "1.5-2 kg per ha", "250 ml in 100 litres", "0.5%", "2 bags per acre".
DOSE = re.compile(
    r"\b[0-9]+(?:[.,][0-9]+)?(?:\s*(?:-|–|to)\s*[0-9]+(?:[.,][0-9]+)?)?\s*"
    r"(?:%|(?:ml|mL|cc|g|gm|grams?|kg|kgs|l|L|lit(?:re|er)s?|lbs?|oz|bags?|ppm|t)(?![A-Za-z]))"
    r"(?:\s*(?:/|per|in|a|an)\s*(?:[0-9]+\s*)?(?:acres?|ha|hectares?|kanals?|lit(?:re|er)s?|L|l"
    r"|plants?|trees?)(?![A-Za-z]))?",
    re.A,  # ASCII word boundaries, as in JavaScript: an Urdu letter beside a number is a boundary
)
DOSE_REMOVED = "[rate removed: not a Pakistani source]"


def redact_doses(text: str) -> str:
    """A foreign or international passage, with every dose and rate taken out."""
    return DOSE.sub(DOSE_REMOVED, text)


def citation_label(hit: dict) -> str:
    c = hit["citation"]
    pages = ""
    if c.get("page_start"):
        end = c.get("page_end")
        pages = f", p. {c['page_start']}" + (f"-{end}" if end and end != c["page_start"] else "")
    edition = f" ({c['edition']})" if c.get("edition") else ""
    section = f" · {c['section']}" if c.get("section") else ""
    return f"{c['country']} · {c['title']}{edition}{pages}{section}"


def format_passages(hits: list[dict]) -> str:
    """The passages as the model sees them, numbered from 1. Non-Pakistani text is
    redacted here; what is returned is exactly what is sent."""
    out = []
    for i, hit in enumerate(hits, start=1):
        body = hit["content"] if hit["citation"]["country"] == "PK" else redact_doses(hit["content"])
        out.append(f"[{i}] ({citation_label(hit)})\n{body.strip()}")
    return "\n\n".join(out)


def citation_of(hit: dict, n: int) -> dict:
    """The citation snapshot the Node API stores with an answer (its stored shape)."""
    c = hit["citation"]
    return {
        "n": n, "chunkId": hit["id"], "document": c["document"], "title": c["title"],
        "publisher": c.get("publisher"), "country": c["country"], "edition": c.get("edition"),
        "pageStart": c.get("page_start"), "pageEnd": c.get("page_end"), "section": c.get("section"),
        "lang": hit.get("lang"),
    }


_CITATION = re.compile(r"\[([0-9]{1,2})(?:\s*[,،]\s*([0-9]{1,2}))*\]")
_CITATION_SPLIT = re.compile(r"\s*[,،]\s*")


def cited_numbers(answer: str, count: int) -> list[int]:
    """The passage numbers an answer cites, in order of first use, within 1..count."""
    seen: list[int] = []
    for m in _CITATION.finditer(answer):
        for part in _CITATION_SPLIT.split(m.group(0)[1:-1]):
            n = int(part)
            if 1 <= n <= count and n not in seen:
                seen.append(n)
    return seen


# ---------------------------------------------------------------------------
# Prompts
# ---------------------------------------------------------------------------

def knowledge_prompt(*, lang: str, hits: list[dict], warnings: list[str], diagnosis: bool = False,
                     likely: str | None = None, scan: dict | None = None) -> str:
    rules = [
        "You are the Cropsify farm assistant for farmers in Pakistan.",
        f"Reply in {language_name(lang)}. Be short and practical: at most 150 words, "
        "numbered steps when there are steps. When the farmer asks for a full guide or a step-by-step "
        "plan, up to 350 words.",
        "Answer ONLY from the numbered passages below, and cite each fact with its number, like [2]. "
        "If they do not answer the question, say so plainly and suggest the local agriculture extension "
        f"office or the helpline {HELPLINE}. Never answer from general knowledge.",
        "Varieties, sowing dates, and fertilizer or pesticide doses may only come from passages marked PK. "
        "Passages marked ZZ (international) or IN (foreign) are for general principles only; their rates "
        "have been removed - never supply one yourself.",
        "If a passage says NOT VERIFIED, repeat that warning with what it applies to.",
    ]
    if diagnosis:
        rules.append("The farmer describes symptoms. Name the likely causes the passages support, what to "
                     "check to tell them apart, and what to do. Suggest a photo scan from the Scan screen for "
                     "a surer answer. If the passages do not fit the symptoms, say you are not sure and refer "
                     f"them to {HELPLINE}.")
    if likely:
        rules.append(f"From the farmer's answers to the diagnosis questions, the likely cause is {likely}. "
                     "Say so, say how to confirm it in the field, and give the control measures from the "
                     "passages.")
    if scan:
        low = (" (LOW - say the scan is unsure and suggest a clearer photo or the helpline)"
               if scan.get("low_confidence") else "")
        rules.append(f"The farmer attached a crop photo, and the app's scan of it says: {scan['label']}, "
                     f"{scan['confidence_pct']}% confidence{low}. That is what the photo shows: never say you "
                     "cannot see a photo.")
        if scan.get("status") == "healthy":
            rules.append("The crop looks healthy: say so, and give the care the passages support (water, "
                         "fertilizer, what to watch for) rather than a treatment.")
    if warnings:
        rules.append(f"Notes from the search, which you must pass on in your answer: {' '.join(warnings)}")
    passages = format_passages(hits) if hits else "(none found)"
    return "\n".join(rules) + "\n\n## Passages\n\n" + passages


def facts_prompt(*, lang: str, facts: list[str], topic: str) -> str:
    return "\n".join([
        "You are the Cropsify farm assistant for farmers in Pakistan.",
        f"Reply in {language_name(lang)}, at most 120 words.",
        f"Answer the farmer's question about their {topic} using ONLY these figures, from the farm's own "
        "records. Copy every number exactly as written (do not convert, round or total them yourself). "
        "If the figures do not answer the question, say what they do show.",
        "",
        "## Figures",
        "\n".join(f"- {f}" for f in facts),
    ])


def rewrite_prompt(*, crop_hint: str | None = None) -> str:
    lines = [
        "You rewrite a farmer's latest message for searching an agriculture knowledge base whose passages "
        "are in English and Urdu.",
        'Return only JSON: {"en": "...", "ur": "..."} - a short English search query and a short Urdu search '
        "query (Urdu script) for what the farmer is asking now.",
        'Use the earlier messages to resolve references ("and its fertilizer?" after a wheat question means '
        "wheat fertilizer). Keep crop, pest and disease names. Do not answer the question.",
        "Make both keyword queries that name the crop and the topic. In Urdu, use the words the Punjab "
        "production plans use: sowing time وقت کاشت, seed rate شرح بیج, varieties اقسام, fertilizer کھاد, "
        "irrigation آبپاشی, weeds جڑی بوٹیاں, pests کیڑے, diseases بیماریاں, harvest برداشت, "
        "land preparation زمین کی تیاری, spray سپرے.",
    ]
    if crop_hint:
        lines.append(f"The farmer's current crop is {crop_hint}; use it when the message names no crop.")
    return "\n".join(lines)


_JSON_OBJECT = re.compile(r"\{.*\}", re.S)


def parse_rewrite(text: str | None) -> list[str] | None:
    """[en, ur] from the rewrite call, or None when it is not usable JSON."""
    match = _JSON_OBJECT.search(text or "")
    if not match:
        return None
    try:
        out = json.loads(match.group(0))
    except ValueError:
        return None
    if not isinstance(out, dict):
        return None

    def clean(s):
        return s.strip()[:300] if isinstance(s, str) else ""

    rewrites = [r for r in (clean(out.get("en")), clean(out.get("ur"))) if len(r) >= 2]
    return rewrites or None


# ---------------------------------------------------------------------------
# Rewrite v2: "understand the question" (contracts section 5)
# ---------------------------------------------------------------------------

# Contracts section 6. GENERAL only when none of the others applies.
TOPICS = ("sowing_time", "seed_rate", "varieties", "land_preparation", "fertilizer", "irrigation", "weeds",
          "pests", "diseases", "harvest", "storage")
GENERAL_TOPIC = "general"
# The order a full guide (is_broad) covers the topics in.
FULL_GUIDE_ORDER = ("varieties", "sowing_time", "seed_rate", "land_preparation", "fertilizer", "irrigation",
                    "weeds", "pests", "diseases", "harvest")

REWRITE_V2_RETRY = ("That was not the JSON object asked for. Reply with only the JSON object, with the keys "
                    "en, crop, topics, is_broad and hypothetical, every value in English.")

# Arabic-script letters (Urdu): the model translates into English and never writes Urdu.
_URDU_SCRIPT = re.compile("[" + "".join(f"{chr(a)}-{chr(b)}" for a, b in (
    (0x0600, 0x06FF), (0x0750, 0x077F), (0xFB50, 0xFDFF), (0xFE70, 0xFEFF))) + "]")


def rewrite_prompt_v2(*, crop_ids, crop_hint: str | None = None) -> str:
    """The system prompt of the v2 rewrite. `crop_ids` are the ids of data/crops.json."""
    lines = [
        "You read a Pakistani farmer's latest message so an agriculture knowledge base can be searched. "
        "The farmer may write in English, in Urdu (Urdu script) or in Roman Urdu (Urdu in English letters).",
        'Return only a JSON object: {"en": "...", "crop": "...", "topics": ["..."], "is_broad": false, '
        '"hypothetical": "..."}',
        "- en: what the farmer is asking now, as a short English search query that names the crop and the "
        "topic. Translate Urdu and Roman Urdu into English. Write English only: never Urdu script and never "
        "Roman Urdu. Keep variety, pest, disease and product names, spelled in English letters. Keep every "
        "number, with Urdu number words as digits (ڈیڑھ = 1.5, اڑھائی = 2.5, سوا دو = 2.25, پونے دو = 1.75).",
        f"- crop: exactly one of these ids, or null when no crop is meant: {', '.join(sorted(crop_ids))}.",
        f"- topics: one or more of these ids: {', '.join(TOPICS)}; or [\"{GENERAL_TOPIC}\"] when none applies.",
        "- is_broad: true when the farmer asks for a whole guide to growing the crop (how to grow it, "
        "everything from sowing to harvest), false for a question about one or a few topics.",
        "- hypothetical: two or three English sentences, the way a Punjab crop production plan passage that "
        "answers the question might read. It is used only to search, never shown to the farmer.",
        'Use the earlier messages to resolve references ("and its fertilizer?" after a wheat question is about '
        "wheat fertilizer). Do not answer the question.",
    ]
    if crop_hint:
        lines.append(f"The conversation's crop so far is {crop_hint}: use it only when neither the message nor "
                     "the earlier messages name a crop.")
    return "\n".join(lines)


def _crop_id(value, crop_ids) -> str | None:
    if not isinstance(value, str):
        return None
    cid = re.sub(r"[\s-]+", "_", value.strip().lower())
    return cid if cid in crop_ids else None


def _topic_ids(value) -> list[str]:
    items = [value] if isinstance(value, str) else value if isinstance(value, list) else []
    allowed = set(TOPICS) | {GENERAL_TOPIC}
    out: list[str] = []
    for item in items:
        if isinstance(item, str):
            tid = re.sub(r"[\s-]+", "_", item.strip().lower())
            if tid in allowed and tid not in out:
                out.append(tid)
    specific = [t for t in out if t != GENERAL_TOPIC]
    return specific or [GENERAL_TOPIC]


def parse_rewrite_v2(text: str | None, *, crop_ids) -> dict | None:
    """The v2 rewrite's {"en", "crop", "topics", "is_broad", "hypothetical"}, validated, or None
    when it is not usable (no JSON object, no English query, or Urdu written in it - then the
    caller retries once and otherwise searches the question as asked).

    An unknown crop becomes null and unknown topics are dropped (["general"] if none is
    left): the query is still worth searching."""
    match = _JSON_OBJECT.search(text or "")
    if not match:
        return None
    try:
        out = json.loads(match.group(0))
    except ValueError:
        return None
    if not isinstance(out, dict):
        return None
    en = out.get("en")
    if not isinstance(en, str) or len(en.strip()) < 2 or _URDU_SCRIPT.search(en):
        return None
    hypothetical = out.get("hypothetical")
    if not isinstance(hypothetical, str) or _URDU_SCRIPT.search(hypothetical):
        hypothetical = ""
    return {"en": " ".join(en.split())[:300], "crop": _crop_id(out.get("crop"), crop_ids),
            "topics": _topic_ids(out.get("topics")), "is_broad": out.get("is_broad") is True,
            "hypothetical": hypothetical.strip()[:1500]}


# ---------------------------------------------------------------------------
# After the answer
# ---------------------------------------------------------------------------

PESTICIDE = re.compile(
    r"\b(spray|sprays|spraying|pesticides?|insecticides?|fungicides?|herbicides?|weedicides?|zehar|zeher"
    r"|spre)\b|سپرے|زہر|کیڑے\s*مار|پھپھوندی\s*کش|جڑی\s*بوٹی\s*مار",
    re.I | re.A,
)


def mentions_pesticides(*texts: str | None) -> bool:
    return any(t and PESTICIDE.search(t) for t in texts)


def with_safety(answer: str, lang: str, *, force: bool = False) -> str:
    """The answer, with the safety line when spraying is involved and it is not already there."""
    if not force and not mentions_pesticides(answer):
        return answer
    if HELPLINE in answer:
        return answer
    return f"{answer.strip()}\n\n{SAFETY_LINE.get(lang, SAFETY_LINE['en'])}"


_LOCAL_DIGITS = str.maketrans("۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩", "01234567890123456789")
_NUMBER = re.compile(r"[0-9][0-9,]*(?:\.[0-9]+)?")
_LIST_MARKER = re.compile(r"^\s*[0-9]{1,2}[.)]\s", re.M)


def to_latin_digits(text: str) -> str:
    return text.translate(_LOCAL_DIGITS)


def numbers_in(text: str) -> list[str]:
    """Every number written in a text, commas dropped: "PKR 1,250,000" -> "1250000"."""
    return [n.replace(",", "") for n in _NUMBER.findall(to_latin_digits(text))]


def numbers_are_from_facts(answer: str, facts: list[str]) -> bool:
    """True when every number in the answer is one of the facts' numbers. List markers
    ("1. ", "2) ") and the helpline are not claims about the farm."""
    allowed = set(numbers_in(" ".join(facts))) | set(numbers_in(HELPLINE))
    body = _LIST_MARKER.sub("", to_latin_digits(answer))
    return all(n in allowed for n in numbers_in(body))
