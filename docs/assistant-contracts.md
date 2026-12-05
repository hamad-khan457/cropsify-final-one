# Assistant English-pivot: contracts (plan v2, Part C)

The interfaces the three agents build against, so they can work in parallel. Written by the orchestrator;
an agent that needs one changed says so in its report instead of changing it. Branch: `assistant-english-pivot`.

All paths are under `ml/assistant-service/` unless they start with `ml/knowledge/` or `docs/`.

## 0. Decisions this rests on (Gate 0, Hamad)

- **Providers: Gemini AI Studio → Groq → OpenRouter** (each OpenAI-compatible). Keys in `.env`:
  `GEMINI_API_KEY`, `GROQ_API_KEY`, `OPENROUTER_API_KEY`. Verified on 2026-12-02:
  - Gemini base `https://generativelanguage.googleapis.com/v1beta/openai`, model ids without the `models/` prefix.
    `gemini-3.5-flash-lite` translated a real Urdu passage exactly (1.5 s), including fractions
    (ڈیڑھ → 1.5, پونے دو → 1.75). `gemini-3.1-flash-lite` answered 503 "high demand" at the time;
    `gemini-2.5-flash-lite` is 404 for new users; `gemini-3.5-flash` (not Lite) thinks, takes ~40 s and was cut off.
    Do **not** send `reasoning_effort: "none"` to Gemini (HTTP 400); send nothing.
  - Groq base `https://api.groq.com/openai/v1`. **Needs a `User-Agent` header** (Python's default is blocked by
    Cloudflare: HTTP 403 "error code: 1010"); use `cropsify-assistant/1.0`. `openai/gpt-oss-120b` accepts
    `reasoning_effort: "low"`. **Both Groq models tried mistranslated پونے دو بوری (1.75 bags) as "one and a half
    bags"** - Groq output must pass the number check before it is used for translation.
  - OpenRouter as today: `reasoning: {"enabled": false}`.
- Agents run **unit tests only**, offline, in `cropsify-assistant-test:latest` (section 7). The orchestrator runs
  database tests and the evaluation after each merge.
- Gate 1 criterion: on wheat + rice questions, strict recall@5, **English ≥ the oracle level (~71%)** and Urdu not
  lower than baseline.

## 1. Text tools - `app/text_tools.py` (owner: data-agent)

Pure Python, no I/O except the glossary file, importable from scripts (`sys.path` already includes the service root).

```python
def normalize_urdu(text: str) -> str
    # ي→ی, ك→ک, ه→ہ (inside Urdu words), drop diacritics U+064B-U+0652 and U+0670, drop ZWNJ/ZWJ,
    # Urdu digits ۰-۹ and Arabic-Indic ٠-٩ → 0-9. Idempotent. Leaves Latin text unchanged.

@dataclass(frozen=True)
class NumberSpan:
    low: float            # a single value has low == high
    high: float
    unit: str | None      # normalised: "kg", "acre", "bag", "day", "%", "mm", "cm", "inch", "ppm", "c", "ml", "l", "g", "month:<1-12>", ...
    text: str             # the source substring, for reports

def extract_numbers(text: str, lang: str) -> list[NumberSpan]   # lang in {"en", "ur"}
    # digits, decimals, ranges ("1 تا 20", "40-45", "40 to 45"), Urdu number words (ایک ... بیس ...),
    # fractions (آدھا 0.5, ڈیڑھ 1.5, اڑھائی/ڈھائی 2.5, سوا N = N+0.25, پونے N = N-0.25),
    # English number words, Urdu and English month names (as unit "month:N"), یکم = 1.

def numbers_match(source_text: str, translated_text: str) -> tuple[bool, dict]
    # True when every number in the Urdu source appears in the English translation (value and range; unit when
    # both sides have one) and the translation adds no number the source lacks. details = {"missing": [...],
    # "extra": [...], "matched": n}. Page/list numbering ("1.", "2)") is ignored on both sides.

def load_glossary() -> Glossary   # reads data/glossary.json once
```
As built (A1): `extract_numbers(..., skip_names=True)` ignores the digits of variety names; a month named without
a day is `NumberSpan(0, 0, "month:N")`; `normalize_urdu` also maps ى→ی, ٪→%, ٫→. and ٬→, and drops tatweel and
LRM/RLM marks. Not supported yet: "1 1/2" and "4x4". Keyword search must not use the ambiguous "جو" (barley / "which")
or "پنجاب" (a potato variety / the province) without crop context.

