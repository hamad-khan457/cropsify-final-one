"""Urdu text tools for the English pivot (docs/assistant-contracts.md section 1).

- normalize_urdu: one spelling for the letters, digits and marks Urdu text is typed with.
- extract_numbers: every quantity in a text - digits, ranges, Urdu and English number words, the
  Urdu fractions (ڈیڑھ, پونے دو, سوا ...), dates (یکم تا 20 نومبر, November 1-20) - with its unit.
- numbers_match: the number check between an Urdu passage and its English translation. A translation
  is only used when every number of the source is in it and it adds none (a real case: پونے دو بوری,
  1.75 bags, translated as "one and a half bags").
- load_glossary: data/glossary.json, read once.

Pure Python; the glossary file is the only I/O, so scripts can import this module.
"""
from __future__ import annotations

import json
import re
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path

GLOSSARY_PATH = Path(__file__).resolve().parent.parent / "data" / "glossary.json"

# ── normalisation ─────────────────────────────────────────────────────────────

_CHAR_MAP = {
    ord("ي"): "ی", ord("ى"): "ی",      # Arabic yeh / alef maksura -> Farsi yeh
    ord("ك"): "ک",                      # Arabic kaf -> keheh
    ord("ه"): "ہ",                      # Arabic heh -> heh goal
    ord("٪"): "%", ord("٫"): ".", ord("٬"): ",",
}
for _i in range(10):
    _CHAR_MAP[0x06F0 + _i] = str(_i)    # Urdu digits ۰-۹
    _CHAR_MAP[0x0660 + _i] = str(_i)    # Arabic-Indic digits ٠-٩
# Harakat U+064B-U+0652, superscript alef U+0670, tatweel, ZWNJ/ZWJ and the direction marks.
_DROP = re.compile("[ً-ْٰـ‌‍‎‏]")


def normalize_urdu(text: str) -> str:
    """ي→ی, ك→ک, ه→ہ, no diacritics or joiners, ASCII digits. Idempotent; Latin text is unchanged."""
    if not text:
        return ""
    return _DROP.sub("", text.translate(_CHAR_MAP))


# ── glossary ──────────────────────────────────────────────────────────────────

@dataclass(frozen=True)
class Glossary:
    """data/glossary.json (contracts section 2). Treat the dictionaries as read-only."""
    crops: dict        # crop id -> {"en": [...], "ur": [...], "roman": [...]}
    topics: dict       # topic id -> {"en": [...], "ur": [...], "roman": [...]}
    terms: dict        # term id -> {"en": [...], "ur": [...], "roman": [...]}
    varieties: dict    # crop id -> {English name: [spellings in the plans]}
    units: dict        # unit -> [Urdu forms]


@lru_cache(maxsize=1)
def load_glossary() -> Glossary:
    data = json.loads(GLOSSARY_PATH.read_text(encoding="utf-8"))
    return Glossary(crops=data["crops"], topics=data["topics"], terms=data["terms"],
                    varieties=data["varieties"], units=data["units"])


# ── numbers ───────────────────────────────────────────────────────────────────

@dataclass(frozen=True)
class NumberSpan:
    low: float            # a single value has low == high
    high: float
    unit: str | None      # "kg", "bag", "acre", "day", "%", ..., "month:<1-12>" for a date
    text: str             # the source substring, for reports
    # A month named without a day ("in November", "دسمبر کے آخر") is low == high == 0, unit "month:N".


_UR_COUNT = {
    "ایک": 1, "دو": 2, "تین": 3, "چار": 4, "پانچ": 5, "چھ": 6, "سات": 7, "آٹھ": 8, "نو": 9, "دس": 10,
    "گیارہ": 11, "بارہ": 12, "تیرہ": 13, "چودہ": 14, "پندرہ": 15, "سولہ": 16, "سترہ": 17, "اٹھارہ": 18,
    "انیس": 19, "بیس": 20, "اکیس": 21, "بائیس": 22, "تئیس": 23, "تیئیس": 23, "چوبیس": 24, "پچیس": 25,
    "چھبیس": 26, "ستائیس": 27, "ستائس": 27, "اٹھائیس": 28, "انتیس": 29, "تیس": 30, "اکتیس": 31,
    "بتیس": 32, "تینتیس": 33, "چونتیس": 34, "پینتیس": 35, "چھتیس": 36, "سینتیس": 37, "اڑتیس": 38,
    "انتالیس": 39, "چالیس": 40, "اکتالیس": 41, "بیالیس": 42, "تینتالیس": 43, "چوالیس": 44,
    "پینتالیس": 45, "پنتالیس": 45, "چھیالیس": 46, "سینتالیس": 47, "اڑتالیس": 48, "انچاس": 49,
    "پچاس": 50, "اکاون": 51, "اکیاون": 51, "باون": 52, "ترپن": 53, "چون": 54, "پچپن": 55, "چھپن": 56, "ستاون": 57,
    "اٹھاون": 58, "انسٹھ": 59, "ساٹھ": 60, "اکسٹھ": 61, "باسٹھ": 62, "ترسٹھ": 63, "چونسٹھ": 64,
    "پینسٹھ": 65, "چھیاسٹھ": 66, "سڑسٹھ": 67, "اڑسٹھ": 68, "انہتر": 69, "ستر": 70, "اکہتر": 71,
    "تہتر": 73, "چوہتر": 74, "پچھتر": 75, "چھہتر": 76, "ستتر": 77, "اٹھہتر": 78, "اناسی": 79,
    "اکاسی": 81, "اکیاسی": 81, "بیاسی": 82, "تراسی": 83, "چوراسی": 84, "پچاسی": 85, "چھیاسی": 86, "ستاسی": 87,
    "اٹھاسی": 88, "نواسی": 89, "نوے": 90, "اکانوے": 91, "اکیانوے": 91, "بانوے": 92, "ترانوے": 93, "چورانوے": 94,
    "پچانوے": 95, "چھیانوے": 96, "ستانوے": 97, "اٹھانوے": 98, "ننانوے": 99,
    # بہتر (72) and اسی (80) are left out: as "better" and "this very" they are far more common.
}
_EN_COUNT = {
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
    "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
    "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40,
    "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
}
_COUNT = {**_UR_COUNT, **_EN_COUNT}
_MULT = {"سو": 100, "ہزار": 1e3, "لاکھ": 1e5, "کروڑ": 1e7, "ارب": 1e9, "ملین": 1e6, "بلین": 1e9,
         "hundred": 100, "thousand": 1e3, "lakh": 1e5, "lakhs": 1e5, "lac": 1e5, "lacs": 1e5,
         "crore": 1e7, "crores": 1e7, "million": 1e6, "billion": 1e9}
