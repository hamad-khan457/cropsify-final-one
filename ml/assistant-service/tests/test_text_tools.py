"""app/text_tools.py and data/glossary.json (contracts sections 1 and 2). Unit tests, no database.

The Urdu lines are copied from the Punjab production plans in data/knowledge_base/chunks.jsonl;
test_the_urdu_lines_are_real_lines_from_the_plans keeps them honest.
"""
from __future__ import annotations

import json
from pathlib import Path

import pytest

from app.text_tools import (NumberSpan, extract_numbers, load_glossary, normalize_urdu,
                            numbers_match)

DATA = Path(__file__).resolve().parents[1] / "data"
TOPIC_IDS = {"sowing_time", "seed_rate", "varieties", "land_preparation", "fertilizer", "irrigation",
             "weeds", "pests", "diseases", "harvest", "storage", "general"}

M = {name: f"month:{n}" for n, name in enumerate(
    ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"], start=1)}

# (real line from the plans, expected spans as (low, high, unit))
URDU_LINES = [
    # wheat sowing time, irrigated and rainfed
    ("آبپاش علاقوں میں گندم کا بہترین وقت کاشت یکم تا 20 نومبر ہے تاہم 30 نومبر تک کاشت کی جاسکتی ہے",
     [(1, 20, M["nov"]), (30, 30, M["nov"])]),
    ("بارانی علاقوں میں گندم کا سفارش کردہ وقت کاشت 15 اکتوبر تا 15 نومبر ہے",
     [(15, 15, M["oct"]), (15, 15, M["nov"])]),
    # wheat seed-rate table rows
    ("| یکم نومبر تا 20 نومبر | 40 تا 45 کلوگرام فی ایکڑ | | 21 نومبر تا 10 دسمبر | 50 کلوگرام فی ایکڑ |",
     [(1, 20, M["nov"]), (40, 45, "kg"), (21, 21, M["nov"]), (10, 10, M["dec"]), (50, 50, "kg")]),
    # wheat fertilizer table: ڈیڑھ, پونے دو, سوا, پونے تین, پونے چار, سوا دو, سوا تین
    ("دو بوری ڈی اے پی + دو بوری یوریا + ایک بوری ایس او پی / ایم او پی یا پانچ بوری ایس ایس پی (18 فیصد) "
     "+ پونے تین بوری یوریا",
     [(2, 2, "bag"), (2, 2, "bag"), (1, 1, "bag"), (5, 5, "bag"), (18, 18, "%"), (2.75, 2.75, "bag")]),
    ("ڈیڑھ بوری ڈی اے پی + پونے دو بوری یوریا + ایک بوری ایس او پی / ایم او پی یا پونے چار بوری ایس ایس پی "
     "(18 فیصد) + سوا دو بوری یوریا",
     [(1.5, 1.5, "bag"), (1.75, 1.75, "bag"), (1, 1, "bag"), (3.75, 3.75, "bag"), (18, 18, "%"),
      (2.25, 2.25, "bag")]),
    ("سوا بوری ڈی اے پی + ڈیڑھ بوری یوریا + ایک بوری ایس او پی / ایم او پی یا سوا تین بوری ایس ایس پی "
     "(18 فیصد) + دو بوری یوریا",
     [(1.25, 1.25, "bag"), (1.5, 1.5, "bag"), (1, 1, "bag"), (3.25, 3.25, "bag"), (18, 18, "%"),
      (2, 2, "bag")]),
    ("ایک بوری ڈی اے پی + ایک بوری یوریا + آدھی بوری ایس او پی / ایم او پی",
     [(1, 1, "bag"), (1, 1, "bag"), (0.5, 0.5, "bag")]),
    # soil fertility classes: percentages and ppm
    ("کمزور زمین نامیاتی مادہ 0.86% تک فاسفورس 7 پی پی ایم تک پوٹاش 80 پی پی ایم تک",
     [(0.86, 0.86, "%"), (7, 7, "ppm"), (80, 80, "ppm")]),
    ("اوسط زرخیز زمین نامیاتی مادہ 0.86% تا 1.29% فاسفورس 7 تا 14 پی پی ایم پوٹاش 80 تا 180 پی پی ایم",
     [(0.86, 1.29, "%"), (7, 14, "ppm"), (80, 180, "ppm")]),
    ("بلحاظ وقت کاشت درج ذیل شرح بیج رکھیں اُگاؤ کی شرح 85 فیصد سے زیادہ ہو", [(85, 85, "%")]),
    ("درمیانی بارش کا علاقہ (سالانہ بارش 350 سے 600 ملی میٹر تک)", [(350, 600, "mm")]),
    # irrigation days
    ("پہلا پانی: بوائی کے 20 تا 25 دن بعد", [(20, 25, "day")]),
    ("کپاس، مکئی اور کماد کے بعد کاشتہ فصل کو پہلا پانی بوائی کے 20 تا 25 دن بعد اور دھان کے وڈھ میں کاشتہ "
     "فصل کو پہلا پانی 35 تا 45 دن بعد لگائیں",
     [(20, 25, "day"), (35, 45, "day")]),
    ("دسمبر کے آخر یا جنوری کے شروع میں یعنی بوائی کے 30 تا 40 دن بعد کپاس کی چھڑیوں کو کاٹ لیں",
     [(0, 0, M["dec"]), (0, 0, M["jan"]), (30, 40, "day")]),
    # seed treatment doses
    ("تھائیوفینیٹ میتھائل بحساب دو تا اڑھائی گرام یا امیڈا کلوپرڈ + ٹیبوکونازول بحساب 2 ملی لٹر فی کلوگرام بیج لگائیں",
     [(2, 2.5, "g"), (2, 2, "ml")]),
    # variety names carry numbers that are not quantities
    ("فخر بھکر-17 کو 25 اکتوبر تا 15 نومبر، نشان-21 کو یکم نومبر تا 30 نومبر اور بھکر سٹار-19 کو 10 نومبر تا "
     "10 دسمبر تک کاشت کریں",
     [(25, 25, M["oct"]), (15, 15, M["nov"]), (1, 30, M["nov"]), (10, 10, M["nov"]), (10, 10, M["dec"])]),
    ("اگیتی پکنے والی اقسام: سی پی 400-77، سی پی ایف 237، سی پی ایف 250، سی پی ایف 251 اور وائی ٹی 236 ایف جی",
     []),
    # rice
    ("موٹی اقسام کے لئے کاشت کا بہترین وقت 20 مئی تا 7 جون اور باسمتی اقسام کے لئے 7 تا 25 جون ہے",
     [(20, 20, M["may"]), (7, 7, M["jun"]), (7, 25, M["jun"])]),
    ("| باسمتی / فائن اقسام | آدھا تا پونا کلوگرام | پونا تا ایک کلوگرام | ایک کلوگرام |",
     [(0.5, 0.75, "kg"), (0.75, 1, "kg"), (1, 1, "kg")]),
    ("پنجاب زرعی پیسٹ آرڈینینس 1959 کے تحت 20 مئی سے پہلے دھان کی پنیری یا فصل کی کاشت ممنوع ہے",
     [(1959, 1959, None), (20, 20, M["may"])]),
    # large numbers: لاکھ, کروڑ, ہزار, words
    ("صوبہ پنجاب میں گزشتہ برس گندم کی فصل تقریباً ایک کروڑ 60 لاکھ ایکڑ پر کاشت کی گئی جس سے 2 کروڑ 12 لاکھ ٹن "
     "سے زائد پیداوار حاصل ہوئی",
     [(16_000_000, 16_000_000, "acre"), (21_200_000, 21_200_000, "ton")]),
    ("کل آٹھ لاکھ پنتالیس ہزار دو سو پانچ تھیلے (پچاس کلوگرام وزن والے)",
     [(845_205, 845_205, "bag"), (50, 50, "kg")]),
    ("خریف کاشت میں ہائبرڈ اقسام کے لئے پودوں کی تعداد 30 ہزار اور عام اقسام کے لئے 23 تا 26 ہزار فی ایکڑ رکھیں",
     [(30_000, 30_000, None), (23_000, 26_000, None)]),
    # maize spacing, potato, chilli nursery, millet
    ("بہاریہ مکئی میں ہائبرڈ اقسام کو 6 انچ اور عام اقسام کو 7 تا 8 انچ کے فاصلہ پر کاشت کریں",
     [(6, 6, "inch"), (7, 8, "inch")]),
    ("یہ 100 تا 110 دن میں تیار ہوتی ہے۔ اس کی پیداواری صلاحیت 80 تا 110 بوری فی ایکڑ اور بوری کا وزن 110 کلوگرام ہوتا ہے۔",
     [(100, 110, "day"), (80, 110, "bag"), (110, 110, "kg")]),
    ("آلو کی یہ کاشت کیم جنوری سے وسط فروری تک کی جاتی ہے۔", [(1, 1, M["jan"]), (0, 0, M["feb"])]),
    ("ایک تا سوا مرلہ زمین ایک ایکڑ کی نرسری کے لئے چاہئیے۔ نرسری چھوٹی چھوٹی کیاریاں (4×4 مربع فٹ) بنا کر کاشت کریں۔",
     [(1, 1.25, "marla"), (1, 1, "acre"), (4, 4, None), (4, 4, "sqft")]),
    ("**1۔ وائی بی ایچ-278:** یہ ادارہ ہذا میں تیار کردہ باجرے کا پہلا ہائبرڈ ہے۔ یہ ہائبرڈ 95 سے 100 دنوں میں پک کر تیار ہو جاتا ہے۔",
     [(95, 100, "day")]),
    # headings: list numbering and seasons
    ("## 1. کپاس، مکئی اور کماد کے بعد گندم کی کاشت", []),
    ("#### 1- سرگودھا باجرہ 2020", []),
    ("# پیداواری منصوبہ تیلدار فصلات 24-2023", [(2023, 2024, None)]),
    ("# پیداواری منصوبہ برائے گندم 2023-24", [(2023, 2024, None)]),
    # a variety-trait table: serial column, RTL-reversed ranges (115-110), ایک ہزار in the header
    ("| نمبر شمار | قسم گندم | قد (سینٹی میٹر) | پتے کی ساخت | پتے کا پھیلاؤ (سینٹی میٹر) | پختہ فصل پر سٹے کا رنگ "
     "| رنگ دانہ | سٹے میں دانوں کی اوسط تعداد | ایک ہزار دانوں کا اوسط وزن (گرام) | پیداواری صلاحیت (من فی ایکڑ) "
     "| | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | | 01 | عروج-22 | 115-110 | نیم خمیدہ | 2.00 "
     "| زردی مائل | شربتی | 70-65 | 45-40 | 76 |",
     [(1000, 1000, None), (110, 115, None), (2, 2, None), (65, 70, None), (40, 45, None), (76, 76, None)]),
]


def _triples(spans: list[NumberSpan]) -> list[tuple]:
    return [(s.low, s.high, s.unit) for s in spans]


def _corpus_text() -> str:
    path = DATA / "knowledge_base" / "chunks.jsonl"
    rows = [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    return "\n".join(normalize_urdu(r["content"]) for r in rows if r.get("lang") == "ur")


def test_the_urdu_lines_are_real_lines_from_the_plans():
    corpus = _corpus_text()
    missing = [line for line, _ in URDU_LINES if normalize_urdu(line) not in corpus]
    assert not missing


@pytest.mark.parametrize("line,expected", URDU_LINES, ids=[f"line{i:02d}" for i in range(len(URDU_LINES))])
def test_extract_numbers_from_real_plan_lines(line, expected):
    got = _triples(extract_numbers(line, "ur"))
    assert got == [(float(lo), float(hi), unit) for lo, hi, unit in expected]


# ── normalize_urdu ────────────────────────────────────────────────────────────

def test_normalize_urdu_letters_marks_joiners_and_digits():
    assert normalize_urdu("علي") == "علی"                         # Arabic yeh
    assert normalize_urdu("كپاس") == "کپاس"                       # Arabic kaf
    assert normalize_urdu("گنده") == "گندہ"                       # Arabic heh
    assert normalize_urdu("فخر بھکّر") == "فخر بھکر"               # shadda
    assert normalize_urdu("اُگاؤ") == "اگاؤ"                       # pesh
    assert normalize_urdu("تقریباً") == "تقریبا"                   # tanween
    assert normalize_urdu("ٰالٰہی") == "الہی"                      # superscript alef
    assert normalize_urdu("کھاد‌یں‍") == "کھادیں"        # ZWNJ, ZWJ
    assert normalize_urdu("۱۲۳ اور ٤٥٦") == "123 اور 456"         # Urdu and Arabic-Indic digits


def test_normalize_urdu_is_idempotent_and_leaves_latin_alone():
    for line, _ in URDU_LINES:
        once = normalize_urdu(line)
        assert normalize_urdu(once) == once
    latin = "Urooj-22: sow 40-45 kg/acre, 1-20 November (85% germination)."
    assert normalize_urdu(latin) == latin
    assert normalize_urdu("") == ""


# ── extract_numbers, English ──────────────────────────────────────────────────

@pytest.mark.parametrize("text,expected", [
    ("1-20 November", [(1, 20, M["nov"])]),
    ("November 1-20", [(1, 20, M["nov"])]),
    ("1st to 20th November", [(1, 20, M["nov"])]),
    ("from 1 November to 20 November", [(1, 20, M["nov"])]),
    ("1st June-25th June", [(1, 25, M["jun"])]),
    ("November 21 - December 10", [(21, 21, M["nov"]), (10, 10, M["dec"])]),
    ("21 Nov to 10 Dec", [(21, 21, M["nov"]), (10, 10, M["dec"])]),
    ("one and a half bags", [(1.5, 1.5, "bag")]),
    ("one and three quarter bags", [(1.75, 1.75, "bag")]),
    ("half a bag of SOP", [(0.5, 0.5, "bag")]),
    ("1.75 bags of urea", [(1.75, 1.75, "bag")]),
    ("16 million acres", [(16_000_000, 16_000_000, "acre")]),
    ("1 crore 60 lakh acres", [(16_000_000, 16_000_000, "acre")]),
    ("50 to 60 thousand plants", [(50_000, 60_000, None)]),
    ("two hundred and five", [(205, 205, None)]),
    ("twenty-five kg", [(25, 25, "kg")]),
    ("between 40 and 45 kg", [(40, 45, "kg")]),
    ("85 per cent", [(85, 85, "%")]),
    ("20-25 °C", [(20, 25, "c")]),
    ("NPK 64-46-25", [(64, 64, None), (46, 46, None), (25, 25, None)]),
    ("the 1st irrigation at 20-25 days after sowing", [(20, 25, "day")]),
    ("you may sow it in May", [(0, 0, M["may"])]),
    ("1. Seed: use 40 kg", [(40, 40, "kg")]),
    ("Urooj-22, Faisalabad 2008 and Fakhar-e-Bhakkar-17 until 10 December.", [(10, 10, M["dec"])]),
    ("apply P2O5 and K2O", []),
    ("0.25 bag urea", [(0.25, 0.25, "bag")]),
    ("1 1/2 bags", [(1.5, 1.5, "bag")]),
    ("one third of the nitrogen", [(0.333333, 0.333333, None)]),     # spans keep 6 decimals
    ("22.88/0.6 = 38.13", [(22.88, 22.88, None), (0.6, 0.6, None), (38.13, 38.13, None)]),
    ("on 1/4/2024", [(1, 1, None), (4, 4, None), (2024, 2024, None)]),
])
def test_extract_numbers_english(text, expected):
    assert _triples(extract_numbers(text, "en")) == [(float(lo), float(hi), u) for lo, hi, u in expected]


def test_extract_numbers_keeps_variety_numbers_when_asked():
    assert _triples(extract_numbers("عروج-22", "ur", skip_names=False)) == [(22.0, 22.0, None)]
    assert extract_numbers("عروج-22", "ur") == []


def test_extract_numbers_rejects_an_unknown_language():
    with pytest.raises(ValueError):
        extract_numbers("40 kg", "fr")


def test_number_span_keeps_the_source_text():
    [span] = extract_numbers("ڈیڑھ بوری ڈی اے پی", "ur")
    assert span == NumberSpan(1.5, 1.5, "bag", "ڈیڑھ بوری")


# ── numbers_match ─────────────────────────────────────────────────────────────

FERT_MEDIUM = URDU_LINES[4][0]
SOWING = URDU_LINES[0][0]
SEED_TABLE = URDU_LINES[2][0]


@pytest.mark.parametrize("source,translation", [
    (FERT_MEDIUM, "1.5 bags DAP + 1.75 bags urea + 1 bag SOP/MOP, or 3.75 bags SSP (18%) + 2.25 bags urea"),
    ("ڈیڑھ بوری ڈی اے پی + پونے دو بوری یوریا + ایک بوری ایس او پی / ایم او پی",
     "one and a half bags of DAP + one and three quarter bags of urea + a bag of SOP/MOP"),
    ("ایک بوری ڈی اے پی + ایک بوری یوریا + آدھی بوری ایس او پی / ایم او پی",
     "1 bag DAP + 1 bag urea + half a bag SOP/MOP"),
    (SOWING, "In irrigated areas the best sowing time for wheat is 1-20 November, but it can be sown until 30 November."),
    (SOWING, "The best time is November 1-20; sowing is possible until November 30."),
    (SOWING, "The best time is 1st to 20th November; sowing is possible until 30th November."),
    (SOWING, "Sow from 1 November to 20 November, at the latest by 30 November."),
    (SEED_TABLE, "| 1-20 November | 40-45 kg per acre | | 21 November to 10 December | 50 kg per acre |"),
    (SEED_TABLE, "| November 1-20 | 40 to 45 kg/acre | | November 21 - December 10 | 50 kg/acre |"),
    (URDU_LINES[11][0], "First irrigation: 20-25 days after sowing"),
    (URDU_LINES[13][0], "At the end of December or early January, i.e. 30-40 days after sowing, cut the cotton sticks."),
    (URDU_LINES[20][0], "Last year wheat was grown on about 16 million acres in Punjab, producing more than "
                        "21.2 million tonnes."),
    (URDU_LINES[20][0], "about 1 crore 60 lakh acres ... more than 2 crore 12 lakh tons"),
    (URDU_LINES[30][0], "# Production plan for oilseed crops 2023-24"),
    (URDU_LINES[9][0], "Keep the seed rate by sowing time; germination should be above 85 percent."),
    (URDU_LINES[28][0], "## 1. Sowing wheat after cotton, maize and sugarcane"),
    ("عروج-22، دلکش-20، اکبر-19، اناج-17، زنکول-16، جوہر-16، بورلاگ-16، اجالا-16 اور فیصل آباد-2008 کو یکم نومبر "
     "تا 10 دسمبر کاشت کیا جاسکتا ہے",
     "Urooj-22, Dilkash-20, Akbar-19, Anaj-17, Zincol-16, Johar-16, Borlaug-16, Ujala-16 and Faisalabad-2008 "
     "can be sown from 1 November to 10 December."),
    ("| 15 | اجالا-2016 | 105-95 | سیدھا |", "| 15 | Ujala-16 | 95-105 | erect |"),
    ("گندم ایک اہم ترین فصل ہے اور لوگوں کی بنیادی خوراک ہے۔",
     "Wheat is a most important crop and the staple food of the people."),
    ("", ""),
])
def test_numbers_match_passes(source, translation):
    ok, details = numbers_match(source, translation)
    assert ok, details
    assert details["missing"] == [] and details["extra"] == []


def test_numbers_match_catches_the_groq_fraction_error():
    """Groq translated پونے دو بوری (1.75 bags) as "one and a half bags"."""
    ok, details = numbers_match(
        FERT_MEDIUM,
        "1.5 bags DAP + one and a half bags urea + 1 bag SOP/MOP, or 3.75 bags SSP (18%) + 2.25 bags urea")
    assert not ok
    assert any(m.startswith("1.75 bag") for m in details["missing"])
    assert details["matched"] == 5          # of the source's 6 numbers
    assert details["extra"] == []


@pytest.mark.parametrize("source,translation,missing,extra", [
    (SOWING, "Best sowing time 1-30 November, possible until 30 November.", True, False),
    (SEED_TABLE, "| 1-20 November | 40-45 kg per acre (about 1 bag) | | 21 November to 10 December | 50 kg per acre |",
     False, True),
    (SEED_TABLE, "| 1-20 November | 40-45 bags per acre | | 21 November to 10 December | 50 kg per acre |",
     True, True),
    (SEED_TABLE, "| 1-20 November | 40-45 kg per acre | | 21 November to 10 January | 50 kg per acre |",
     True, True),
    (URDU_LINES[11][0], "First irrigation: 25 days after sowing", True, False),
    (URDU_LINES[13][0], "At the end of November or early January, i.e. 30-40 days after sowing, cut the sticks.",
     True, True),
    (URDU_LINES[20][0], "about 16 million acres ... more than 21 million tonnes", True, True),
    ("ایک بوری ڈی اے پی + ایک بوری یوریا + آدھی بوری ایس او پی / ایم او پی",
     "1 bag DAP + 1 bag urea + 1 bag SOP/MOP", True, False),
])
def test_numbers_match_fails(source, translation, missing, extra):
    ok, details = numbers_match(source, translation)
    assert not ok
    assert bool(details["missing"]) == missing, details
    assert bool(details["extra"]) == extra, details


def test_written_fractions_and_an_english_serial_column():
    """Two checker faults found in the A3 bake-off (rice 0015 and 0004), not translation errors."""
    assert _triples(extract_numbers("پونے دو بوری ڈی اے پی + 1/4 بوری یوریا", "ur")) == [
        (1.75, 1.75, "bag"), (0.25, 0.25, "bag")]
    assert numbers_match("نائٹروجنی کھاد کی 1/3 مقدار", "one third of the nitrogen")[0]
    source = "| نمبر شمار | اقسام | شرح بیج | | --- | --- | --- | | 2 | باسمتی | | | | الخالد رائس | 4.5 تا 5 | | 3 | ہائبرڈ | 6 |"
    english = ("| Serial Number | Varieties | Seed rate |\n| --- | --- | --- |\n| 2 | Basmati | |\n"
               "| | Al-Khalid Rice | 4.5-5 |\n| 3 | Hybrid | 6 |")
    ok, details = numbers_match(source, english)
    assert ok, details


@pytest.mark.parametrize("source,translation", [
    # checker faults found in the A3b pilot (passage ids); each pair is the real Urdu and Gemini's English
    ("فروری مارچ میں کھیت کی وٹوں پر سفارش کردہ زہر کا دھوڑا یا سپرے کریں",          # rice 0010
     "In February-March, dust or spray the recommended poison on the bunds of the field"),
    ("منتقلی کے ہفتہ عشرہ بعد پانی کی گہرائی بتدریج بڑھا دیں لیکن 3 انچ سے زیادہ نہ ہونے دیں",  # rice 0022
     "A week to ten days after transplanting, gradually increase the water depth but do not let it exceed 3 inches"),
    ("پروانے کا رنگ چمکدار اور دو دھے سفید ہوتا ہے۔",                                # rice 0037
     "The moth is shiny and milky white."),
    ("پروانے کے پرسہری /زردی مائل بھورے رنگ کے ہوتے ہیں اوران پر نیم ہجی میزجی لائیں ہوتی ہیں۔",  # rice 0038
     "The wings of the moth are straw / yellowish brown in color and have half-moon shaped markings on them."),
    ("شدید حملہ کی صورت میں پنیری دو بارہ کاشت کرنا پڑتی ہے۔",                       # rice 0041
     "In case of a severe attack, the nursery has to be sown again."),
    ("| 1 | مئی۔ اگست۔ ستمبر | تنے کی سنڈیاں |",                                 # rice 0055
     "| 1 | May-August-September | stem borers |"),
    ("کسان باسمتی کے سوا تمام منظور شدہ اقسام براہ راست کاشت کی جاسکتی ہیں۔",            # rice 0024
     "All approved varieties except Kissan Basmati can be sown directly."),
    ("کل آٹھ لاکھ پنتالیس ہزار دو سو پانچ تھیلے۔ پلاسٹک کی ایک بوری میں بیج ڈالیں",    # wheat 0009
     "Total eight hundred forty-five thousand two hundred five bags. Put the seed in a plastic bag"),
    ("| 5 | ڈائریکٹر زراعت (ایف ٹی اینڈ اے آر) کروڑ، لیہ | 0606 | 810713 |",          # wheat 0043
     "| 5 | Director Agriculture (FT & AR) Karor, Layyah | 0606 | 810713 |"),
])
def test_pilot_checker_faults(source, translation):
    ok, details = numbers_match(source, translation)
    assert ok, details


@pytest.mark.parametrize("source,translation", [
    # checker faults found in the A4 run (passage ids): the real Urdu and Gemini's English (abridged)
    ("کپاس کی جڑی بوٹیوں میں اٹ سٹ، مدھانہ گھاس، جنگلی چولائی، لہلی، قلفہ، تاندلہ، ہزار دانی، کھبل اور ڈیلا وغیرہ اہم ہیں۔",
     "Common cotton weeds include itsit, madhana grass, wild amaranth, lehli, purslane, tandla, hazar dani, khabbal and dela."),  # cotton 0012
    ("تمبر کاشتہ کماد میں مسور کی خلوط کاشت اچھا طریقہ ہے۔",                         # lentil 0006 (OCR: تمبر)
     "Intercropping lentil in September-planted sugarcane is a good method."),
    ("پنجاب میں گزشتہ سال آلو آٹھ لاکھ ایکڑ سے زائد رقبہ پر کاشت کیا گیا اور اس سے ایک سو اکیاسی ہزار سے زائد پیداوار حاصل ہوئی۔",
     "Last year potatoes were grown on more than 800000 acres in Punjab, producing more than 181000."),  # potato 0001
    ("متبادل خوراکی پودے اور جڑی بوٹیاں تلف کریں۔ کرائی سو پرلا اور لیڈی برڈ بیٹل کی تعداد بڑھائیں۔",
     "Destroy alternative host plants and weeds. Increase the numbers of Chrysoperla and ladybird beetles."),  # potato 0020
    ("| سال | ہزار ہیکٹر | ہزار ایکڑ | ہزارٹن |", "| Year | Thousand Hectares | Thousand Acres | Thousand Tons |"),  # maize 0002
    ("پانی کی کمی کی صورت میں ہاف اریگیشن لگائیں", "In case of water shortage, apply half irrigation"),  # maize 0008
    ("ماش-97", "mash-97"),                                                            # mung-mash 0008
    ("زرعی ہیلپ لائن 0800-17000 پر پیر تا ہفتہ صبح آٹھ بجے سے رات آٹھ بجے تک فون کر کے مفید مشورے حاصل کر سکتے ہیں۔",  # lentil 0018
     "by calling the agriculture helpline 0800-17000 from Monday to Saturday, 8:00 AM to 8:00 PM"),
    ("| جھاڑی نما، درمیانہ قد | 45-40 | | 9 | NIAB-1048 | 17500 | | 10 | NIAB-545 | 17500 | | 11 | NIAB-878 | 17500 |",
     "| Serial Number | Variety | Plants per acre |\n| --- | --- | --- |\n| 9 | NIAB-1048 | 17500 |\n"
     "| 10 | NIAB-545 | 17500 |\n| 11 | NIAB-878 | 17500 |\n| Bushy, medium height | 40-45 |"),   # cotton 0018
])
def test_a4_checker_faults(source, translation):
    ok, details = numbers_match(source, translation)
    assert ok, details


@pytest.mark.parametrize("source,translation", [
    # checker faults reported by the Claude translators and found in the held-back Gemini records:
    # the real Urdu and the real English of each passage (id in the comment)
    ("خربوزے کی سفارش کردہ اقسام ٹی-96 اور راوی ہیں۔",                                 # summer-veg 0006
     "The recommended varieties of muskmelon are T-96 and Ravi."),
    ("کھلے کھیت میں کھیرے کی کاشت فروری، مارچ اور جولائی میں کی جاتی ہے۔",              # summer-veg 0009
     "In the open field cucumber is sown in February, March and July."),
    ("| ماہ | وقفہ برائے آبپاشی | تعداد آبپاشی (تقریباً) | | --- | --- | --- | | مارچ - اپریل | 20 تا 30 دن | 2-3 | "
     "| مئی - جون | 10 تا 12 دن | 5-6 |",                                                  # sugarcane 0017
     "| Month | Irrigation interval | Number of irrigations (approx.) |\n| --- | --- | --- |\n"
     "| March - April | 20 to 30 days | 2-3 |\n| May - June | 10 to 12 days | 5-6 |"),
    ("#### بیج کا گلاؤ / نو خیز پودوں کا مرجھاؤ", "#### Seed Rot / Wilt of Young Seedlings"),  # summer-veg 0040
    ("ایک ایکڑ سے 10 سے 12 ٹن پیداوار حاصل کی جا سکتی ہے۔",                            # sugarcane 0033
     "A yield of 10 to 12 tons can be obtained from one acre."),
    ("اچھی فصل کے ایک ایکڑ سے 30 تا 40 کلوگرام بیج حاصل کیا جا سکتا ہے۔",                 # tomato 0009
     "From one acre of a good crop, 30-40 kg of seed can be obtained."),
    ("امسال پنجاب کے کم و بیش 6 ملین ہیکٹر رقبے پر گندم کاشت کی گئی ہے جس میں 15 فیصد رقبہ پر اگیتی اور 30 فیصد پر "
     "درمیانی جبکہ چاول، کپاس اور کماد کے بعد کاشت کی جانے والی گندم کی پچھیتی فصل 55 فیصد رقبہ پر موجود ہے۔",  # groundnut 0031
     "This year wheat has been sown on approximately 6 million hectares of Punjab, of which early sowing is on "
     "15 percent of the area and medium sowing on 30 percent, while the late wheat crop sown after rice, cotton "
     "and sugarcane is on 55 percent of the area."),
    ("جیتنے والے کاشتکاروں کیلئے لاکھوں روپے کے نقد انعامات | درخواستیں 15 مارچ 2023 تک وصول کی جائیں گی",  # groundnut 0054
     "Cash prizes worth lakhs of rupees for the winning farmers | Applications will be received until 15 March 2023"),
    ("باجرے کو ان تینوں اہم خوراکی اجزاء کو کھادوں کی شکل میں ڈالنا بہت ضروری ہے۔",      # pearl-millet 0004
     "it is very necessary to apply all three of these important nutrients to pearl millet in the form of fertilizers."),
    ("ہائبرڈ اقسام وسط جنوری سے فروری تک اور موسمی کاشت کی صورت میں جولائی واگست میں کاشت کریں۔",  # kharif-fodder 0003
     "Sow hybrid varieties from mid-January to February, and in case of seasonal cultivation, sow in July and August."),
    ("رواں کی کاشت کا وقت مارچ تا جولائی ہے۔", "The sowing time of cowpea is March to July."),  # kharif-fodder 0021
    ("**7 ہیگاری**", "**7. Hegari**"),                                                     # kharif-fodder 0007
    ("- 1- سرگودھا نیپئر-2022 - 2- فیصل آباد نیپئر گراس-1",                            # kharif-fodder 0033
     "- 1- Sargodha Napier-2022\n- 2- Faisalabad Napier Grass-1"),
    ("اس میں اومیگا 3 کی مقدار 12 فیصد ہے",                                              # oilseeds 0003
     "It has an omega-3 content of 12 percent"),
    ("پروپی کونازول بحساب 2 ملی لٹر فی لٹر پانی میں حل کر کے سپرے کریں۔",                 # oilseeds 0030
     "Propiconazole at the rate of 2 milliliters in 1 liter of water and spray."),
    ("- اس تھیلے کو چار پائی یا کسی مضبوط سٹینڈ سے لٹکا دیں اور اس کے نیچے صاف برتن رکھ دیں۔",  # oilseeds 0032
     "- Hang this bag from a charpoy or a sturdy stand and place a clean vessel under it."),
    ("| دسمبر | مارچ |", "| December | March |"),                                         # tomato 0004
    ("بارانی علاقہ جات میں اس کو دو فصلاتی نظام میں کاشت کر کے کاشتکار زیادہ منافع کما سکتے ہیں",  # groundnut 0007
     "by planting it in a double-cropping system in rainfed areas, farmers can earn more profit"),
])
def test_translator_reported_checker_faults(source, translation):
    ok, details = numbers_match(source, translation)
    assert ok, details


def test_a_name_at_the_start_of_a_line_does_not_make_it_a_table():
    """rice 0059: the passage starts mid-table with a variety name; blanking it must not change the
    serial column on one side only."""
    source = "جی ایس آر-6 | 2021 | 110 | | 9 | باسمتی / فائن | پی کے-386 | 2014 | | 10 | | سپر باسمتی | 1996 |"
    english = "GSR-6 | 2021 | 110 | | 9 | Basmati / Fine | PK-386 | 2014 | | 10 | | Super Basmati | 1996 |"
    ok, details = numbers_match(source, english)
    assert ok, details


def test_the_new_rules_keep_genuine_detection():
    # the Groq error still fails
    assert not numbers_match("ڈیڑھ بوری ڈی اے پی + پونے دو بوری یوریا", "1.5 bags DAP + one and a half bags urea")[0]
    # a wrong month in a list, a wrong range end, a dropped multiplier, a real count after "all"
    assert not numbers_match("فروری، مارچ اور جولائی میں", "in February, April and July")[0]
    assert not numbers_match("ایک ایکڑ سے 10 سے 12 ٹن", "10 to 15 tons from one acre")[0]
    assert not numbers_match("6 ملین ہیکٹر", "6 hectares")[0]
    assert not numbers_match("2 لاکھ روپے", "lakhs of rupees")[0]
    assert _triples(extract_numbers("all 3 nutrients", "en")) == [(3.0, 3.0, None)]
    assert _triples(extract_numbers("N-46% urea", "en")) == [(46.0, 46.0, "%")]   # not a one-letter label
    assert _triples(extract_numbers("نو دن", "ur")) == [(9.0, 9.0, "day")]
    assert _triples(extract_numbers("چار بوری", "ur")) == [(4.0, 4.0, "bag")]
    assert _triples(extract_numbers("You may sow it.", "en")) == []


def test_serial_columns_across_tables_and_lines():
    """cotton 0018 / 0019: a passage that starts mid-table (no header) and a second table on the same
    line; Gemini's English puts each row on its own line, with or without a "Serial Number" header."""
    source = ("| جھاڑی نما | 45-40 | | 12 | FH-938 | 17500 | | 13 | RH-668 | 17500 |\n"
              "| نمبر شمار | نام قسم | پودوں کی تعداد | | --- | --- | --- | | 14 | NIAB-512 | 18000 |")
    english = ("| Bushy | 40-45 |\n| 12 | FH-938 | 17500 |\n| 13 | RH-668 | 17500 |\n\n"
               "| Serial Number | Variety | Plants per acre |\n| --- | --- | --- |\n| 14 | NIAB-512 | 18000 |")
    ok, details = numbers_match(source, english)
    assert ok, details
    assert numbers_match("| قسم | تعداد | | --- | --- | | اول | 3 | | دوم | 4 |", "| Variety | Number |\n| --- | --- |\n"
                         "| First | 3 |\n| Second | 5 |")[0] is False      # data columns are still compared


def test_a4_real_errors_stay_caught():
    # lentil 0006: Gemini wrote the OCR'd تمبر (September) as "9"
    assert not numbers_match("تمبر کاشتہ کماد میں مسور کی خلوط کاشت اچھا طریقہ ہے۔",
                             "Intercropping lentil in 9-sown sugarcane is a good method.")[0]
    assert _triples(extract_numbers("ہزار دانوں کا وزن 40 گرام", "ur")) == [(1000.0, 1000.0, None), (40.0, 40.0, "g")]


def test_the_pilot_fixes_keep_real_numbers():
    assert _triples(extract_numbers("ایک کروڑ 60 لاکھ ایکڑ", "ur")) == [(16_000_000.0, 16_000_000.0, "acre")]
    assert _triples(extract_numbers("سوا بوری یوریا", "ur")) == [(1.25, 1.25, "bag")]
    assert _triples(extract_numbers("دو بوری", "ur")) == [(2.0, 2.0, "bag")]
    assert _triples(extract_numbers("half a bag", "en")) == [(0.5, 0.5, "bag")]
    assert not numbers_match("ایک بوری ڈی اے پی", "plastic DAP")[0]


def test_numbers_match_catches_a_dropped_single_bag():
    """ایک بوری is a dose: it may be "1 bag", "one bag" or "a bag", but not left out."""
    source = "ایک بوری ڈی اے پی + آدھی بوری ایس او پی"
    for one in ("1 bag", "one bag", "a bag"):
        assert numbers_match(source, f"{one} DAP + half a bag SOP")[0], one
    ok, details = numbers_match(source, "DAP + half a bag SOP")
    assert not ok and details["missing"] == ["1 bag (ایک بوری)"]
    assert numbers_match("بوری", "a bag")[0]        # an article is never an extra number


# ── glossary ──────────────────────────────────────────────────────────────────

def test_glossary_crop_ids_equal_the_crop_list():
    crops = json.loads((DATA / "crops.json").read_text(encoding="utf-8"))["crops"]
    ids = {c["id"] for c in crops}
    glossary = load_glossary()
    assert set(glossary.crops) == ids
    assert set(glossary.varieties) == ids
    for entry in glossary.crops.values():
        assert entry["en"] and entry["ur"] and entry["roman"]


def test_glossary_topics_are_the_contract_ids():
    assert set(load_glossary().topics) == TOPIC_IDS


def test_glossary_bakanae_is_foot_rot():
    bakanae = load_glossary().terms["bakanae"]
    assert "foot rot" in bakanae["en"] and "بکائنی" in bakanae["ur"]


def test_each_variety_spelling_has_one_english_name():
    seen: dict[str, str] = {}
    for crop, names in load_glossary().varieties.items():
        for english, spellings in names.items():
            for spelling in spellings:
                key = normalize_urdu(spelling)
                assert seen.setdefault(key, english) == english, (crop, spelling)


def test_wheat_variety_spellings_follow_the_key_facts():
    wheat = load_glossary().varieties["wheat"]
    for name in ["Urooj-22", "Nishan-21", "Fakhar-e-Bhakkar-17", "Bhakkar Star-19", "Faisalabad-2008",
                 "Pakistan-13", "Durum-2021", "NARC Super"]:
        assert name in wheat
    assert {"فخر بھکر-17", "فخر بھکّر-17"} <= set(wheat["Fakhar-e-Bhakkar-17"])
    assert len(wheat) == 25


def test_glossary_units_are_the_ones_the_number_check_uses():
    units = load_glossary().units
    assert {"kg", "bag", "acre", "day", "%", "mm", "cm", "inch", "ppm", "c", "ml", "l", "g"} <= set(units)
    assert "بوری" in units["bag"] and "کلوگرام" in units["kg"]
