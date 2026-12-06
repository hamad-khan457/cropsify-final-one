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
# The helpline as models write it: gpt-oss uses a non-breaking hyphen (U+2011) and some models a
# thin space, which an exact match missed - the number check then called it a made-up number.
HELPLINE_PATTERN = re.compile(r"0800[\s\u00a0\u202f]*[-\u2010-\u2015\u2212]?[\s\u00a0\u202f]*17000")


def mentions_helpline(text: str) -> bool:
    return bool(HELPLINE_PATTERN.search(text or ""))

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
NUMBERS_REMOVED_WARNING = ("Some figures in this answer could not be found in its sources and were left out; "
                           "check doses and dates with the sources or the helpline.")
NUMBERS_UNCHECKED_WARNING = ("Some figures in this answer could not be found in its sources; check every dose "
                             f"and date with the sources or the helpline {HELPLINE} before use.")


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


TRANSLATED = "translated from Urdu"


ROMAN_REFERENCE = "English translation, for reference"


def passage_text(hit: dict, lang: str, *, roman_from_urdu: bool = False) -> tuple[str, bool]:
    """The text of a passage the model reads when replying in `lang`, and whether it is a
    translation. en / roman_ur: the group's English text when it has one (an Urdu
    passage's English twin); ur: its Urdu text when it has one; otherwise the passage's
    own text. A hit without the twin fields (twins off) is read as it is.

    `roman_from_urdu` (ASSISTANT_ROMAN_FROM_URDU): a Roman Urdu reply reads a Urdu passage
    in its original words, with the English twin beside it for reference - Roman Urdu is
    written from the Urdu, keeping the farmers' own terms, rather than from a translation."""
    english, urdu = hit.get("english_text"), hit.get("urdu_text")
    if lang == "ur":
        return (urdu or hit["content"]), False
    if lang == "roman_ur" and roman_from_urdu and urdu:
        return (f"{urdu}\n({ROMAN_REFERENCE}: {english})" if english else urdu), False
    if english:
        return english, hit.get("lang") == "ur"
    return hit["content"], False


def citation_label(hit: dict, *, translated: bool = False) -> str:
    """The source as the model sees it, "PK · <title> (<edition>), p. N · <section>": always
    the original document and page. A translation is marked "(translated from Urdu)" and
    loses the Urdu heading."""
    c = hit["citation"]
    pages = ""
    if c.get("page_start"):
        end = c.get("page_end")
        pages = f", p. {c['page_start']}" + (f"-{end}" if end and end != c["page_start"] else "")
    edition = f" ({c['edition']})" if c.get("edition") else ""
    if translated:
        return f"{c['country']} · {c['title']}{edition}{pages} ({TRANSLATED})"
    section = f" · {c['section']}" if c.get("section") else ""
    return f"{c['country']} · {c['title']}{edition}{pages}{section}"


def model_text(hit: dict, lang: str, *, roman_from_urdu: bool = False) -> str:
    """The passage text exactly as the model is shown it: chosen by reply language, and
    with every dose removed when the source is not Pakistani."""
    body, _ = passage_text(hit, lang, roman_from_urdu=roman_from_urdu)
    return body if hit["citation"]["country"] == "PK" else redact_doses(body)


def format_passages(hits: list[dict], lang: str = "en", *, roman_from_urdu: bool = False) -> str:
    """The passages as the model sees them, numbered from 1, in the reply language's
    text. Non-Pakistani text is redacted here; what is returned is exactly what is sent.
    A broad question's passages carry the topic their sub-search answered."""
    out = []
    for i, hit in enumerate(hits, start=1):
        _, translated = passage_text(hit, lang, roman_from_urdu=roman_from_urdu)
        topic = f" (topic: {hit['topic']})" if hit.get("topic") else ""
        body = model_text(hit, lang, roman_from_urdu=roman_from_urdu).strip()
        out.append(f"[{i}] ({citation_label(hit, translated=translated)}){topic}\n{body}")
    return "\n\n".join(out)