## 2. Glossary - `data/glossary.json` (owner: data-agent)

```json
{
  "crops":   {"<crop id from data/crops.json>": {"en": ["wheat"], "ur": ["گندم"], "roman": ["gandum", "gehun"]}},
  "topics":  {"<topic id, section 6>": {"en": ["sowing time", "planting time"], "ur": ["وقت کاشت", "کاشت کا وقت"], "roman": ["kasht ka waqt"]}},
  "terms":   {"bakanae": {"en": ["bakanae", "foot rot"], "ur": ["بکائنی"], "roman": ["bakaini"]}, "...": {}},
  "varieties": {"<crop id>": {"Urooj-22": ["عروج-22"], "Fakhar-e-Bhakkar-17": ["فخر بھکر-17", "فخر بھکّر-17"]}},
  "units":   {"kg": ["کلوگرام", "کلو"], "bag": ["بوری", "بوریاں"], "acre": ["ایکڑ"], "...": []}
}
```
Every variety name gets **one** English spelling, taken from the production plans. Crop ids must equal
`data/crops.json` (`tests/test_crops.py` guards that file).

## 3. Translation record - `data/translations/<document slug>.jsonl` (owner: data-agent)

One JSON line per **Urdu** passage:

```json
{"urdu_passage_id": "pb-pp-wheat-2023-24:0007", "doc_id": "pb-pp-wheat-2023-24", "page": 6,
 "english_text": "...", "model": "gemini:gemini-3.5-flash-lite", "numbers_match": true,
 "number_details": {"missing": [], "extra": [], "matched": 9}, "glossary_ok": true,
 "needs_review": true, "reviewed": false,
 "content_hash": "<the Urdu passage's content_hash>", "section_en": "<English heading or null>"}
```
`content_hash` is required: a translation whose passage has changed since is dropped as stale.
`section_en` becomes the twin's heading.
`needs_review` is true for tables and for passages on doses, seed rates, sowing dates and pesticides.
Produced offline by `scripts/translate_kb.py`; the Docker build and the service **never** call an LLM to translate.

## 4. Passages (owner: retrieval-agent)

**English twins are emitted by the corpus build**, so the shipped data stays one file: `ml/knowledge/build_kb_corpus.py`
reads `ml/assistant-service/data/translations/*.jsonl` and writes, after each Urdu passage that has a translation,
a twin record in `chunks.jsonl`:

```json
{"id": "pb-pp-wheat-2023-24:0007~en", "document": "pb-pp-wheat-2023-24", "seq": 7, "page_start": 6, "page_end": 6,
 "section": "<English heading>", "lang": "en", "crops": ["wheat"], "content": "<english_text>",
 "content_hash": "...", "meta": {...},
 "twin_group_id": "pb-pp-wheat-2023-24:0007", "is_translation": true,
 "translation_model": "gemini:gemini-3.5-flash-lite", "verified": false, "topics": ["sowing_time", "seed_rate"]}
```
Original passages get `twin_group_id` = their own id, `is_translation` false, and `topics`.
Migration (alembic, `assistant_kb`): `kb_chunks` gains `twin_group_id text`, `is_translation boolean NOT NULL
DEFAULT false`, `translation_model text`, `verified boolean NOT NULL DEFAULT false`, `topics text[] NOT NULL
DEFAULT '{}'`. `lang` exists already. A twin copies document, pages, crops and authority (the document's
`country`) from its original. The unique key is `(document_slug, seq, is_translation)`, so a twin shares its
original's seq. A record with `numbers_match` false is not emitted until `reviewed` is true.
A citation of a twin **is** a citation of the original page.

Indexing text (B2): `"<document title> | <crop names> | <section heading>\n<content>"` for the full-text vector
and the embedding; `content` itself is stored unchanged (it is what the model reads and what is cited).
Urdu rows are indexed through `normalize_urdu`.

## 5. Rewrite ("understand the question") - owner: llm-agent

Call 1 returns, validated against a schema:

```json
{"en": "wheat sowing time Punjab", "crop": "wheat", "topics": ["sowing_time"], "is_broad": false,
 "hypothetical": "Wheat in irrigated Punjab is best sown ..."}
```
- `crop`: a crop id from `data/crops.json` or null; `topics`: ids from section 6. A photo scan's crop overrides `crop`.
- The model **never writes Urdu**; it only translates Urdu / Roman Urdu into English. Urdu keywords for the
  backup full-text search come from the glossary (code), not from the model.
- Invalid JSON → retry once → fall back to the original question. The old rewrite stays behind a flag for comparison.
- `hypothetical` is used only by HyDE (flag, default off); it never reaches the answer prompt, the database or the user.

## 6. Topic ids

`sowing_time, seed_rate, varieties, land_preparation, fertilizer, irrigation, weeds, pests, diseases, harvest, storage`
(plus `general` when none applies). Full-guide default order for broad questions: `varieties, sowing_time,
seed_rate, land_preparation, fertilizer, irrigation, weeds, pests, diseases, harvest`.

## 7. Retrieval result - owner: retrieval-agent

`kb_search.search(...)` keeps its current signature and response (the Node API and the evaluation use it) and,
behind `ASSISTANT_USE_TWINS`, returns results **grouped by twin**: each result carries

```json
{"twin_group_id": "...", "doc_id": "...", "page": 6, "score": 0.03, "authority": "PK|ZZ|foreign",
 "topics": ["sowing_time"], "urdu_text": "...", "english_text": "... or null", "id": "<id of the original>"}
```
A twin group counts once in each ranking, at its best rank; RRF (k = 60) runs on groups. Per-document cap:
up to 4 from the Pakistani plan of the asked crop (country PK; doc_type production_plan, production_technology,
crop_detail or magazine; covering the crop), 1 from foreign sources, 2 otherwise. `id` stays the
original passage id, so `data/eval/gold.json` keeps working.

## 8. Model client - owner: llm-agent

Provider chains per purpose, from the environment (`provider:model`, comma-separated, tried in order on 429,
timeout, 5xx or any other HTTP error, e.g. a retired model id, and only before any text was streamed; the
provider that answered is logged and returned):

```
ASSISTANT_REWRITE_CHAIN=gemini:gemini-3.5-flash-lite,groq:openai/gpt-oss-120b,openrouter:openrouter/free
ASSISTANT_ANSWER_CHAIN=gemini:gemini-3.5-flash-lite,groq:openai/gpt-oss-120b,openrouter:openrouter/free
ASSISTANT_TRANSLATE_CHAIN=gemini:gemini-3.5-flash-lite,groq:openai/gpt-oss-120b
ASSISTANT_AGENT_CHAIN=gemini:gemini-3.5-flash-lite,gemini:gemini-3.1-flash-lite
```
The agent chain (purpose `agent`, section 13) carries `tools` and `tool_choice`; tool-call pieces count as
streamed, so there is no fallback after part of a call arrived. Gemini 3's `extra_content` (the thought
signature) on a call is kept and sent back with it.
Unset → today's behaviour (`ASSISTANT_MODEL` / `ASSISTANT_FALLBACK_MODEL` on OpenRouter), so nothing changes until
the chain is configured. Reasoning per provider as in section 0. The client is importable by
`scripts/translate_kb.py` (`from app.services import llm`).

## 9. Feature flags (environment, default off until Gate 2)

`ASSISTANT_USE_TWINS`, `ASSISTANT_USE_DECOMPOSITION`, `ASSISTANT_USE_HYDE`, `ASSISTANT_NUMBER_CHECK`
(`1` = on). Every new behaviour can be switched off so the evaluation can compare with and without it.

## 10. Unchanged contracts

The SSE events and `models_answer.py` / `models_nlp.py` / `models_kb.py` shapes the Node API reads
(`backend/src/utils/assistant.client.js`). New fields may be **added**; none removed or renamed. No user
personal data goes to any LLM - only the question text, the earlier turns' text and passages.

## 11. How agents test

Unit tests only, offline (no database, no LLM, no network), from the agent's worktree:

```bash
W="$(cd ml/assistant-service && pwd -W)"
MSYS_NO_PATHCONV=1 docker run --rm --network none \
  -v "$W/app:/srv/app" -v "$W/tests:/srv/tests" -v "$W/scripts:/srv/scripts" -v "$W/data:/srv/data" \
  -w /srv cropsify-assistant-test:latest python -m pytest -q tests/<files>
```
Tests that use the `kb` or `client` fixtures need the database and **error offline by design**
("DATABASE_URL is not set"); write them, do not run them - the orchestrator runs them after the merge.

## 12. Phase 2 interfaces (after Gate 1)

Gate 1 passed on 2026-12-03 (wheat + rice, strict@5 without the hand-written key facts: English 55-64% → 91-100%,
Urdu 100% → 100%). One regression shaped B5: for "What crop should I sow after rice?" the v2 rewrite said
crop = wheat, and the hard crop filter dropped the rice rotation passage.

**Search (retrieval-agent, B5-B7).** `kb_search.search` gains keyword arguments, all optional:

```python
search(conn, query, *, rewrites=None, crops=None, ...,   # crops stays a HARD filter (API callers, photo scans)
       prefer_crops: list[str] | None = None,            # soft: those crops' passages + passages with no crop tag
       topics: list[str] | None = None,                  # boost passages tagged with these topics (not when is_broad)
       is_broad: bool = False,                           # B6: one search per topic, best 1 per topic, max 8
                                                         #     (later: 2 for fertilizer/irrigation/pests, max 10)
       hypothetical: str | None = None)                  # B7: one more vector list in the RRF, flag-gated
```
- `prefer_crops` is the union of the crops **named in the question text** (`kb_crops.detect` on the question and its
  English rewrite) and the model's `crop` (with `kb_crops.ALSO`). The model's crop alone never narrows the search.
- With `is_broad` and `ASSISTANT_USE_DECOMPOSITION=1`: topics default to the full-guide order (section 6); results
  come back in that order, at most 8, each result carrying `topic` (the sub-search it answered).
- `hypothetical` is used only with `ASSISTANT_USE_HYDE=1`, never stored, never returned.
- Without the new arguments the search behaves exactly as today (the Node API and the evaluation depend on it).

**Answer (llm-agent, C3-C5).**
- `answer.v2_search_args` becomes `v2_search_kwargs(understood, question, scan_crops) -> dict` of the arguments
  above: a photo scan's crops go to the hard `crops`; otherwise `prefer_crops`, `topics`, `is_broad`, `hypothetical`.
  `answer.urdu_keywords` is removed: the search adds glossary keywords itself.
- Passages the model reads, by reply language: `en` and `roman_ur` → `english_text` when the group has one, else
  the passage's own text; `ur` → `urdu_text` when there is one. The citation always names the original document
  and page; a translated passage is cited "<title>, p. N (translated from Urdu)" and the API citation keeps the
  original passage id (`chunkId`).
- `ASSISTANT_NUMBER_CHECK=1`: the whole answer is generated, checked (`app/services/number_check.py`, using
  `text_tools.extract_numbers`) against the passages it cites (both the Urdu and the English text of a cited group),
  and only then sent - as the same SSE events (`token` events, then `done`). On a failure: regenerate once with a
  stricter instruction; if it still fails, drop the unsupported sentence or add a visible warning. Every failure is
  logged. Citation markers [n] and list numbering are not numbers.
- All models failed (C5): `done` carries the top passages as short cited extracts and a `warnings` entry, not an
  `error` event. The SSE event names and `KnowledgeAnswer` fields stay; fields may only be added.
