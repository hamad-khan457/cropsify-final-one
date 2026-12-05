# cropsify-assistant-service

The AI assistant microservice (SRS Module 9): one of the three AI services of the SRS's AI Microservices
Layer, beside `cropsify-agro-service` (crop recommendation) and `ml/satellite-service` (satellite ML).

One job: answer a farmer's chat message, in Urdu, Roman Urdu or English.

| Endpoint | What |
|---|---|
| `POST /api/v1/nlp/classify` | `{text}` → `intent` (kb_question, farm_status, finance, market_price, diagnosis, greeting, out_of_scope), `confidence`, `low_confidence` (< 0.5), `lang` (ur / roman_ur / en), `crops`, `features`, `alternatives` |
| `POST /api/v1/answer/knowledge` | `{question, lang, history, crop_hint?, scan?, symptoms?, likely?, search_for?}` → server-sent events: `token` `{text}` as the answer is written, then `done` `{content, citations, warnings, rewrites, crops_named, model, usage}`, or `error` `{message, code, status}` if the model fails mid-answer |
| `POST /api/v1/answer/figures` | `{question, lang, topic, facts}` → `{content, warnings, model, usage}`: the farm's own figures in the farmer's language, every number checked |
| `POST /api/v1/kb/search` | `{query, rewrites?, crops?, lang?, doc_types?, countries=["PK","ZZ"], mode="hybrid", limit=6}` → passages with citation (document, page, section), `match`, `crops_named`, the `mode` used, and `warnings` |
| `GET /api/v1/kb/documents` | Every source with pages read, `pages_missing` by reason and `skip_reason` |
| `GET /api/v1/kb/chunks/{id}` | One passage, for a citation |
| `POST /api/v1/llm/check` | One real one-token call to the model (the admin panel's Integrations check) |
| `GET /health`, `GET /api/v1/health` | Open, free: database (passage count), embedding model state, which language model would answer. 503 while the database is down |

Every `/api/v1` call except `/health` needs `X-Service-Token` (`ASSISTANT_SERVICE_TOKEN`); an empty token
disables the API. The Node API is the only caller: there is no host port in `docker-compose.yml`. It sends
an `X-Request-ID`, which this service puts on every log line and forwards to the language model.

## What is here, and what is not

**Here:** the classifier, the knowledge base (`cropsify_assistant` database: `kb_documents`, `kb_chunks`,
`kb_loads`), the embedding model, the prompts, the language model, and the rules enforced on what it
answers (`app/services/prompts.py`):

- doses and rates are removed from passages that are not Pakistani (IN, ZZ) before the model sees them;
- answers cite passages as `[n]`, and an answer citing none carries a warning;
- anything about spraying gets the protective-equipment line and the helpline 0800-17000;
- a figures answer that states a number not among the figures is replaced by the figures themselves.

**Not here:** users, conversations, limits, routing, canned replies, the guided diagnosis and the farm's
figures stay in the Node API (`backend/src/modules/assistant`), which owns those records. This service sees
only what an answer needs: the question, the earlier turns, a scan's label and confidence, and the figures
the Node API read. Never a name, CNIC, phone number or email.

## The pipeline (`app/services/answer.py`)

```
POST /answer/knowledge
  rewrite      the cheap model turns the question (and the last 4 turns) into an English and an Urdu
               search query; a failed rewrite searches the question as asked
  search       hybrid search in process: full text + e5 vectors + a crop ranking, fused (RRF);
               optionally reranked by a cross-encoder and cut at a score, and plan passages joined
               with their neighbours (see "Answer quality")
  prompt       numbered passages, non-Pakistani doses removed, the search's warnings, the reply language,
               the last two turns of history without their old citation markers
  answer       the model, streamed token by token
  rules        citations parsed, uncited flagged, safety line appended (streamed as a last token)
```

The rewrite and search run before the stream opens, so a knowledge base that is down is a plain 503.

## Answer quality

Gate 2 answers were mostly right but thin: one passage of a multi-page schedule, unrelated passages
in the prompt, Roman Urdu written from a machine translation, and a prompt that listed only
prohibitions. Each fix below is behind its own flag (all off by default) so it can be measured on
and off; turn on only what the measurements support.

| Flag | What changes | Where |
|---|---|---|
| (always) | The answer step gets the last 4 messages, each at most 600 characters, assistant turns without `[n]` markers, "Sources:" tails or the safety line. The rewrite still gets the history as sent. | `prompts.answer_history` |
| `ASSISTANT_PROMPT_V2` | The prompt says how to write: direct answer, then steps with exact quantities, then the conditions (irrigated/rainfed, soil, previous crop); synthesise across passages; edition named once; about 220 words (500 broad); an answer shape per language with no numbers in it; search notes followed, not recited (the app shows them). Every grounding rule is unchanged. | `prompts.knowledge_prompt(v2=True)` |
| `ASSISTANT_ROMAN_FROM_URDU` | A Roman Urdu reply reads a Urdu passage in Urdu, with its English twin beside it for reference. | `prompts.passage_text` |
| `ASSISTANT_USE_EXPAND` | A result from a Pakistani plan or crop guide is joined with the passages just after and before it in the same section (seq ± 1), within 1,800 characters per result and 9,000 in all. Its id and citation stay; its pages widen; `expanded_ids` lists what was joined. | `kb_search.expand_neighbours` |
| `ASSISTANT_USE_RERANK` | Twin-grouped search fuses `RERANK_POOL` (10) candidates, `BAAI/bge-reranker-v2-m3` scores each against the English query (0-1, our own sigmoid), and those below `RERANK_MIN_SCORE` are cut (never fewer than `RERANK_MIN_KEEP`, 3). A broad question's sub-searches rerank only their own 6. No model, no rerank: the fused order stands. | `kb_rerank`, `kb_search._grouped` |
| (always) | A broad question's fertilizer, irrigation and pest topics take two passages; at most 10 results. | `kb_search.merge_topic_results` |

The reranking model is baked into the image only with the build argument `KB_RERANK_MODEL`
(`KB_RERANK_MODEL=BAAI/bge-reranker-v2-m3 docker compose build assistant-service`; about 2 GB of image
and memory). It runs where `KB_RERANK_DEVICE` says: `cpu` by default (about 30 s a search: too slow
to switch on), `cuda`/`auto` on an NVIDIA GPU, in fp16 where the card is fast at it (`KB_RERANK_FP16`).
A GPU machine starts the stack with `docker-compose.gpu.yml` (CUDA torch, the model baked in, rerank on at
0.8 / 10): [docs/GPU-SETUP.md](../../docs/GPU-SETUP.md). `scripts/time_rerank.py` reports the seconds
per search on the machine it runs on, without a database. Changing a chunk's text (for example to repeat a table's header row) is deliberately not
done here: it changes `content_hash`, and every changed Urdu passage would need a new English twin.