_FRACTION = {"ہاف": 0.5, "آدھا": 0.5, "آدھی": 0.5, "آدھے": 0.5, "نصف": 0.5, "ڈیڑھ": 1.5, "اڑھائی": 2.5,
             "ڈھائی": 2.5, "اڈھائی": 2.5, "پون": 0.75, "پونا": 0.75, "پونی": 0.75, "چوتھائی": 0.25,
             "تہائی": 1 / 3, "half": 0.5, "quarter": 0.25}
_MODIFIER = {"سوا": 0.25, "پونے": -0.25, "ساڑھے": 0.5}     # + the count that follows
_PART = {"چوتھائی": 0.25, "تہائی": 1 / 3, "quarter": 0.25, "quarters": 0.25, "half": 0.5,
         "halves": 0.5, "third": 1 / 3, "thirds": 1 / 3}  # "three quarters", "تین چوتھائی"
_TIMES = {"once": 1, "twice": 2, "thrice": 3}
_NOT_HUNDRED_AFTER = {"کر", "جاتی", "جاتے", "جاتا", "جائیں", "گئے", "گیا", "گئی"}   # سو کر = having slept
_SOFT_WORDS = {"ایک", "one", "once"}   # "a/an": a lone one of these is not a quantity
# ... unless it counts one of these: ایک بوری یوریا is a dose, and dropping it must be caught.
_QUANTITY_UNITS = {"kg", "g", "mg", "bag", "maund", "ton", "ml", "l", "inch", "ft", "cm", "mm", "ppm", "%", "rs"}

_UR_MONTHS = {"تمبر": 9, "جنوری": 1, "فروری": 2, "مارچ": 3, "اپریل": 4, "مئی": 5, "مئ": 5, "جون": 6,
              "جولائی": 7, "جولائ": 7, "اگست": 8, "ستمبر": 9, "اکتوبر": 10, "نومبر": 11, "دسمبر": 12}
_EN_MONTHS = {"january": 1, "february": 2, "march": 3, "april": 4, "may": 5, "june": 6, "july": 7,
              "august": 8, "september": 9, "october": 10, "november": 11, "december": 12}
_EN_MONTH_ABBR = {"jan": 1, "feb": 2, "mar": 3, "apr": 4, "jun": 6, "jul": 7, "aug": 8, "sep": 9,
                  "sept": 9, "oct": 10, "nov": 11, "dec": 12}
_FIRST = {"یکم"}           # 1st of a month
_FIRST_OCR = {"کیم"}       # یکم as the OCR sometimes reads it; only before a month
_MONTH_CONTEXT = {"in", "of", "until", "till", "from", "by", "to", "early", "late", "mid", "end",
                  "during", "before", "after", "through", "and", "or", "since", "between", "beginning"}

_EN_UNITS = {
    "kg": "kg", "kgs": "kg", "kilogram": "kg", "kilograms": "kg", "kilogramme": "kg",
    "kilogrammes": "kg", "kilo": "kg", "kilos": "kg",
    "g": "g", "gm": "g", "gms": "g", "gram": "g", "grams": "g", "gramme": "g", "grammes": "g",
    "mg": "mg", "bag": "bag", "bags": "bag", "sack": "bag", "sacks": "bag",
    "maund": "maund", "maunds": "maund", "mound": "maund", "mounds": "maund", "mann": "maund",
    "ton": "ton", "tons": "ton", "tonne": "ton", "tonnes": "ton",
    "acre": "acre", "acres": "acre", "hectare": "hectare", "hectares": "hectare", "ha": "hectare",
    "kanal": "kanal", "kanals": "kanal", "marla": "marla", "marlas": "marla",
    "day": "day", "days": "day", "week": "week", "weeks": "week", "month": "month", "months": "month",
    "year": "year", "years": "year", "yr": "year", "yrs": "year", "hour": "hour", "hours": "hour",
    "hr": "hour", "hrs": "hour", "minute": "minute", "minutes": "minute", "min": "minute", "mins": "minute",
    "percent": "%", "mm": "mm", "millimetre": "mm", "millimetres": "mm", "millimeter": "mm",
    "millimeters": "mm", "cm": "cm", "centimetre": "cm", "centimetres": "cm", "centimeter": "cm",
    "centimeters": "cm", "m": "m", "metre": "m", "metres": "m", "meter": "m", "meters": "m",
    "inch": "inch", "inches": "inch", "ft": "ft", "feet": "ft", "foot": "ft", "ppm": "ppm",
    "celsius": "c", "centigrade": "c", "ml": "ml", "millilitre": "ml", "millilitres": "ml",
    "milliliter": "ml", "milliliters": "ml", "cc": "ml", "l": "l", "litre": "l", "litres": "l",
    "liter": "l", "liters": "l", "ltr": "l", "times": "times", "rupees": "rs", "rupee": "rs",
}
_EN_UNIT_PHRASES = {("per", "cent"): "%", ("degrees", "c"): "c", ("degree", "c"): "c",
                    ("degrees", "celsius"): "c", ("degree", "celsius"): "c",
                    ("degrees", "centigrade"): "c", ("degree", "centigrade"): "c",
                    ("square", "feet"): "sqft", ("square", "foot"): "sqft", ("sq", "ft"): "sqft",
                    ("square", "metres"): "sqm", ("square", "meters"): "sqm", ("sq", "m"): "sqm"}