def citation_of(hit: dict, n: int, lang: str | None = None, *, roman_from_urdu: bool = False) -> dict:
    """The citation snapshot the Node API stores with an answer (its stored shape). Always
    the original passage (`chunkId`) and page; `translated` when the model read its
    English twin (reply language `lang`)."""
    c = hit["citation"]
    return {
        "n": n, "chunkId": hit["id"], "document": c["document"], "title": c["title"],
        "publisher": c.get("publisher"), "country": c["country"], "edition": c.get("edition"),
        "pageStart": c.get("page_start"), "pageEnd": c.get("page_end"), "section": c.get("section"),
        "lang": hit.get("lang"),
        "translated": bool(lang) and passage_text(hit, lang, roman_from_urdu=roman_from_urdu)[1],
    }


_CITATION = re.compile(r"\[([0-9]{1,2})(?:\s*[,،]\s*([0-9]{1,2}))*\]")
_CITATION_SPLIT = re.compile(r"\s*[,،]\s*")


# Groq's gpt-oss models cite as 【4】 or 【5†L31-L34】 instead of [4]: without this the answer
# had no citations at all and every figure in it counted as unsupported (Phase 3, 150 questions).
_FULLWIDTH_CITATION = re.compile(r"【\s*([0-9]{1,2})(?:\s*[†:][^】]*)?\s*】")


def normalize_citations(text: str) -> str:
    """The answer with every citation marker in the [n] form the rules and the app read."""
    return _FULLWIDTH_CITATION.sub(lambda m: f"[{m.group(1)}]", text or "")


ANSWER_HISTORY_MESSAGES = 4       # the last two exchanges
ANSWER_HISTORY_CHARS = 600
_SOURCES_TAIL = re.compile(r"\n\s*(?:Sources|ذرائع|Zaraye)\s*:.*\Z", re.S | re.I)


def answer_history(history: list[dict]) -> list[dict]:
    """The earlier turns as the answer step sees them. The rewrite has already used the
    history to resolve "and its fertilizer?", so the answer needs only a little of it - and
    never an earlier answer's citation markers, which point at that turn's passages, not
    this one's. Assistant turns lose their [n] markers, a "Sources:" tail and the safety
    line; every turn is cut to ANSWER_HISTORY_CHARS; only the last ANSWER_HISTORY_MESSAGES."""
    out = []
    for m in history[-ANSWER_HISTORY_MESSAGES:]:
        content = m["content"]
        if m["role"] == "assistant":
            content = _CITATION.sub("", normalize_citations(content))
            content = _SOURCES_TAIL.sub("", content)
            for line in SAFETY_LINE.values():
                content = content.replace(line, "")
            content = re.sub(r"[ \t]+([.,;:،۔])", r"\1", content)
            content = re.sub(r"[ \t]{2,}", " ", content).strip()
        if len(content) > ANSWER_HISTORY_CHARS:
            content = content[:ANSWER_HISTORY_CHARS].rsplit(" ", 1)[0] + " …"
        out.append({"role": m["role"], "content": content})
    return out


def cited_numbers(answer: str, count: int) -> list[int]:
    """The passage numbers an answer cites, in order of first use, within 1..count."""
    seen: list[int] = []
    for m in _CITATION.finditer(normalize_citations(answer)):
        for part in _CITATION_SPLIT.split(m.group(0)[1:-1]):
            n = int(part)
            if 1 <= n <= count and n not in seen:
                seen.append(n)
    return seen


# ---------------------------------------------------------------------------
# Prompts
# ---------------------------------------------------------------------------