**Measuring.** `scripts/eval_retrieval.py --as-served` searches with the service's own limit and adds
`gold_cov` (share of the gold passages the model reads, joined neighbours included) and `noise`
(share read that is neither gold nor from an expected document); `--expand`/`--rerank on|off` override
the flags and `--rerank-sweep` reports both at each `RERANK_MIN_SCORE`. `scripts/eval_answers.py`
runs the 32 Gate 2 questions and two follow-ups through the whole pipeline (paid calls; cached per
question, flags and model chain) and `--compare A B` writes them side by side for grading.

## The language model (`app/services/llm.py`)

| `LLM_PROVIDER` | |
|---|---|
| `openrouter` (default) | `OPENROUTER_API_KEY`; `ASSISTANT_MODEL` (default `openrouter/auto`), `ASSISTANT_FALLBACK_MODEL` tried once if the first fails before any text arrives, `ASSISTANT_REWRITE_MODEL` for the rewrite (default the fallback, else the main model). `LLM_TIMEOUT_S` per call, default 30 |
| `ollama` | A self-hosted open model: `docker compose --profile llm up`, then once `docker compose exec ollama ollama pull qwen2.5:7b` (`OLLAMA_MODEL`). Falls back to OpenRouter when it fails and a key is set. On a CPU, expect slow answers |
| `fake` | Deterministic answers built from what it was given, no network: tests and demos without a key |

Both real providers speak the OpenAI chat-completions protocol, so one streaming client serves both.
Without a configured model the answer endpoints answer 503 `LLM_NOT_CONFIGURED`; classification and
search still work.

## Quick start

```bash
pip install --index-url https://download.pytorch.org/whl/cpu torch   # CPU-only; the default wheel bundles CUDA
pip install -r requirements-dev.txt
export DATABASE_URL=postgresql+psycopg://assistant_kb:<password>@127.0.0.1:5433/cropsify_assistant
alembic upgrade head
python scripts/load_knowledge_base.py       # data/knowledge_base -> kb_documents/kb_chunks; idempotent
ASSISTANT_SERVICE_TOKEN=dev LLM_PROVIDER=fake uvicorn app.main:app --reload --port 8002
pytest -q
```

The database and role come from `postgres/init/10-service-databases.sh` (a new volume runs it by itself;
on an existing one, run it by hand as its header says). From the host the database is on **5433**: a
native Windows PostgreSQL owns 5432 on the main dev machine.