_CURRENCY_BEFORE = {"rs", "pkr"}
_RANGE_WORDS = {"تا", "سے", "to", "till", "until", "through", "thru"}

_DASHES = re.compile("[‐‑‒–—−]")
_URDU_LETTERS = "ء-غف-يٮ-ۓەۮۯۺ-ۿ"
_TOKEN_RE = re.compile(
    r"(?P<num>(?<![A-Za-z0-9])(?:\d{1,3}(?:,\d{3})+(?!\d)|\d{1,3}(?:,\d{2})+,\d{3}(?!\d)|\d+)"
    r"(?:\.\d+)?)(?P<ord>(?:st|nd|rd|th)(?![A-Za-z]))?"
    r"|(?P<vulgar>[½¼¾])"
    r"|(?P<deg>[°º]\s?C(?![A-Za-z])|℃)"
    r"|(?P<pct>%)"
    rf"|(?P<word>[A-Za-z]+|[{_URDU_LETTERS}]+)"
    r"|(?P<dash>-+)"
    r"|(?P<punct>\S)"
)
_VULGAR = {"½": 0.5, "¼": 0.25, "¾": 0.75}

# Numbered-list markers: "1.", "2)", "3۔", "(4)", "5- " at the start of a line (after bullets, # or
# bold), and inline "... - 2- ..." bullets. Page and list numbering is not a quantity.
_LINE_MARKER = re.compile(r"(?m)^[ \t]*(?:[-*•#>][ \t*#>]*)?(\(\d{1,3}\)|\d{1,3}(?:[.)۔:]|-(?=\s)))(?=\s|$)")
# "... - 2- ..." after a word, or after a name already blanked out; not "40 - 45." (a range)
_INLINE_MARKER = re.compile(r"(?<!\d)\s[-•]\s+(\(?\d{1,2}(?:[.)۔]|-))(?=\s)")
# a bold heading that is a number and a name: **7 ہیگاری**
_BOLD_HEADING_NUMBER = re.compile(r"(?m)^\s*\*\*(\d{1,2})\s+[^\d*\n]{1,40}\*\*:?\s*$")
_EN_LETTER_LABEL = re.compile(r"(?<![\w-])[A-Z]-\d+(?![\d%]|\.\d)")
_SERIAL_HEADER = re.compile(r"^(نمبر شمار|نمبر|سیریل|s\.?\s?no\.?|sr\.?(\s?no\.?)?|no\.?|#|number|serial(\s?(no\.?|number))?)$",
                            re.IGNORECASE)
_TABLE_RULE = re.compile(r"\|\s*:?-{3,}:?\s*\|")
_RULE_LINE = re.compile(r"^\|(\s*:?-{3,}:?\s*\|)+$")
_ROW_FIRST_CELL = re.compile(r"(?:^\s*\||\|\s*\|)\s*(\d{1,3})\s*(?=\|)")

# A variety-style label: a word glued to a number by a hyphen, as in عروج-22 or Urooj-22. Its number
# is part of a name, not a quantity. Months, units and small words do not make labels.
_EN_LABEL = re.compile(r"(?<![\w-])([A-Za-z]{2,})-(\d+)(?!\d|\.\d)")
_UR_LABEL = re.compile(rf"(?<!\w)([{_URDU_LETTERS}]{{2,}})-(\d+)(?!\d|\.\d)")
_EN_LABEL_STOP = ({m.capitalize() for m in _EN_MONTHS} | {m.capitalize() for m in _EN_MONTH_ABBR}
                  | {"Mid", "Pre", "Post", "Rs", "Pkr", "No", "Nos", "Page", "Pages", "Table", "Fig",
                     "Figure", "Day", "Days", "Week", "Weeks", "Year", "Years", "Phase", "Stage", "Step",
                     "Late", "Early", "End", "Sr", "Ref", "Section", "Omega"})   # omega-3 = اومیگا 3
_UR_LABEL_STOP = set(_UR_MONTHS) | {"تا", "سے", "اور", "یا", "تک", "کے", "کی", "کا", "میں", "فی", "ہے",
                                    "ہیں", "کریں", "کر", "پر", "کو", "نمبر", "صفحہ", "بعد", "قبل", "پہلے",
                                    "تقریبا", "وسط", "آخر", "شروع", "یکم"}
_NAME_SEP = r"[\s\-‐-—−۔.]*"


@dataclass
class _Tok:
    kind: str          # num, vulgar, deg, pct, word, dash, punct
    text: str
    start: int
    end: int
    value: float = 0.0
    ordinal: bool = False

    @property
    def low(self) -> str:
        return self.text.lower()


@dataclass
class _Num:
    value: float
    start: int          # token index range [start, end)
    end: int
    count: float = 0.0  # value before the last multiplier
    scale: float = 1.0  # the last multiplier (لاکھ, thousand ...), 1 when none
    word_only: bool = False
    ordinal: bool = False
    unit: str | None = None
    high: float | None = None   # set for a range
    ordinal_hi: bool = False
    article: bool = False       # "a bag": may stand for "1 bag", is never a number of its own


@dataclass
class _Month:
    month: int
    start: int
    end: int
    used: bool = False


@lru_cache(maxsize=1)
def _unit_phrases() -> tuple[tuple[tuple[str, ...], str], ...]:
    out = []
    for unit, forms in load_glossary().units.items():
        for form in forms:
            words = tuple(normalize_urdu(form).split())
            if words and words != ("%",):
                out.append((words, unit))
    for words, unit in _EN_UNIT_PHRASES.items():
        out.append((words, unit))
    return tuple(sorted(out, key=lambda p: -len(p[0])))


