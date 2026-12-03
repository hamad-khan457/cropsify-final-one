"""Which crops a question names, in English, Urdu or Roman Urdu.

Most Pakistani crop guidance in the knowledge base is in Urdu (the Punjab production
plans), so an English question - "When should wheat be sown?" - shares no words with
the passage that answers it, and English generic sources (FAO guides, the pest table)
outrank it. Knowing the question is about wheat lets search rank wheat passages
higher without filtering everything else out (kb_search: the crop ranking).

A deliberately small lexicon, longest phrase first so "moong phali" (groundnut) is not
read as "moong" (mung bean). Left out on purpose: Urdu جو (barley), which is also the
everyday word "which", and "pepper", which is as often black pepper as chilli.
"""
from __future__ import annotations

import re

from app.text_tools import normalize_urdu

ALIASES: dict[str, tuple[str, ...]] = {
    "wheat": ("wheat", "gandum", "gundum", "گندم"),
    "rice_basmati": ("rice", "paddy", "basmati", "chawal", "chaawal", "dhaan", "dhan", "munji",
                     "دھان", "چاول", "باسمتی", "مونجی"),
    "maize": ("maize", "corn", "makai", "makki", "مکئی", "مکی"),
    "cotton": ("cotton", "kapas", "phutti", "narma", "کپاس", "پھٹی", "نرمہ"),
    "sugarcane": ("sugarcane", "cane", "ganna", "ganne", "kamad", "kamaad", "گنا", "گنے", "کماد"),
    "chickpea": ("chickpea", "chickpeas", "gram", "chana", "chane", "چنا", "چنے"),
    "lentil": ("lentil", "lentils", "masoor", "masur", "مسور"),
    "mungbean": ("mung", "moong", "mungbean", "mash", "mung bean", "مونگ", "ماش"),
    "mustard_rapeseed": ("mustard", "rapeseed", "canola", "raya", "sarson", "sarsoon", "toria",
                         "سرسوں", "رایا", "کینولا", "توریا"),
    "sunflower": ("sunflower", "suraj mukhi", "surajmukhi", "سورج مکھی"),
    "groundnut": ("groundnut", "groundnuts", "peanut", "peanuts", "moong phali", "mungphali",
                  "moongphali", "مونگ پھلی"),
    "potato": ("potato", "potatoes", "aloo", "alu", "آلو"),
    "onion": ("onion", "onions", "piyaz", "pyaz", "پیاز"),
    "tomato": ("tomato", "tomatoes", "tamatar", "ٹماٹر"),
    "chilli": ("chilli", "chillies", "chili", "chilies", "mirch", "مرچ"),
    "sorghum": ("sorghum", "jowar", "jawar", "جوار"),
    "pearl_millet": ("millet", "pearl millet", "bajra", "bajre", "باجرہ", "باجرے", "باجرا"),
    "barley": ("barley", "jau"),
    "soybean": ("soybean", "soybeans", "soya", "سویابین", "سوئابین"),
    "berseem": ("berseem", "barseem", "برسیم"),
}
# "rice" is both rice crops; they share every guide.
ALSO = {"rice_basmati": ("rice_coarse",)}

_WORD = re.compile(r"[^\W_]+", re.UNICODE)
_PHRASES: list[tuple[tuple[str, ...], str]] = sorted(
    ((tuple(_WORD.findall(alias.lower())), crop) for crop, aliases in ALIASES.items() for alias in aliases),
    key=lambda pc: -len(pc[0]))


def detect(query: str) -> list[str]:
    """Crop ids named in the question, in the order they first appear."""
    words = _WORD.findall(normalize_urdu(query).lower())
    taken = [False] * len(words)
    found: list[tuple[int, str]] = []
    for phrase, crop in _PHRASES:
        n = len(phrase)
        for i in range(len(words) - n + 1):
            if tuple(words[i:i + n]) == phrase and not any(taken[i:i + n]):
                taken[i:i + n] = [True] * n
                found.append((i, crop))
    out: list[str] = []
    for _, crop in sorted(found):
        for c in (crop, *ALSO.get(crop, ())):
            if c not in out:
                out.append(c)
    return out
