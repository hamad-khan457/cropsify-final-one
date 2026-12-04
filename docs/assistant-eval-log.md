# Assistant retrieval: evaluation log

What changed in retrieval during the English-pivot plan (plan v2), and how to measure it with
`ml/assistant-service/scripts/eval_retrieval.py`. Newest entry first. Numbers come from the orchestrator's
runs against the database; agents record what they changed and how to measure it.

## 2026-12-04: Answer quality - measurement, history, prompt v2, expansion, reranking

Why: Gate 2 answers were mostly right but thin. Recall@5 only says one gold passage was found, not that
the answer could be complete, and the committed results predate rewrite v2. What changed (flags off by
default, ml/assistant-service README "Answer quality"):

- **Measurement.** `eval_retrieval.py --as-served` (the service's own limit), `gold_cov`, `noise`,
  `--expand`/`--rerank on|off`, `--rerank-sweep`; `scripts/eval_answers.py` over
  `data/eval/answer_questions.jsonl` (32 Gate 2 questions + 2 follow-ups with cited history).
- **History** (always): the answer step gets the last 4 messages without old `[n]` markers.
- `ASSISTANT_PROMPT_V2`, `ASSISTANT_ROMAN_FROM_URDU`, `ASSISTANT_USE_EXPAND`, `ASSISTANT_USE_RERANK`
  (`BAAI/bge-reranker-v2-m3`), and two passages for heavy topics of a broad question (`MAX_BROAD` 10).

How to measure (from `ml/assistant-service`, database up, the v2 rewrite cache from Gate 1 or a live run):

```bash
G="--gold data/eval/gold.json --as-served --live-rewrites-v2 artifacts/eval/rewrites_v2.jsonl --modes hybrid"
python scripts/eval_retrieval.py $G --expand off --rerank off --out artifacts/eval/aq_base.json
python scripts/eval_retrieval.py $G --expand on  --rerank off --out artifacts/eval/aq_expand.json
python scripts/eval_retrieval.py $G --rerank-sweep --expand off --modes hybrid      # choose RERANK_MIN_SCORE
RERANK_MIN_SCORE=<chosen> python scripts/eval_retrieval.py $G --expand on --rerank on --out artifacts/eval/aq_both.json
python scripts/eval_retrieval.py --compare artifacts/eval/aq_base.json artifacts/eval/aq_both.json
python scripts/eval_answers.py --label base
ASSISTANT_PROMPT_V2=1 ASSISTANT_ROMAN_FROM_URDU=1 ASSISTANT_USE_EXPAND=1 ASSISTANT_USE_RERANK=1   RERANK_MIN_SCORE=<chosen> python scripts/eval_answers.py --label aq
python scripts/eval_answers.py --compare base aq      # grade artifacts/eval/answers_base_vs_aq.md by hand
```

Accept a flag when `gold_cov` rises and `noise` falls with no recall@5 loss and declined 5/5 kept, and
its graded answers are no worse on any of correct / complete / conditions / organised. Results:

| run | recall@5 | strict@5 | gold_cov | noise | ms |
|---|---|---|---|---|---|
| base | | | | | |
| + expand | | | | | |
| + rerank | | | | | |
| + both | | | | | |

## How to measure (Gate 1)

Gate 1 compares wheat and rice questions, including their agro-reference ones:

```bash
cd ml/assistant-service
Q="--only wheat rice agro-wheat agro-after-rice --gold data/eval/gold.json"
python scripts/eval_retrieval.py $Q --twins off --out artifacts/eval/gate1_off.json
python scripts/eval_retrieval.py $Q --twins on  --out artifacts/eval/gate1_on.json
python scripts/eval_retrieval.py $Q --twins on --live-rewrites-v2 artifacts/eval/rewrites_v2.jsonl \
    --out artifacts/eval/gate1_on_v2.json
python scripts/eval_retrieval.py --compare artifacts/eval/gate1_off.json artifacts/eval/gate1_on.json
```

- `--twins on|off` passes `search(twins=...)` explicitly. Without it the `ASSISTANT_USE_TWINS` flag
  decides, and the report records which one applied (`twins`, `twins_from`).
- `--only` restricts the answerable questions to the id prefixes. The 5 off-topic questions always run.
  They are reported apart from recall as a refusal test, `declined x/5`: the number that found no passage.
  Full text matches some word of almost any question, so the intent classifier turns most of them away,
  not retrieval.
- `--live-rewrites-v2 CACHE` runs rewrite v2 (`answer.understand_or_raise`). It searches as the service
  does (`answer.v2_search_args`: the English query as a rewrite, the crop as a filter).
  - The cache is separate from `--live-rewrites` and never holds `hypothetical`.
  - A failed call is not cached: an unreachable model stops the run, and unusable JSON skips the
    question. The next run asks again.
  - A question with no understanding yet is searched as asked, and the run says how many there were.
- Strict hits: `data/eval/gold.json` lists **original** passage ids, and every search result carries its
  original's id (contracts section 7). A passage found through its Urdu text and one found through its
  English twin are therefore matched by the same comparison.

**Baseline comparability.** B2 (below) changes what every passage is indexed by, so it changes flag-off
results too. The "old pipeline" numbers for Gate 1 therefore come from the committed code at `9456085`,
not from `--twins off` on this branch. `--twins off` here measures the new index without twins.

## 2026-12-03: Phase 2 - B5 crop preference and topics, B6 decomposition, B7 HyDE

The new search arguments are in contracts section 12. Without them the search is unchanged.

- **B5 `prefer_crops`** is a soft filter. It keeps the passages of the preferred crops and the passages
  with no crop tag (`c.crops && prefer OR cardinality(c.crops) = 0`).
  - The search itself always adds the crops named in the question and its rewrites
    (`kb_search.preferred_crops`, with `kb_crops.ALSO`), so the model's crop alone can never narrow it.
    This fixes the Gate 1 regression: "What crop should I sow after rice?" understood as crop = wheat
    now still keeps the rice rotation passage.
  - It is tested offline (`test_kb_phase2.py`) and against the database (`test_kb.py`).
  - The hard `crops` filter is unchanged and wins over the preference.
- **Topic boost.** `topics` adds one RRF list: the question's meaning within the passages tagged with
  those topics, of the crops in play. In text mode the list uses the question's words instead. There is
  no topic boost when `is_broad`.
- **B6 decomposition** (`ASSISTANT_USE_DECOMPOSITION`, or `decomposition=` in the search call). A broad
  question runs one sub-search per topic.
  - Which topics: the given ones, else the full-guide order.
  - Each sub-search adds "<crop> <topic>" as a phrasing (e.g. "wheat sowing time") and boosts that topic.
  - Each topic keeps its best result that is tagged with the topic, at most 8 results in all, each
    carrying `topic`.
  - A topic with no tagged passage is left out.
- **B7 HyDE** (`ASSISTANT_USE_HYDE`, or `hyde=`). `hypothetical` becomes one more meaning ranking,
  compared in memory. It never appears in a database query, the response or the answer prompt
  (`test_kb_phase2.py` records everything the search would send).

**Evaluation.**
- `--decomposition on|off` and `--hyde on|off` work like `--twins`.
- `--live-rewrites-v2` searches with the section 12 arguments (`eval_retrieval.v2_kwargs`; it uses
  `answer.v2_search_kwargs` once that exists).
- The v2 cache keeps `model`. Hypothetical passages go to a separate file next to the cache
  (`<cache stem>.hyde.jsonl`), and only when HyDE is on.
- Five broad questions (`broad-wheat-en/ur/roman`, `broad-rice-en/ur`) carry `topic_gold`: per
  topic, the plan passages that cover it, read from their headings.
  - They report **topic coverage**: the share of topics with a gold passage in the first 8 results.
  - Their gold.json entry is the union of their topic gold.
  - Their ids do not start with `wheat`/`rice`, so the Gate 1 `--only` command does not pick them up.
  - Measure with `--only broad`.

## 2026-12-03: B2 index text, B3 topic tags, glossary keywords

### B2: the indexed text

Full text and the embedding are now made from `index_text`, written by the loader with
`kb_embed.index_text`:

```
<document title> | <crop names> | <section heading>
<content>
```

- A Urdu passage gets the Urdu title (`title_ur`) and the Urdu crop names (`data/crops.json`), and the
  whole text goes through `normalize_urdu`.
- Questions get the same normalisation in `query_terms`, `kb_embed.ranked` and `kb_crops.detect`.
- `content` is stored, read by the model and cited unchanged.
- In `tsv`, the heading keeps weight A and the index text gets weight B (migration 0003).

`index_hash` (sha256 of the index text, 16 hex) keys the shipped vectors in `embeddings.npz`. A vector
made from any other text never matches: an older header, a renamed document, or the plain content
before headers. The loader also reloads a document whose index hash changed. **The committed
`embeddings.npz` is keyed by content hashes, so it matches nothing until it is regenerated**
(`load_knowledge_base.py --export-embeddings`).

Real model (e5-small), on the test corpus of `test_kb.py`, for the Urdu question
"گندم پر سست تیلے کا حملہ ہو تو سپرے کب کریں":

| passage | before headers | with headers |
|---|---|---|
| aphid control | 0.807 | 0.811 |
| sowing time | 0.814 | 0.791 |
| compost | 0.813 | 0.792 |

With the English rewrite "when to spray aphids in wheat", the aphid passage goes from 0.885 to 0.916.
An off-topic question ("submarine periscope repair") stays at 0.70-0.75, below the 0.80 floor.

### B3: topic tags

`app/services/kb_topics.py` holds the keyword rules over `data/glossary.json`:
- the topic phrases;
- the pest, disease and input terms, mapped to a topic in `TERM_TOPICS`;
- a few co-occurrence rules in `EXTRA`, such as زمین + تیاری and "sown".

A passage is tagged from its headings: its section, and the `# ...` lines inside a Urdu plan transcript.
Where the headings name no topic, its first 200 characters decide. A twin gets its original's topics.
Of the 4,598 passages, 2,093 are `general`.

Crop x topic passage counts (`python ml/knowledge/build_kb_corpus.py --topic-table`) cover original
passages of PK and ZZ sources and count once per crop tag. A passage on two topics counts in both
columns.

| crop | passages | sowing_time | seed_rate | varieties | land_preparation | fertilizer | irrigation | weeds | pests | diseases | harvest | storage | general |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| wheat | 958 | 17 | 6 | 17 | 9 | 310 | 54 | 18 | 26 | 27 | 36 | 31 | 470 |
| rice_basmati | 507 | 16 | 7 | 15 | 11 | 227 | 21 | 14 | 36 | 26 | 12 | 9 | 162 |
| rice_coarse | 507 | 16 | 7 | 15 | 11 | 227 | 21 | 14 | 36 | 26 | 12 | 9 | 162 |
| maize | 362 | 11 | 8 | 21 | 11 | 58 | 82 | 7 | 42 | 18 | 15 | 8 | 130 |
| cotton | 253 | 11 | 9 | 23 | 8 | 37 | 41 | 13 | 52 | 21 | 7 | 3 | 69 |
| tomato | 158 | 7 | 1 | 4 | 2 | 8 | 64 | 2 | 29 | 21 | 5 | 0 | 31 |
| potato | 155 | 7 | 2 | 10 | 3 | 26 | 17 | 4 | 29 | 31 | 7 | 4 | 43 |
| sugarcane | 151 | 15 | 10 | 25 | 14 | 22 | 23 | 23 | 30 | 17 | 12 | 1 | 15 |
| chickpea | 104 | 2 | 4 | 11 | 2 | 14 | 3 | 6 | 24 | 17 | 3 | 2 | 35 |
| mustard_rapeseed | 94 | 6 | 4 | 15 | 3 | 11 | 10 | 5 | 19 | 17 | 9 | 1 | 21 |
| groundnut | 90 | 5 | 3 | 11 | 3 | 24 | 4 | 6 | 8 | 8 | 5 | 1 | 31 |
| onion | 89 | 5 | 1 | 2 | 1 | 3 | 33 | 2 | 11 | 9 | 5 | 4 | 21 |
| sorghum | 73 | 4 | 1 | 9 | 1 | 8 | 4 | 3 | 21 | 8 | 9 | 1 | 23 |
| sunflower | 69 | 5 | 3 | 8 | 3 | 3 | 8 | 4 | 25 | 15 | 3 | 1 | 14 |
| lentil | 66 | 3 | 3 | 6 | 2 | 5 | 4 | 5 | 13 | 10 | 5 | 2 | 20 |
| pearl_millet | 57 | 4 | 3 | 5 | 3 | 7 | 5 | 4 | 12 | 7 | 7 | 0 | 19 |
| mungbean | 53 | 4 | 2 | 7 | 1 | 6 | 2 | 2 | 16 | 8 | 5 | 4 | 10 |
| chilli | 41 | 3 | 1 | 1 | 2 | 1 | 2 | 5 | 20 | 7 | 5 | 0 | 8 |
| soybean | 39 | 1 | 0 | 0 | 1 | 6 | 1 | 2 | 6 | 4 | 2 | 1 | 19 |
| barley | 38 | 2 | 0 | 0 | 0 | 4 | 3 | 2 | 8 | 5 | 2 | 1 | 16 |
| berseem | 38 | 4 | 3 | 3 | 3 | 6 | 3 | 5 | 7 | 5 | 6 | 0 | 7 |

Reading it:
- Wheat and rice fertilizer counts are high because the FAO fertilizer and plant-nutrition guides tag
  many of their passages with those crops.
- The Punjab plans give each crop one or two `sowing_time` passages.
- Storage is thin outside wheat and rice.

### Glossary keywords (twin search only)

With `ASSISTANT_USE_TWINS`, `kb_search.urdu_keywords(crops, topics)` adds one Urdu full-text ranking.
- **Topics:** found in the question and its rewrites by `kb_topics.topics_in`.
- **Crop:** the crops filter, or the crops the question names.
- **What it searches:** the glossary's Urdu forms for the topics, then for the crop, as phrases
  (`وقت <-> کاشت`). It runs only over the crop's Urdu passages when a crop is known.
- **No topic, no list:** a crop name alone would rank the crop's passages alike.
- **Ambiguous words:** جو and پنجاب are used only with a crop, which is the only case where the list is
  kept to one crop's passages.

This is how an English question ("When should wheat be sown?") reaches the Urdu wheat plan by words
even without a translation.