@lru_cache(maxsize=1)
def _unit_words() -> frozenset[str]:
    return frozenset(w for words, _ in _unit_phrases() for w in words)


@lru_cache(maxsize=1)
def _variety_regex() -> re.Pattern | None:
    """Every variety spelling that carries a number, with any separator between its parts."""
    names = set()
    for by_name in load_glossary().varieties.values():
        for english, spellings in by_name.items():
            names.update({english, english.upper(), *spellings})
    patterns = []
    for name in names:
        name = normalize_urdu(name)
        parts = [p for chunk in re.split(r"[\s\-‐-—−۔.]+", name) if chunk
                 for p in re.findall(r"\d+|\D+", chunk)]
        digit_at = [i for i, p in enumerate(parts) if p.isdigit()]
        if not digit_at or len(parts) == 1:        # no number, or a bare number ("1847")
            continue
        parts = parts[: digit_at[-1] + 1]
        patterns.append(_NAME_SEP.join(re.escape(p) for p in parts))
    if not patterns:
        return None
    patterns.sort(key=len, reverse=True)
    return re.compile(r"(?<!\w)(?:" + "|".join(patterns) + r")(?!\d|\.\d)")


def _mask(text: str, skip_names: bool) -> str:
    """Blank out (same length) what looks like a number but is not a quantity."""
    names: list[tuple[int, int]] = []
    if skip_names:
        rx = _variety_regex()
        if rx is not None:
            names += [m.span() for m in rx.finditer(text)]
        names += [m.span() for m in _EN_LABEL.finditer(text) if m.group(1).capitalize() not in _EN_LABEL_STOP
                  and m.group(1).lower() not in _EN_UNITS and m.group(1).lower() not in _EN_COUNT
                  and (m.group(1)[0].isupper() or len(m.group(1)) >= 3)]
        # one capital letter: T-96 (a melon), not N-46% or a dose
        names += [m.span() for m in _EN_LETTER_LABEL.finditer(text)]
        names += [m.span() for m in _UR_LABEL.finditer(text)
                  if m.group(1) not in _UR_LABEL_STOP and m.group(1) not in _unit_words()]
    # table serial columns on the text as written: a blanked name at the start of a line ("GSR-6 | ...")
    # must not turn it into a table line on one side only (rice 0059)
    marks = _serial_cells(text)
    text = _blank(text, names)
    # numbering, found once the names are gone: "- 1- سرگودھا نیپئر-2022 - 2- ..." has a "2-" bullet
    marks += [m.span(1) for m in _LINE_MARKER.finditer(text)]
    marks += [m.span(1) for m in _INLINE_MARKER.finditer(text)]
    marks += [m.span(1) for m in _BOLD_HEADING_NUMBER.finditer(text)]
    return _blank(text, marks)


def _blank(text: str, spans: list[tuple[int, int]]) -> str:
    if not spans:
        return text
    chars = list(text)
    for a, b in spans:
        for k in range(a, b):
            if chars[k] != "\n":
                chars[k] = " "
    return "".join(chars)


def _serial_cells(text: str) -> list[tuple[int, int]]:
    """The serial-number column of markdown tables: whose header starts with نمبر شمار / No. / Sr. /
    Serial Number, or - for a table cut off from its header, as a passage that starts mid-table -
    whose rows are numbered consecutively (9, 10, 11 ...) through the block of table lines."""
    out: list[tuple[int, int]] = []
    block: list[tuple[int, int, int]] = []        # (start, end, number) of row-first cells not yet taken
    serial = False
    pos = 0

    def close_block() -> None:
        numbers = [n for _, _, n in block]
        if len(numbers) >= 2 and all(b == a + 1 for a, b in zip(numbers, numbers[1:])):
            out.extend((a, b) for a, b, _ in block)
        block.clear()

    lines = text.split("\n")
    for k, line in enumerate(lines):
        stripped = line.strip()
        if not stripped.startswith("|"):
            close_block()
            serial = False
            pos += len(line) + 1
            continue
        header_end = -1
        next_is_rule = k + 1 < len(lines) and bool(_RULE_LINE.match(lines[k + 1].strip()))
        if (_TABLE_RULE.search(line) and not _RULE_LINE.match(stripped)) or next_is_rule:
            # this line starts a table (a one-line table carries its rule; otherwise the rule is next)
            first = stripped.strip("|").split("|")[0].strip()
            serial = bool(_SERIAL_HEADER.match(first))
            header_end = line.find("|", line.find("|") + 1)
        for m in _ROW_FIRST_CELL.finditer(line):
            if m.start(1) <= header_end:
                continue
            span = (pos + m.start(1), pos + m.end(1))
            if serial:
                out.append(span)
            else:
                block.append((*span, int(m.group(1))))
        pos += len(line) + 1
    close_block()
    return out


def _tokenize(text: str) -> list[_Tok]:
    toks = []
    for m in _TOKEN_RE.finditer(text):
        kind = m.lastgroup
        if kind == "ord":
            kind = "num"
        tok = _Tok(kind="num" if m.group("num") else kind, text=m.group(0), start=m.start(), end=m.end())
        if m.group("num"):
            tok.value = float(m.group("num").replace(",", ""))
            tok.ordinal = bool(m.group("ord"))
        elif kind == "vulgar":
            tok.value = _VULGAR[m.group(0)]
        toks.append(tok)
    return toks


def _count_at(toks: list[_Tok], j: int) -> float | None:
    """The plain count at token j (digits or a number word), for سوا / پونے / ساڑھے."""
    if j >= len(toks):
        return None
    t = toks[j]
    if t.kind == "num" and not t.ordinal:
        return t.value
    if t.kind == "word" and t.low in _COUNT:
        return float(_COUNT[t.low])
    return None