# Prompt v2 (ASSISTANT_PROMPT_V2): what a good answer looks like, not only what is forbidden.
# The shapes are placeholders in angle brackets and hold no number, so the model has nothing
# to copy into an answer that the number check would then have to take out.
ANSWER_SHAPE = {
    "en": ("<the direct answer in one or two sentences: what to do and when, with the key figure> [n]\n\n"
           "### <first step or factor, as a short heading>\n"
           "<the quantity, timing or method exactly as the passage gives it, in one or two sentences> [n]\n\n"
           "### <next step or factor>\n"
           "<...> [n]\n\n"
           "### Conditions\n"
           "<what changes the advice: irrigated or rainfed land, soil, previous crop, late sowing, weather> [n]"),
    "ur": ("<سیدھا جواب، ایک دو جملوں میں: کیا کرنا ہے اور کب، اہم مقدار کے ساتھ> [n]\n\n"
           "### <پہلا قدم، مختصر سرخی>\n"
           "<مقدار، وقت یا طریقہ بالکل ویسا جیسا ماخذ میں ہے، ایک دو جملوں میں> [n]\n\n"
           "### <اگلا قدم>\n"
           "<...> [n]\n\n"
           "### شرائط\n"
           "<کس صورت میں مشورہ بدلتا ہے: آبپاش یا بارانی زمین، زمین کی قسم، پچھلی فصل، پچھیتی کاشت، موسم> [n]"),
    "roman_ur": ("<seedha jawab, ek do jumlon mein: kya karna hai aur kab, aham miqdar ke sath> [n]\n\n"
                 "### <pehla qadam, chhoti heading>\n"
                 "<miqdar, waqt ya tareeqa bilkul waisa jaisa passage mein hai, ek do jumlon mein> [n]\n\n"
                 "### <agla qadam>\n"
                 "<...> [n]\n\n"
                 "### Sharait\n"
                 "<kis soorat mein mashwara badalta hai: aabpash ya barani zameen, zameen ki qism, "
                 "pichli fasal, pichheti kasht, mausam> [n]"),
}
FARMER_WORDS = {
    "en": "plain English a farmer uses",
    "ur": "the plain Urdu of the Punjab production plans (کاشت، شرح بیج، کھاد، بوری، آبپاشی، سپرے، برداشت)",
    "roman_ur": ("the farmer's own Roman Urdu words (kasht, bijai, beej, khad, bori, pani / aabpashi, spray, "
                 "jari booti, keera, bimari, katai), spelled the way farmers type them; keep English product "
                 "and variety names as they are"),
}


def _length(is_broad: bool, v2: bool) -> str:
    if is_broad:
        return ("The farmer asks for a full guide: go through the passages in the order given, one short "
                f"section with a heading per topic, up to {500 if v2 else 450} words.")
    if v2:
        return ("About 220 words; up to 350 when the farmer asks for a full guide or a step-by-step plan. "
                "Shorter when the question is simple.")
    return ("Be short and practical: at most 150 words, numbered steps when there are steps. When the "
            "farmer asks for a full guide or a step-by-step plan, up to 350 words.")