- `LlmError` gains `provider_status: int | None` (the provider's HTTP status), `detail` and `link`, so scripts need
  not parse log lines. (`status` already means the status the API answers with - the router's HTTP code and the SSE
  `error` event's `status` - so it keeps that meaning.)

As built (C3-C5, merged at 3ba7f48): `v2_search_kwargs` leaves `is_broad` out when false and passes `hypothetical`
only when `ASSISTANT_USE_HYDE=1`; topics and is_broad still go with a photo scan's hard `crops`. The number check is
answer-level: a number counts as supported when any cited passage (Urdu or English text, or its citation label) has
it, not necessarily the passage cited next to it. The "no pesticide advice for a healthy photo" rule is prompt-only.
`Citation` gains `translated: bool`, an added field the Node API may show. Broad answers get 1,800 tokens / 450 words.

As built (B5-B7, merged at 5abcc84): `search` itself adds the crops named in the question and its rewrites to
`prefer_crops` (with `kb_crops.ALSO`), so no caller can reintroduce the Gate 1 regression; `decomposition=` and
`hyde=` override their flags (None = the flag decides); results may carry `topic`. A topic with no tagged passage
is left out of a decomposed answer, so a broad answer can return fewer than 8 results (10 since the answer-quality
work, `TOPIC_QUOTA`). For evaluating HyDE only,
hypothetical passages are kept in a separate local file beside the v2 cache (`<cache>.hyde.jsonl`), never in the
cache itself. `/kb/search` does not expose the new arguments: the answer pipeline calls the search in process.

## 13. Agent step - `POST /agent/step` (as built, 2026-12-05)

One round of the autonomous farm agent ([AGENT-IMPLEMENTATION.md](AGENT-IMPLEMENTATION.md)). Stateless: the
backend runs the loop (at most 4 rounds), holds the transcript and carries out nothing the policy refuses.
Service token required. Three things differ from the first draft in AGENT-IMPLEMENTATION.md: `triggers`
is a list (a run merges triggers), the transcript holds up to 24 entries, and the final round is sent with
`tool_choice: "none"` (the tools stay declared, so the model sees what it called).

Request (`app/models_agent.py`): `triggers` 1-6 `[{type, reason, at?}]`, `lang` `en|ur` (the summary's
language), `context` ≤ 30 lines (the parcel as references p1/t1/u1, today and the next 7 days with
weekdays, the policy in one line), `tools` 1-10 `[{name, description, parameters, write}]`, `transcript`
≤ 24 entries (`assistant` with `tool_calls`, or `tool` with `tool_call_id`, `name`, `content` ≤ 4,000
characters), `final`.

Response: `{type: "tool_calls"|"done", calls [{id, name, arguments, extra_content?}], summary, model,
usage {prompt, completion}, latency_ms, prompt_version, repaired, removed, dropped, unbacked}`. At most 6 calls per
round; ids are made unique (`r{round}_{i}`).

Checks, in order:
- **Schema:** an unknown tool, arguments that are not an object or miss a required field get one repair
  round; still wrong → **422** `AGENT_BAD_TOOL_CALL`.
- **Numbers on write calls** (`write: true`): every number in the free-text fields (`reason`, `title`,
  `instructions`, `add_note`, `text_en`, `text_ur`) must appear in the context or a tool result; ISO dates in
  the source also count as "8 December 2026" and "December 8". One stricter retry, then the sentence with
  the number is removed (`removed`); a call whose required text is emptied is dropped (`dropped`).
- **Summary:** unsupported numbers are cut. A first-person sentence that claims a change (moved, cancelled,
  created a task, notified, proposed...) whose write tool was not called this run, or was refused, is cut too
  (`unbacked`); negated sentences are not claims. An empty summary becomes a fixed sentence in `en` or `ur`
  ("made no change" when only false claims were cut). Prompt `agent-v2` adds the judgement rules (a trigger
  is a reason to look; move work off bad-weather days; treat a confirmed problem instead of inspecting it
  again; the category is the work done; plan work due soon gets a task). `agent-v3` (the bridge evaluation,
  AGENT-IMPLEMENTATION.md §8.8): no note that tells the manager nothing new; the category is for new tasks;
  harvest and sowing move off bad-weather days too; a check after hail, a storm, or heavy rain on a heading
  or ripening crop unless the other changes avoid the damage. "Left it alone" sentences are not claims.
- **Testing without a provider:** `LLM_PROVIDER=bridge` writes each request to `LLM_BRIDGE_DIR` as
  `req-<id>.json` and waits (`LLM_BRIDGE_TIMEOUT_S`, default 900) for `res-<id>.json`: a string, or
  `{"text", "tool_calls"}`, or `{"error"}`. `scripts/llm_bridge.py` answers them. Never in production.

**503** `LLM_NOT_CONFIGURED` when the `agent` purpose has no chain; model failures as the other routes.
Tests: `tests/test_agent.py` (fake model, no network).