def _words(toks: list[_Tok], j: int, n: int) -> list[str]:
    return [t.low if t.kind == "word" else "" for t in toks[j:j + n]]


def _slash_fraction(toks: list[_Tok], j: int) -> float | None:
    """A written fraction at token j: 1/4, 3/4, 1/3 (no spaces, both whole, at most 10 below the
    line). 500/240 and 22.88/0.6 are two numbers."""
    if j + 2 >= len(toks):
        return None
    a, slash, b = toks[j], toks[j + 1], toks[j + 2]
    if (slash.text != "/" or b.kind != "num" or a.ordinal or b.ordinal
            or slash.start != a.end or b.start != slash.end):
        return None
    if a.value != int(a.value) or b.value != int(b.value) or not 0 < a.value < b.value <= 10:
        return None
    if j + 3 < len(toks) and toks[j + 3].text == "/" and toks[j + 3].start == b.end:
        return None                             # a date such as 1/4/2024
    return a.value / b.value


def _read_number(toks: list[_Tok], i: int) -> _Num | None:
    """One number starting at token i: digits, number words, fractions and multipliers combined
    (ایک کروڑ 60 لاکھ, آٹھ لاکھ پنتالیس ہزار دو سو پانچ, one and a half, 35 ہزار, 16 million)."""
    n = len(toks)
    j = i
    total = 0.0
    cur: float | None = None
    after_hundred = False
    tens_word = False
    big = 0.0            # the last multiplier >= 1000 applied
    scale = 1.0
    count_before = 0.0
    word_only = True
    ordinal = False
    while j < n:
        t = toks[j]
        if t.kind == "num":
            frac = _slash_fraction(toks, j)
            if cur is not None:
                # "1 1/2": a whole number and a fraction
                if frac is not None and cur == int(cur) and not after_hundred and total == 0:
                    cur += frac
                    j += 3
                break
            if frac is not None:                # 1/4 بوری = 0.25 bag
                cur, word_only = frac, False
                j += 3
                continue
            cur, word_only, ordinal = t.value, False, t.ordinal
            j += 1
            if j < n and toks[j].kind == "vulgar" and toks[j].start - t.end <= 1:
                cur += toks[j].value
                j += 1
            if ordinal:
                break
            continue
        if t.kind == "vulgar":
            if cur is not None:
                break
            cur, word_only = t.value, False
            j += 1
            continue
        if t.kind != "word":
            break
        w = t.low
        if w in _COUNT:
            v = float(_COUNT[w])
            if cur is None and j == i and i > 0 and toks[i - 1].low == "all" and w in _EN_COUNT:
                break                                   # "all three" (تینوں): which ones, not how many
            if cur is None:
                cur = v
                tens_word = w in _EN_COUNT and v >= 20
            elif after_hundred and v < 100:
                cur += v
                after_hundred = False
                tens_word = w in _EN_COUNT and v >= 20 and v % 10 == 0   # eight hundred forty-five
            elif tens_word and v < 10:
                cur += v
                tens_word = False
            else:
                break
            j += 1
            continue
        if w in _MODIFIER and cur is None:
            nxt = _count_at(toks, j + 1)
            if nxt is not None:
                cur, word_only = nxt + _MODIFIER[w], False
                j += 2
                continue
            if w == "سوا" and i > 0 and j == i and toks[i - 1].low in ("کے", "کی", "اس"):
                break                                   # کسان باسمتی کے سوا: except Kissan Basmati
            if w == "سوا":
                cur, word_only = 1.25, False
                j += 1
                continue
            break
        if w in _PART and cur is not None and not after_hundred and cur <= 10:
            cur, word_only = cur * _PART[w], False
            j += 1
            continue
        if w in _FRACTION and cur is None and total == 0:
            cur, word_only = _FRACTION[w], False
            j += 1
            continue
        if w == "and" and cur is not None:
            nxt = _words(toks, j + 1, 3)
            if nxt[:2] == ["a", "half"] or nxt[:1] == ["half"]:
                cur += 0.5
                j += 3 if nxt[0] == "a" else 2
                word_only = False
                continue
            if nxt[:2] == ["a", "quarter"]:
                cur += 0.25
                j += 3
                word_only = False
                continue
            if nxt[:1] == ["three"] and nxt[1:2] and nxt[1] in ("quarter", "quarters"):
                cur += 0.75
                j += 3
                word_only = False
                continue
            if after_hundred and nxt[:1] and nxt[0] in _EN_COUNT:
                j += 1
                continue
            break
        if w in _MULT:
            if w == "سو" and j + 1 < n and toks[j + 1].low in _NOT_HUNDRED_AFTER:
                break
            if w in ("لاکھ", "کروڑ", "ارب", "lakhs", "lacs", "crores") and cur is None and total == 0:
                break               # the town Karor (کروڑ); "worth lakhs of rupees" - no count, no quantity
            m = _MULT[w]
            c = cur if cur is not None else 1.0
            if m == 100:
                if cur is not None and cur >= 100:
                    break
                cur = c * 100
                after_hundred = True
                count_before, scale = c, 100.0
            else:
                if big and m >= big:
                    break
                total += c * m
                big = m
                count_before, scale = c, m
                cur = None
                after_hundred = False
            word_only = False
            j += 1
            continue
        break
    if j == i or (cur is None and total == 0):
        return None
    value = total + (cur or 0.0)
    if scale == 1.0:
        count_before = value
    return _Num(value=value, start=i, end=j, count=count_before, scale=scale,
                word_only=word_only, ordinal=ordinal)


_JOINED_WORDS = re.compile(
    r"(?<!\w)(دو|ہزار|کرائی|نو|چار) (بارہ|دھے|دھیا|دھی|دانی|سو|خیز|پائی|فصلاتی|فصلی)(?!\w)")
