"""Splits the Gemini-converted Urdu guides into per-page transcripts for build_kb_corpus.py.

    ml/agentic Ai/knowledge/Converted_Urdu_Agricultural_Guides/Markdown_Files/<doc>.md
      (one file per PDF, pages marked "## صفحہ N")
      -> ml/knowledge/kb_ocr/<slug>/p0001.md ...

Only documents checked page-against-scan are imported (ACCEPTED). The rest are listed in
REJECTED with what was wrong: in those files Gemini condensed the document into fewer
"pages" that do not line up with the PDF, or wrote text the scan does not contain
(invented varieties, changed pesticide doses). Their pages need a faithful transcript
from elsewhere.

A transcript already in kb_ocr/ is never overwritten - those came from an earlier
page-by-page reading of the scans. Pages this script writes are listed in
kb_ocr/_gemini_pages.json so they can be told apart later.

Run from the repo root, then rebuild the corpus:

    python ml/knowledge/import_gemini_ocr.py
    python ml/knowledge/build_kb_corpus.py
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
MD_DIR = ROOT / "ml" / "agentic Ai" / "knowledge" / "Converted_Urdu_Agricultural_Guides" / "Markdown_Files"
OCR_DIR = HERE / "kb_ocr"
LOG = OCR_DIR / "_gemini_pages.json"
PAGE_MARK = re.compile(r"^##\s*صفحہ\s*(\d+)\s*$", re.MULTILINE)

# slug -> markdown file. Gemini page N is PDF page N unless the entry says otherwise.
ACCEPTED = {
    "pb-pp-wheat-2023-24": "2023-24 پیداواری منصوبہ برائےگندم.md",
    "pb-pp-chilli-2022-23": "2022-23 پیداواری منصوبہ برائےمرچ.md",
    "pb-pp-tomato-2022-23": "2022-23 پیداواری منصوبہ برائےٹماٹر.md",
    "pb-pp-kharif-fodder-2023-24": "پیداواری منصوبہ خریف کے چارے 2023-24.md",
    "pb-pp-maize": "Production Plan Maize_2.md",
    "pb-summer-vegetables-2024": "Summer Vegitables 2024_2.md",
    "pb-sorghum-tech": "Sorghum Production Technology_2.md",
    "pb-brassica-tech-2024-25": "production technology Brassica 2024-25_2.md",
    "pb-zarat-nama-groundnut-2023": "1323.md",
    "pb-zarat-nama-sugarcane-2025": "kmaad.md",
}

REJECTED = {
    "pb-pp-rice-2023-24": "condensed: 18 'pages' for a 40-page PDF, contents out of order",
    "pb-pp-maize-2023-24": "condensed: 12 'pages' for 24",
    "pb-pp-potato-2023-24": "condensed: 10 'pages' for 20",
    "pb-pp-gram-2023-24": "condensed: 13 'pages' for 18",
    "pb-pp-lentil-2023-24": "condensed: 11 'pages' for 16",
    "pb-pp-mung-mash-2023-24": "condensed: 10 'pages' for 20",
    "pb-pp-oilseeds-2023-24": "condensed: 13 'pages' for 24",
    "pb-pp-cotton": "condensed: 35 'pages' for 52",
    "pb-pp-lentil": "invented text: page 3 lists varieties and yields the scan does not have",
    "pb-pp-sunflower-2025": "changed doses: page 8 gives chlorpyrifos 1-2 L and fipronil 800 ml; the scan says 1.5-2 L and 1 L",
}


def gemini_pages(path: Path) -> dict[int, str]:
    parts = PAGE_MARK.split(path.read_text(encoding="utf-8"))
    return {int(parts[i]): parts[i + 1].strip().strip("-").strip() for i in range(1, len(parts), 2)}


def fodder(pages: dict[int, str]) -> dict[int, str]:
    """Gemini numbered this one by the printed page numbers: its page 1 is a title it
    composed, its page N+1 is PDF page N, and its last page holds PDF pages 18 and 19,
    which split at office no. 31 of the directory table."""
    out = {n - 1: pages[n] for n in range(2, 19)}
    last = pages[19]
    cut = re.search(r"^\|\s*31\s*\|", last, re.MULTILINE)
    if not cut:
        sys.exit("pb-pp-kharif-fodder-2023-24: cannot find office no. 31 to split the last page")
    header = last[:last.find("| --- |")].strip().splitlines()[-2:]   # heading + column names
    out[18] = last[:cut.start()].strip()
    out[19] = "\n".join(header + ["| --- | --- | --- | --- | --- |", last[cut.start():].strip()]).strip()
    return out


REMAP = {"pb-pp-kharif-fodder-2023-24": fodder}


def main() -> None:
    sys.stdout.reconfigure(encoding="utf-8")
    log = json.loads(LOG.read_text(encoding="utf-8")) if LOG.exists() else {}
    for slug, name in ACCEPTED.items():
        pages = gemini_pages(MD_DIR / name)
        pages = REMAP.get(slug, lambda p: p)(pages)
        folder = OCR_DIR / slug
        folder.mkdir(parents=True, exist_ok=True)
        written, kept = [], []
        for n, text in sorted(pages.items()):
            target = folder / f"p{n:04d}.md"
            if target.exists() and n not in log.get(slug, []):
                kept.append(n)
                continue
            target.write_text((text or "[no text: blank page]") + "\n", encoding="utf-8", newline="\n")
            written.append(n)
        log[slug] = sorted(set(log.get(slug, [])) | set(written))
        print(f"{slug:32} {len(written):3} pages from Gemini, {len(kept):3} earlier transcripts kept")
    LOG.write_text(json.dumps(log, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print("\nNot imported (Gemini output does not match the scan):")
    for slug, why in REJECTED.items():
        print(f"  {slug:32} {why}")


if __name__ == "__main__":
    main()