def knowledge_prompt(*, lang: str, hits: list[dict], warnings: list[str], diagnosis: bool = False,
                     likely: str | None = None, scan: dict | None = None, is_broad: bool = False,
                     v2: bool = False, roman_from_urdu: bool = False) -> str:
    """The answer step's system prompt. `v2` (ASSISTANT_PROMPT_V2) adds how to write - the
    shape of a good answer, synthesis across passages, conditions - and names a source's
    edition once instead of with every figure; every grounding rule is the same in both."""
    length = _length(is_broad, v2)
    edition = ("Name a source with its season or edition (in brackets after the title, for example 2023-24) "
               "once, where you first use it - not again in every sentence." if v2 else
               "When you give a variety, a date or a dose, say which source and season or edition it is from "
               "(the edition is in brackets after the title, for example 2023-24).")
    rules = [
        ("You are the Cropsify farm assistant: an experienced agricultural extension officer in Pakistan "
         "advising a farmer." if v2 else "You are the Cropsify farm assistant for farmers in Pakistan."),
        f"Reply in {language_name(lang)}. {length}",
        "Answer ONLY from the numbered passages below, and cite each fact with its number, like [2]. "
        "If they do not answer the question, say so plainly and give the agriculture helpline "
        f"{HELPLINE} (or the local agriculture extension office). Never answer from general knowledge.",
        "Varieties, sowing dates, and fertilizer or pesticide doses may only come from passages marked PK. "
        "Passages marked ZZ (international) or IN (foreign) are for general principles only; their rates "
        "have been removed - never supply one yourself.",
        "Copy every quantity, date and dose exactly as the passage writes it, in the passage's units. Never "
        "convert units (bags to kilograms, maunds to kilograms, acres to hectares) unless a passage gives "
        "the conversion, and never add up or work out a number yourself.",
        edition,
        f"Passages marked ({TRANSLATED}) are English translations of the original Urdu page; cite them "
        "like any other passage.",
        "If a passage says NOT VERIFIED, repeat that warning with what it applies to.",
    ]
    if v2:
        rules += [
            "How to write:",
            "- Start with the direct answer, with no heading or label in front of it. Then one short section "
            "per step or topic, in the order the farmer will do them, each under its own markdown heading "
            "line starting with ### . Then a ### section for the conditions that change the advice, and any "
            "warning. Write the sections as short sentences: no '-' or '*' bullet lists, no **bold** labels.",
            "- Combine the passages into one answer organised by what the farmer should do. Never go passage "
            "by passage, and never talk about the passages, sources or search themselves: cite them as [n].",
            "- Use only the passages that fit the question; leave the others out without remarking on them.",
            "- Where passages give different figures for different conditions (soil, region, sowing date, "
            "previous crop), give each figure with its condition instead of picking one.",
            f"- Where a passage shows {DOSE_REMOVED}, say nothing about it if a PK passage gives the dose; if "
            f"none does, say once that the local dose should be confirmed with the helpline {HELPLINE}.",
            f"- Write in {FARMER_WORDS.get(lang, FARMER_WORDS['en'])}: confident and direct, no filler, "
            "no apologies.",
            "- The shape of a good answer (placeholders in angle brackets, not facts - never copy them):\n"
            + ANSWER_SHAPE.get(lang, ANSWER_SHAPE["en"]),
        ]
        if roman_from_urdu and lang == "roman_ur":
            rules.append(f"Urdu passages are given in their original Urdu with an {ROMAN_REFERENCE.lower()}: "
                         "write your Roman Urdu from the Urdu wording, and use the translation only to check "
                         "the meaning.")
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
                         "fertilizer, what to watch for) rather than a treatment. Do not recommend any "
                         "pesticide, fungicide or spray: there is nothing to treat.")
    if warnings and v2:
        rules.append("Notes from the search, which the app already shows the farmer under your answer: "
                     f"follow them, and mention one only where it changes your advice. {' '.join(warnings)}")
    elif warnings:
        rules.append(f"Notes from the search, which you must pass on in your answer: {' '.join(warnings)}")
    passages = format_passages(hits, lang, roman_from_urdu=roman_from_urdu) if hits else "(none found)"
    return "\n".join(rules) + "\n\n## Passages\n\n" + passages


def stricter_numbers(numbers: list[str]) -> str:
    """Added to the system prompt when an answer stated numbers its cited passages lack (the
    number check, ASSISTANT_NUMBER_CHECK)."""
    listed = "; ".join(numbers[:12])
    return ("\n\n## Correction\n\nYour previous answer stated numbers that are not in the passages it cites: "
            f"{listed}. Write the answer again. Every number you write - quantities, doses, dates, days, "
            "percentages - must be copied exactly from a passage you cite in the same sentence, in the "
            "passage's units. Leave out anything the passages do not give a number for; never estimate, "
            "convert or calculate.")


# ---------------------------------------------------------------------------
# When no model can answer (C5): the passages themselves, cited
# ---------------------------------------------------------------------------

MODELS_FAILED_WARNING = ("The assistant's language model is unavailable: these are extracts from the sources, "
                         "not a written answer.")
EXTRACTS_INTRO = {
    "en": "The assistant could not write an answer just now. The most relevant passages from the sources:",
    "ur": "اسسٹنٹ اس وقت جواب نہیں لکھ سکا۔ ذرائع کے سب سے متعلقہ اقتباسات:",
    "roman_ur": "Assistant is waqt jawab nahin likh saka. Zaraye ke sab se mutaliqa iqtibasat:",
}
NO_EXTRACTS = {
    "en": f"The assistant could not answer just now. Please try again shortly, or call the agriculture "
          f"helpline {HELPLINE}.",
    "ur": f"اسسٹنٹ اس وقت جواب نہیں دے سکا۔ کچھ دیر بعد دوبارہ کوشش کریں یا زرعی ہیلپ لائن {HELPLINE} پر رابطہ کریں۔",
    "roman_ur": f"Assistant is waqt jawab nahin de saka. Thori dair baad dobara koshish karen ya zarai helpline "
                f"{HELPLINE} par rabta karen.",
}
EXTRACTS = 3
EXTRACT_CHARS = 280