_JOINED_PAIRS = {("دو", "بارہ"), ("دو", "دھے"), ("دو", "دھیا"), ("دو", "دھی"), ("ہزار", "دانی"), ("کرائی", "سو"),
                 ("نو", "خیز"), ("چار", "پائی"), ("دو", "فصلاتی"), ("دو", "فصلی")}
_LIST_LINKS = {",", "-", "|", "/", "and", "or", "to", "till", "until", "through"}


def _next_to_month(toks: list[_Tok], j: int) -> bool:
    """Another month (not may / march) next to token j, across list links: "February, March and July",
    "| March - April |", "March to July", "| December | March |"."""
    for step in (-1, 1):
        k = j + step
        while 0 <= k < len(toks) and toks[k].low in _LIST_LINKS and abs(k - j) <= 3:
            k += step
        if 0 <= k < len(toks) and toks[k].kind == "word" \
                and toks[k].low in _EN_MONTHS and toks[k].low not in ("may", "march"):
            return True
    return False


def _month_of(toks: list[_Tok], j: int) -> int | None:
    """The month named at token j, if the word is a month in this place."""
    t = toks[j]
    if t.kind != "word":
        return None
    w = t.low
    if t.text in _UR_MONTHS:
        return _UR_MONTHS[t.text]
    if t.text.startswith("و") and t.text[1:] in _UR_MONTHS:        # جولائی واگست: "and August" glued
        return _UR_MONTHS[t.text[1:]]
    prev = toks[j - 1] if j > 0 else None
    nxt = toks[j + 1] if j + 1 < len(toks) else None
    near_number = (prev is not None and prev.kind == "num") or (nxt is not None and nxt.kind == "num") \
        or (nxt is not None and nxt.text == "." and j + 2 < len(toks) and toks[j + 2].kind == "num")
    if w in _EN_MONTHS:
        if w in ("may", "march"):
            # the verbs "may" and "march": only a capitalised word near a number or after a date word
            near_month = _next_to_month(toks, j)
            return _EN_MONTHS[w] if t.text[0].isupper() and (
                near_number or near_month or (prev is not None and prev.low in _MONTH_CONTEXT)) else None
        return _EN_MONTHS[w]
    if w in _EN_MONTH_ABBR and near_number:
        return _EN_MONTH_ABBR[w]
    return None


def _unit_at(toks: list[_Tok], j: int, value: float) -> tuple[str | None, int]:
    """The unit that follows a number at token j, and the index after it."""
    n = len(toks)
    k = j
    if value != int(value):                       # "half a bag", "three quarters of a bag"
        skipped = 0
        while k < n and skipped < 2 and toks[k].kind == "word" and toks[k].low in ("a", "an", "of"):
            k += 1
            skipped += 1
    if k >= n:
        return None, j
    t = toks[k]
    if t.kind == "pct":
        return "%", k + 1
    if t.kind == "deg":
        return "c", k + 1
    if t.kind != "word":
        return None, j
    for words, unit in _unit_phrases():
        if all(k + i < n and toks[k + i].kind in ("word", "pct") and toks[k + i].low == w
               for i, w in enumerate(words)):
            return unit, k + len(words)
    if t.text in ("C", "L"):
        return t.text.lower(), k + 1
    if t.low in _EN_UNITS and t.text not in ("C", "c"):
        return _EN_UNITS[t.low], k + 1
    return None, j


def _attach(toks: list[_Tok], seq: list) -> None:
    """Give each number its date (a month next to it) or its unit."""
    for idx, item in enumerate(seq):
        if not isinstance(item, _Num) or item.article:
            continue
        day_like = item.scale == 1.0 and item.value == int(item.value) and 1 <= item.value <= 31
        nxt = seq[idx + 1] if idx + 1 < len(seq) else None
        nxt2 = seq[idx + 2] if idx + 2 < len(seq) else None
        if day_like and isinstance(nxt, _Month) and not nxt.used:
            item.unit, nxt.used, item.end = f"month:{nxt.month}", True, nxt.end
            continue
        if (day_like and isinstance(nxt, _Tok) and nxt.low == "of" and isinstance(nxt2, _Month)
                and not nxt2.used):
            item.unit, nxt2.used, item.end = f"month:{nxt2.month}", True, nxt2.end
            continue
        unit, after = _unit_at(toks, item.end, item.value)
        prev = seq[idx - 1] if idx > 0 else None
        if day_like and unit is None and isinstance(prev, _Month) and not prev.used:
            item.unit, prev.used, item.start = f"month:{prev.month}", True, prev.start
            continue
        if unit is not None:
            item.unit, item.end = unit, after
            continue
        before = [s for s in seq[max(0, idx - 2):idx] if isinstance(s, _Tok)]
        if before and (before[-1].low in _CURRENCY_BEFORE
                       or (before[-1].text == "." and len(before) > 1 and before[-2].low in _CURRENCY_BEFORE)):
            item.unit = "rs"


def _units_ok(a: str | None, b: str | None) -> bool:
    return a is None or b is None or a == b


def _is_connector(seq: list, k: int, a: _Num) -> bool:
    item = seq[k] if k < len(seq) else None
    if not isinstance(item, _Tok):
        return False
    if item.kind == "dash" or (item.kind == "word" and item.low in _RANGE_WORDS):
        return True
    if item.kind == "word" and item.low == "and":           # between X and Y
        before = [s for s in seq[max(0, k - 4):k] if isinstance(s, _Tok)]
        return any(s.low == "between" for s in before)
    return False