Tests: `test_prompts.py` (the rules, pure), `test_answer.py` (the answer endpoints with the fake model and a
stubbed search), `test_kb.py` (loader and search against a throwaway schema, `assistant_kb_test`, which
must exist: `CREATE SCHEMA assistant_kb_test AUTHORIZATION assistant_kb;`), `test_nlp.py` (the classifier),
`test_crops.py` (the bundled crop list matches the agro service's).

## Data it owns

- `data/knowledge_base/`: the corpus built by `ml/knowledge/build_kb_corpus.py` (documents.json,
  chunks.jsonl, COVERAGE.md) and the precomputed vectors (embeddings.npz). Loaded on every container start;
  an unchanged document writes nothing, and each change appends a `kb_loads` row.
- `data/crops.json`: a copy of the agro service's crop list, so tagging and validating crops needs no call
  to that service and no access to its database. `tests/test_crops.py` fails when the two differ.
- `data/nlp/intents.csv` and `artifacts/nlp/`: the classifier's training data and trained model.
- `data/eval/` and `artifacts/eval/`: the retrieval evaluation.

## Search and classifier (SRS M9 FE-1, FE-4)

**Search** (`app/services/kb_search.py`, `kb_embed.py`, `kb_crops.py`) has three modes.
`text` is PostgreSQL full text (English stemmed, Urdu as written). `vector` compares the question's
`intfloat/multilingual-e5-small` embedding with every passage's: 384 floats in `kb_chunks.embedding`
(`real[]`; the database image has no pgvector, and at ~4,500 passages the service holds them in memory
and compares them by brute force). `hybrid`, the default, fuses the rankings by **Reciprocal Rank
Fusion** (k = 60), plus a ranking within the crops the question names in English, Urdu or Roman Urdu.
That ranking is a boost, not a filter. At most two passages come from one document while others remain.
`/answer/knowledge` passes its own English and Urdu rewrite of the question as `rewrites`, and each phrasing's
rankings join the fusion. If the model is missing, search runs as `text` and says so in `mode`.

The vectors ship with the build (`data/knowledge_base/embeddings.npz`, float16). The loader takes a
passage's vector from that file when its content hash matches and embeds only the rest, so a container
start does not spend a quarter of an hour on a CPU. After rebuilding the corpus, run
`python scripts/load_knowledge_base.py --export-embeddings`; `test_kb.py` fails until you do.

Measured by `scripts/eval_retrieval.py` on `data/eval/questions.jsonl`: 86 questions (47 English,
24 Urdu, 15 Roman Urdu, 5 off-topic), each labelled with the documents that answer it. Recall@5 is the
share of answerable questions with such a passage in the top 5:

| | text | vector | hybrid |
|---|---|---|---|
| question only | 0.63 | 0.74 | **0.77** (MRR@10 0.68) |
| plus English + Urdu rewrite | 0.83 | 0.85 | **0.89** (MRR@10 0.78) |

The rewrites in that second row are hand-written (`data/eval/rewrites_oracle.jsonl`), so the row is an
upper bound on the service's LLM rewriting, not a measurement of it. By language, hybrid without
rewrites: Urdu 0.87, Roman Urdu 0.86 (text alone: 0.21), English 0.68. English is weakest because most
Pakistani crop guidance here is in Urdu, and e5-small links English to Urdu only weakly. Rejecting
off-topic questions is the classifier's job: full text matches some word of almost any question.
Full results: `artifacts/eval/`.

**Classifier** (`app/services/nlp.py`). Urdu script is detected by rule (share of Arabic-script letters).
Roman Urdu vs English, and the intent, are logistic regressions trained on `data/nlp/intents.csv`:
446 hand-written messages, 7 intents × 3 languages. The intent model uses character n-grams, word
n-grams and the e5 sentence embedding ×4. `python scripts/train_intent.py` retrains it and writes
`artifacts/nlp/intent.joblib` and `metrics.json`. Stratified 5-fold cross-validation:

| | accuracy | macro F1 |
|---|---|---|
| intent, n-grams + embedding (served) | 0.93 | 0.93 (en 0.98, ur 0.93, roman_ur 0.86) |
| intent, n-grams only (fallback without the model) | 0.78 | 0.76 |
| language (ur / roman_ur / en) | 0.99 | |

The weakest class is `out_of_scope` (F1 0.85). It fails safe: a misread off-topic question goes to
knowledge-base search, which answers "not covered". If the installed scikit-learn differs from the
one that saved the artifact, the model is retrained from the CSV in memory at first use.
