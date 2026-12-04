# RAG corpus for the AI assistant (Module 9)

Turns the PDFs in `ml/agentic Ai/knowledge/` into `corpus/chunks.jsonl`: short passages (~1,100
characters), each labelled with its source, publisher, year, language, crops, page and heading, so the
assistant can cite where an answer came from.

## Why OCR

The Urdu PDFs don't contain Urdu text. They're either scans, or they were typeset in InPage, whose
fonts extract as private-use codes (`  …`) with only the digits surviving. Tables in the
English PDFs extract one cell per line. So these pages are rendered as images and a vision model on
OpenRouter transcribes them, tables as Markdown tables. `sources.json` lists which file goes which
way, and the files that are left out and why: the Indian PAU Ludhiana handbook and the two statistics
books.

## Run

```bash
pip install -r requirements.txt
# root .env:  OPENROUTER_API_KEY=...   OPENROUTER_OCR_MODEL=<a vision model id from openrouter.ai/models>

python build_corpus.py extract                                   # text PDFs
python build_corpus.py ocr --only pp-wheat-2023-24 --pages 5-7   # try 3 pages, check quality
python build_corpus.py ocr                                       # the rest; resumable
python build_corpus.py chunk                                     # -> corpus/chunks.jsonl
python build_corpus.py status
```

To redo a page, delete `corpus/ocr/<id>/pNNN.md` (or pass `--force`). Every OCR call is logged with
its token count and cost in `corpus/ocr/<id>/log.jsonl`.

## Before the assistant gives advice from it

OCR can misread a digit, and a wrong number is a wrong dose. Someone who reads Urdu should compare each
production plan's doses, seed rates, sowing dates and spray quantities against the original page
(`corpus/ocr/<id>/p012.md` beside page 12 of the PDF). Start with wheat, rice, cotton and maize.
Publishers and years marked `(verify)` in `sources.json` should be read off the transcribed covers.
