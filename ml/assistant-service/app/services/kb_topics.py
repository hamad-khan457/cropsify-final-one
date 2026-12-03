"""Which topics (docs/assistant-contracts.md section 6) a heading, passage or question is about.

Keyword rules over data/glossary.json: the topic phrases, the named pests, diseases and
inputs (TERM_TOPICS says which topic a term belongs to), and a few rules the glossary has
no phrase for (EXTRA: words that must all occur, in any order). Whole words only, in
English, Urdu and Roman Urdu, after normalize_urdu.

A passage is tagged from its headings - its section, and the "# ..." lines of a
transcribed Urdu plan - and from its first lines only where the headings name no topic,
so that a passing mention of urea in the body does not make a passage about fertilizer.

Pure apart from reading the glossary once: ml/knowledge/build_kb_corpus.py imports it to
tag the corpus, kb_search to find the topics of a question.
"""
from __future__ import annotations

import re
from functools import lru_cache

from app.text_tools import load_glossary, normalize_urdu

GENERAL = "general"
FIRST_LINES_CHARS = 200
_WORD = re.compile(r"[^\W_]+", re.UNICODE)
_HEADING_LINE = re.compile(r"^#+[ \t]*(.+)$", re.MULTILINE)

# Glossary terms (pests, diseases, inputs) and the topic each one belongs to.
TERM_TOPICS: dict[str, str] = {
    **dict.fromkeys(("aphid", "jassid", "planthopper", "stem_borer", "pink_bollworm", "american_bollworm",
                     "spotted_bollworm", "armyworm", "fall_armyworm", "leaf_folder", "whitefly", "thrips",
                     "mites", "termite", "mealybug"), "pests"),
    **dict.fromkeys(("bakanae", "rust", "blight", "late_blight", "early_blight", "bacterial_leaf_blight",
                     "blast", "smut", "karnal_bunt", "wilt", "root_rot", "powdery_mildew", "red_rot",
                     "cotton_leaf_curl_virus", "potato_leafroll_virus", "seed_treatment"), "diseases"),
    **dict.fromkeys(("urea", "dap", "sop", "mop", "ssp", "nitrophos", "nitrogen", "phosphorus", "potash",
                     "zinc", "boron", "gypsum", "farmyard_manure"), "fertilizer"),
    **dict.fromkeys(("glyphosate", "hoeing"), "weeds"),
}
# Forms that are also everyday words: "np" (an abbreviation met everywhere), "joon" (mites in
# Roman Urdu, but also June). The term "can" is left out of TERM_TOPICS for the same reason.
_NOT_A_TERM = frozenset({"np", "joon"})

# Words that together mean a topic, in any order, where the glossary's phrases are too exact:
# "زمین اور اس کی تیاری", "مکئی کی کاشت کب کریں", "When is spring maize sown?".
EXTRA: dict[str, tuple[tuple[str, ...], ...]] = {
    "sowing_time": (("وقت", "کاشت"), ("کاشت", "کب"), ("بوائی", "کب"), ("kasht", "kab"), ("kasht", "waqt"),
                    ("lagani", "kab"), ("sowing",), ("sown",), ("sow", "when"), ("planted", "when"),
                    ("planting", "date"), ("transplanting",), ("transplanted",), ("منتقلی",),
                    ("پنیری", "کاشت")),
    "seed_rate": (("پودوں", "تعداد"), ("plant", "population"), ("planting", "density")),
    "land_preparation": (("زمین", "تیاری"), ("کھیت", "تیاری"), ("ہموار", "زمین")),
    "irrigation": (("irrigate",), ("آبپاشیاں",)),
    "weeds": (("weed",), ("weedicides",), ("herbicides",), ("بوٹیوں",), ("بوٹیاں",)),
    "pests": (("pest",), ("insect",), ("کیڑوں",), ("کیڑا",), ("سنڈیوں",), ("چوہوں",)),
    "diseases": (("fungal",), ("امراض",), ("سڑن",), ("سڑانڈ",)),
    "storage": (("گوداموں",), ("گودام",), ("store",), ("stored",)),
}


def words_of(s: str) -> list[str]:
    """The words of a text, normalised (normalize_urdu, lower case)."""
    return _WORD.findall(normalize_urdu(s).lower())


@lru_cache(maxsize=1)
def _phrases() -> dict[str, tuple[tuple[str, ...], ...]]:
    """Topic id -> its phrases as word tuples, in the glossary's topic order."""
    glossary = load_glossary()
    out: dict[str, set[tuple[str, ...]]] = {t: set() for t in glossary.topics if t != GENERAL}

    def add(topic: str, forms: dict) -> None:
        for form in (*forms.get("en", ()), *forms.get("ur", ()), *forms.get("roman", ())):
            words = tuple(words_of(form))
            if words and not (len(words) == 1 and words[0] in _NOT_A_TERM):
                out[topic].add(words)

    for topic in out:
        add(topic, glossary.topics[topic])
    for term, topic in TERM_TOPICS.items():
        if term in glossary.terms:
            add(topic, glossary.terms[term])
    return {topic: tuple(sorted(p)) for topic, p in out.items()}


def topics_in(text: str) -> list[str]:
    """Topic ids the text names, in the glossary's topic order; [] when none."""
    words = words_of(text)
    if not words:
        return []
    have = set(words)
    joined = f" {' '.join(words)} "
    return [topic for topic, phrases in _phrases().items()
            if any(f" {' '.join(p)} " in joined for p in phrases)
            or any(have.issuperset(rule) for rule in EXTRA.get(topic, ()))]


def headings(section: str | None, content: str) -> list[str]:
    """The passage's headings: its section and the "# ..." lines inside it."""
    return [h for h in (section, *_HEADING_LINE.findall(content)) if h and h.strip()]


def passage_topics(section: str | None, content: str) -> list[str]:
    """Topic ids of a passage from its headings, else its first lines; ["general"] if none."""
    found: set[str] = set()
    for heading in headings(section, content):
        found.update(topics_in(heading))
    if not found:
        found.update(topics_in(_HEADING_LINE.sub("", content).strip()[:FIRST_LINES_CHARS]))
    return [t for t in _phrases() if t in found] or [GENERAL]