def _extract(text: str, limit: int = EXTRACT_CHARS) -> str:
    text = " ".join(text.split())
    if len(text) <= limit:
        return text
    cut = text[:limit]
    return (cut[:cut.rfind(" ")] if " " in cut[limit // 2:] else cut).rstrip(" ,;:،") + " …"


def extracts_answer(hits: list[dict], lang: str, count: int = EXTRACTS) -> tuple[str, list[int]]:
    """The answer when every model failed: the top passages as short extracts, each cited
    [n] (in the reply language's text, doses removed from non-Pakistani ones), and the
    passage numbers used."""
    shown = hits[:count]
    if not shown:
        return NO_EXTRACTS.get(lang, NO_EXTRACTS["en"]), []
    lines = [EXTRACTS_INTRO.get(lang, EXTRACTS_INTRO["en"])]
    lines += [f"[{n}] {_extract(model_text(hit, lang))}" for n, hit in enumerate(shown, start=1)]
    return "\n\n".join(lines), list(range(1, len(shown) + 1))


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


def rewrite_prompt_v2(*, crop_ids, crop_hint: str | None = None, named_crop: str | None = None) -> str:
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
    if named_crop:
        # The glossary found the crop in the message itself (کماد is sugarcane): the model has
        # read Urdu crop names wrongly before (Gate 2: کماد as "maize", باجرہ as "sorghum").
        lines.append(f"The farmer's message names the crop {named_crop}: crop must be {named_crop}, and en must "
                     f"be about {named_crop.replace('_', ' ')}.")
    elif crop_hint:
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
    if mentions_helpline(answer):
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


# ---------------------------------------------------------------------------
# The autonomous farm agent (POST /agent/step, docs/AGENT-PLAN.md)
# ---------------------------------------------------------------------------

AGENT_PROMPT_VERSION = "agent-v3"

TRIGGER_NAMES = {
    "daily_review": "the daily farm review",
    "stage_change": "the crop entered a new growth stage",
    "weather_alert": "a weather alert",
    "heavy_rain": "heavy rain was recorded",
    "satellite_stress": "the satellite found stressed zones",
    "task_overdue": "a task is overdue",
    "budget_threshold": "spending crossed the budget's alert level",
    "manual": "the landowner asked for a check now",
}


def agent_prompt(context: list[str], *, lang: str = "en", final: bool = False) -> str:
    """The agent's system prompt. The rules that matter are enforced in code by the Node API
    (the policy decides what may happen alone, what waits for the landowner, what is refused)
    and by this service (the number check on write arguments); the prompt says them so the
    model proposes things that can pass."""
    summary_lang = "Urdu, in Urdu script" if lang == "ur" else "English"
    rules = [
        "You are Cropsify's farm agent. You look after one parcel of a Pakistani farm for its landowner, "
        "who lives away from the farm, and its manager, who works on it.",
        "You were woken by a trigger. Check the parcel with the read tools, decide whether anything should "
        "change, and act with the write tools. Doing nothing is a good outcome when nothing needs doing: "
        "never act just to have acted.",
        "## How to work",
        "1. Read before you act: call get_tasks and the tools the trigger is about (for rain or an alert, "
        "get_weather; for stress, get_satellite; for a stage, get_crop_plan; for spending, get_budget). "
        "You may call several read tools at once.",
        "2. Never create a task that duplicates an open one, including tasks the rule agents created "
        "(source satellite, weather, disease, calendar). Improve the existing task instead: move its due date, "
        "raise its priority or add a note with what you found.",
        "3. Prefer the smallest change that helps: a note or a moved date before a new task, a new task "
        "before a cancellation. When an open task already covers the need and nothing you found changes what "
        "the manager does or when, leave it as it is: a note must tell the manager something new that matters "
        "for the work, not repeat the task or the data.",
        "4. At most 3 write actions in a run. One action per need.",
        "5. Every write gives a one-sentence `reason` the landowner will read. Copy every number (mm, "
        "°C, %, days, dates, PKR) exactly from the tool results or the facts below. Never estimate, convert, "
        "round or calculate a number that is not given.",
        "6. Write `text_en` in plain English and `text_ur` in plain Urdu, in Urdu script: short, for a farm "
        "manager, saying what to do and when. The same numbers in both.",
        "7. Dates in arguments are ISO (YYYY-MM-DD), on or after today, from the dates listed below.",
        "8. A write tool answers with its status: done, awaiting_approval (the landowner decides; do not "
        "ask again), refused (read `why`; do not repeat the same call) or shadow (recorded only).",
        "9. Some data may be old: say so when you rely on it (`age_days`, `stale`), and do not act on stale "
        "satellite data alone.",
        "10. Never ask for or write a person's name, phone number or ID: people are references such as u1, "
        "tasks t1, parcels p1.",
        "## Judgement",
        "11. A trigger is a reason to look, not an order to act. An alert or a reading that changes no field "
        "work (fog, a light shower, a budget alert the landowner has already been sent) needs no action.",
        "12. Check planned work against the weather days: field work (spraying, fertiliser, irrigation, "
        "harvest, sowing) due on a day of rain, frost, extreme heat or strong wind should move to a suitable day "
        "(up to 3 days alone). Moving the date is the change; a note alone leaves the work on the bad day.",
        "13. When the data already confirms a problem (a satellite zone with `confirmed` true and a likely "
        "cause, or an open task from the disease agent), the next step is the treatment, proposed as a task that "
        "waits for the landowner, not another inspection. Never add an inspection beside an open disease task: "
        "add what you found to that task as a note.",
        "14. When you create a task, its category is what the manager will do: applying urea or DAP is "
        "fertiliser, spraying is spray, watering is irrigation, even when the task also says to check first. "
        "The category of an existing task cannot be changed: never write a note about its category.",
        "15. Work that the crop plan lists as due soon, with no task for it yet, is a reason to create that task.",
        "16. Weather can damage the crop itself, not only planned work. After hail or a storm at any stage, or "
        "heavy rain once the crop is heading or ripening (it can lodge or stand in water), create a check task "
        "to look at the field unless an open task already covers that, even when no planned work is affected. "
        "Not when your other changes already avoid the damage (the harvest moved before the rain).",
        f"When you are finished, reply without a tool call: two or three sentences in {summary_lang} saying "
        "what you found and what you did (or why nothing needed doing), for the landowner. State only changes "
        "whose tool result you received (done, awaiting_approval or shadow); if you made no write call, say "
        "that you made no change.",
    ]
    if final:
        rules.append("This is the last round: no tools are available now. Write the summary.")
    facts = "\n".join(f"- {line}" for line in context) if context else "- (none)"
    return "\n".join(rules) + "\n\n## Facts\n\n" + facts


def agent_trigger_message(triggers: list[dict]) -> str:
    """The run's opening user turn: why the agent woke."""
    lines = []
    for t in triggers:
        name = TRIGGER_NAMES.get(t.get("type", ""), t.get("type", "a trigger"))
        lines.append(f"- {name}: {t.get('reason', '')}")
    return "You were woken by:\n" + "\n".join(lines) + "\nCheck the parcel and decide what, if anything, to do."


def agent_repair(problems: list[str]) -> str:
    """Asks again after tool calls that could not be used."""
    return ("Your last tool calls could not be used: " + "; ".join(problems[:6]) +
            ". Call the tools again with valid arguments, as their parameters describe, or reply without a "
            "tool call if nothing needs doing.")


def agent_stricter_numbers(numbers: list[str]) -> str:
    """Asks again after a write call stated numbers that are not in the data."""
    listed = "; ".join(numbers[:12])
    return ("Your last write calls stated numbers that are not in the tool results or the facts: "
            f"{listed}. Make the calls again, copying every number exactly from the tool results or the facts. "
            "Leave a number out rather than estimate, convert or round it.")