def _ranges(seq: list) -> list:
    """Join "A تا B", "A-B", "A to B", "between A and B" into ranges; split N-P-K chains (64-46-25)."""
    out: list = []
    k = 0
    while k < len(seq):
        a = seq[k]
        b = seq[k + 2] if k + 2 < len(seq) else None
        if not (isinstance(a, _Num) and isinstance(b, _Num) and not a.article and not b.article
                and _is_connector(seq, k + 1, a)):
            out.append(a)
            k += 1
            continue
        c = seq[k + 4] if k + 4 < len(seq) else None
        if (seq[k + 1].kind == "word" and a.unit and not b.unit and isinstance(c, _Num) and not c.article
                and _is_connector(seq, k + 3, b) and seq[k + 3].kind == "word"):
            # ایک ایکڑ سے 10 سے 12 ٹن: "from one acre, 10 to 12 tons" - B starts its own range
            out.append(a)
            k += 1
            continue
        dash = seq[k + 1].kind == "dash"
        if dash and k + 4 < len(seq) and isinstance(seq[k + 3], _Tok) and seq[k + 3].kind == "dash" \
                and isinstance(seq[k + 4], _Num):
            # a chain of three or more: separate figures (N-P-K 64-46-25)
            while k < len(seq) and isinstance(seq[k], _Num):
                out.append(seq[k])
                if k + 2 < len(seq) and isinstance(seq[k + 1], _Tok) and seq[k + 1].kind == "dash" \
                        and isinstance(seq[k + 2], _Num):
                    k += 2
                else:
                    k += 1
                    break
            continue
        year = None
        if dash and a.unit is None and b.unit is None and a.scale == b.scale == 1.0:
            av, bv = a.value, b.value
            if 1000 <= av <= 2999 and 0 <= bv <= 99 and av == int(av) and bv == (av + 1) % 100:
                year = (av, av + 1)                              # 2023-24
            elif 1000 <= bv <= 2999 and 0 <= av <= 99 and bv == int(bv) and av == (bv + 1) % 100:
                year = (bv, bv + 1)                              # 24-2023, as RTL text stores it
        if year is None and not _units_ok(a.unit, b.unit):
            out.append(a)                                        # 21 نومبر تا 10 دسمبر: two dates
            k += 1
            continue
        if year is not None:
            low, high = year
        else:
            av = a.value
            if b.scale > 1 and a.scale == 1.0 and av <= b.count:   # 50 تا 60 ہزار
                av *= b.scale
            low, high = min(av, b.value), max(av, b.value)
        joined = _Num(value=low, high=high, start=a.start, end=b.end, unit=b.unit or a.unit,
                      ordinal=a.ordinal, ordinal_hi=b.ordinal)
        out.append(joined)
        k += 3
    return out


def _text_of(text: str, toks: list[_Tok], start: int, end: int) -> str:
    if start >= end or end > len(toks):
        return ""
    return text[toks[start].start:toks[end - 1].end]


def _spans(text: str, lang: str, skip_names: bool) -> list[tuple[NumberSpan, bool, bool]]:
    """(span, soft, article) in text order. Soft: may be on one side only. Article: "a bag"."""
    if lang not in ("en", "ur"):
        raise ValueError(f"lang must be 'en' or 'ur', not {lang!r}")
    norm = normalize_urdu(text)
    # ہزارٹن: a multiplier glued to its unit by the OCR (maize plan)
    norm = re.sub(r"(?<!\w)(ہزار|لاکھ|کروڑ)(ٹن|ایکڑ|ہیکٹر|من)(?!\w)", r"\1 \2", norm)
    masked = _mask(_DASHES.sub("-", norm), skip_names)
    masked = re.sub(r"(?i)\bhalf-(?=[a-z])", "     ", masked)           # half-moon, half-ripe: not 0.5
    masked = re.sub(r"(?<=[A-Za-z])-(?=[A-Za-z])", " ", masked)      # twenty-five, mid-November
    # Urdu words split in two by the OCR, whose first half is a number word: دو بارہ (دوبارہ, again),
    # دو دھے / دو دھیا (milky). Joined, the space moved behind, so every offset stays the same.
    # Also words and names whose first part is a number word: ہزار دانی (a weed), کرائی سو پرلا
    # (Chrysoperla), نو خیز (newly sprouted), چار پائی (a bed), دو فصلاتی / دو فصلی (double-cropping).
    masked = _JOINED_WORDS.sub(lambda m: m.group(1) + m.group(2) + " " if (m.group(1), m.group(2)) in _JOINED_PAIRS
                               else m.group(0), masked)
    masked = re.sub(r"(?<=\d):\d\d(?!\d)", "   ", masked)                # 8:00 AM is 8
    toks = _tokenize(masked)

    seq: list = []
    i = 0
    while i < len(toks):
        t = toks[i]
        if t.kind == "word" and (t.text in _FIRST or t.text in _FIRST_OCR):
            m = _month_of(toks, i + 1) if i + 1 < len(toks) else None
            if t.text in _FIRST or m is not None:
                seq.append(_Num(value=1.0, start=i, end=i + 1, count=1.0))
                i += 1
                continue
        if t.kind == "word" and t.text == "عشرہ":                    # ہفتہ عشرہ: a week to ten days
            seq.append(_Num(value=10.0, start=i, end=i + 1, count=10.0, unit="day"))
            i += 1
            continue
        if t.kind == "word" and t.low in _TIMES:
            seq.append(_Num(value=float(_TIMES[t.low]), start=i, end=i + 1, count=float(_TIMES[t.low]),
                            unit="times", word_only=t.low == "once"))
            i += 1
            continue
        # not in "half a bag", "three quarters of a bag": that "a" belongs to the fraction
        of = bool(seq) and isinstance(seq[-1], _Tok) and seq[-1].low == "of"
        after_number = bool(seq) and isinstance(seq[-2 if of and len(seq) > 1 else -1], _Num)
        if t.kind == "word" and t.text == "فی" and not after_number:
            # فی لٹر پانی "per litre of water": English may write "1 litre" or "per litre", like "a bag"
            unit, after = _unit_at(toks, i + 1, 1.0)
            if unit in _QUANTITY_UNITS or unit in ("acre", "hectare", "kanal", "marla"):
                seq.append(_Num(value=1.0, start=i, end=after, count=1.0, unit=unit, article=True))
                i = after
                continue
        if t.kind == "word" and t.low in ("a", "an") and not after_number:
            unit, after = _unit_at(toks, i + 1, 1.0)
            if unit is None and i + 1 < len(toks) and toks[i + 1].kind == "word" \
                    and toks[i + 1].low not in _COUNT and toks[i + 1].low not in _FRACTION:
                unit, after = _unit_at(toks, i + 2, 1.0)        # "a plastic bag"
            if unit in _QUANTITY_UNITS:
                seq.append(_Num(value=1.0, start=i, end=after, count=1.0, unit=unit, article=True))
                i = after
                continue
        num = _read_number(toks, i)
        if num is not None:
            seq.append(num)
            i = num.end
            continue
        month = _month_of(toks, i)
        if month is not None:
            seq.append(_Month(month=month, start=i, end=i + 1))
        else:
            seq.append(t)
        i += 1

    _attach(toks, seq)
    # the unit and month tokens a number took are no longer between it and its range partner
    index = {id(t): k for k, t in enumerate(toks)}
    taken = {k for item in seq if isinstance(item, _Num) for k in range(item.start, item.end)}
    seq = [item for item in seq
           if not (isinstance(item, _Tok) and index[id(item)] in taken)
           and not (isinstance(item, _Month) and item.used)]
    seq = _ranges(seq)

    out: list[tuple[int, NumberSpan, bool, bool]] = []
    for item in seq:
        if isinstance(item, _Month) and not item.used:
            out.append((item.start, NumberSpan(0.0, 0.0, f"month:{item.month}", toks[item.start].text), False, False))
        if not isinstance(item, _Num):
            continue
        is_date = bool(item.unit and item.unit.startswith("month:"))
        if (item.ordinal or item.ordinal_hi) and not is_date:
            continue                               # "1st irrigation": an ordinal, not a quantity
        high = item.value if item.high is None else item.high
        soft = item.article or (item.word_only and item.high is None and item.value == 1 and not is_date
                                and item.unit not in _QUANTITY_UNITS and toks[item.start].low in _SOFT_WORDS)
        span = NumberSpan(round(item.value, 6), round(high, 6), item.unit,
                          _text_of(norm, toks, item.start, item.end))
        out.append((item.start, span, soft, item.article))
    out.sort(key=lambda r: r[0])
    return [(span, soft, article) for _, span, soft, article in out]


def extract_numbers(text: str, lang: str, *, skip_names: bool = True) -> list[NumberSpan]:
    """Every quantity in `text` (lang "en" or "ur"; both vocabularies are read either way).

    Not quantities, and left out: list and table-serial numbering, ordinals that are not dates
    ("1st irrigation"), and with skip_names the number in a variety name (عروج-22, Urooj-22,
    Faisalabad 2008 - from the glossary and any Word-NN label).
    """
    return [span for span, _, article in _spans(text, lang, skip_names) if not article]


def _close(a: float, b: float) -> bool:
    return abs(a - b) <= max(0.005, abs(a) * 1e-9)


def _same(s: NumberSpan, t: NumberSpan) -> bool:
    if s.unit and s.unit.startswith("month:") and s.low == 0 and s.high == 0:
        return t.unit == s.unit                     # a month named alone: any mention of that month
    if t.unit and t.unit.startswith("month:") and t.low == 0 and t.high == 0:
        return s.unit == t.unit
    return _close(s.low, t.low) and _close(s.high, t.high) and _units_ok(s.unit, t.unit)


def _has_value(x: float, unit: str | None, others: list[NumberSpan]) -> bool:
    return any((_close(o.low, x) or _close(o.high, x)) and _units_ok(o.unit, unit) for o in others)


def _covered(s: NumberSpan, others: list[NumberSpan]) -> bool:
    if any(_same(s, o) for o in others):
        return True
    if s.unit and s.unit.startswith("month:") and s.low == 0:
        return False
    if not _close(s.low, s.high):                   # a range written as its two ends
        return _has_value(s.low, s.unit, others) and _has_value(s.high, s.unit, others)
    return any(not _close(o.low, o.high) and (_close(o.low, s.low) or _close(o.high, s.low))
               and _units_ok(o.unit, s.unit) for o in others)


def _describe(span: NumberSpan) -> str:
    value = f"{span.low:g}" if _close(span.low, span.high) else f"{span.low:g}-{span.high:g}"
    if span.unit and span.unit.startswith("month:") and span.low == 0:
        value = ""
    unit = f" {span.unit}" if span.unit else ""
    return f"{value}{unit} ({span.text})".strip()


def numbers_match(source_text: str, translated_text: str) -> tuple[bool, dict]:
    """Does the English translation carry exactly the numbers of the Urdu source?

    True when every number of the source is in the translation (same value or range; the unit is
    compared when both sides have one) and the translation adds no number the source lacks. A range
    may be written as its two ends ("1 November to 20 November" = "1-20 November"). A lone "one" /
    ایک / "once" may appear on one side only ("an important crop" for ایک اہم فصل) unless it counts a
    quantity: ایک بوری must be "1 bag", "one bag" or "a bag".
    details = {"missing": [...], "extra": [...], "matched": n}.
    """
    source = _spans(source_text, "ur", True)
    target = _spans(translated_text, "en", True)
    src = [s for s, _, _ in source]
    tgt = [t for t, _, _ in target]
    missing = [_describe(s) for s, soft, _ in source if not soft and not _covered(s, tgt)]
    extra = [_describe(t) for t, soft, _ in target if not soft and not _covered(t, src)]
    matched = sum(1 for s in src if _covered(s, tgt))
    return (not missing and not extra), {"missing": missing, "extra": extra, "matched": matched}
