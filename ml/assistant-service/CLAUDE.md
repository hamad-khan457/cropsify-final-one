# ml/assistant-service/ — AI assistant microservice (SRS Module 9)

FastAPI + SQLAlchemy Core over the `assistant_kb` schema of its own database, `cropsify_assistant`.
Classifier, hybrid knowledge-base search, and the RAG answer through the language model. **Never exposed
publicly**: no host port; the Node API is the only caller, with `X-Service-Token`.
Root rules: [../../CLAUDE.md](../../CLAUDE.md). Endpoints, pipeline and measurements: [README.md](README.md).
How it fits with the gateway: [docs/ASSISTANT-ARCHITECTURE.md](../../docs/ASSISTANT-ARCHITECTURE.md).

## Commands

```bash
uvicorn app.main:app --reload --port 8002
pytest -q                                  # LLM_PROVIDER is forced to fake: no test makes a paid call
alembic upgrade head
python scripts/load_knowledge_base.py      # data/knowledge_base -> kb_documents/kb_chunks; idempotent
python scripts/load_knowledge_base.py --export-embeddings   # after rebuilding the corpus
python scripts/train_intent.py             # after editing data/nlp/intents.csv
python scripts/eval_retrieval.py           # recall@5 / MRR, text vs vector vs hybrid
python scripts/eval_retrieval.py --gold data/eval/gold.json --as-served   # + gold_cov / noise of what the model reads
python scripts/eval_retrieval.py --rerank-sweep --gold data/eval/gold.json # choose RERANK_MIN_SCORE
python scripts/time_rerank.py --device auto  # reranker seconds per search here (GPU: docs/GPU-SETUP.md)
python scripts/serve_gpu_host.py --model DIR --hf-home DIR  # serve on the host GPU, settings from compose (GPU-SETUP 2c)
python scripts/eval_answers.py --label NAME # real answers to fixed questions (paid calls; by hand only)
python scripts/eval_answers.py --compare A B
python scripts/llm_bridge.py next --dir DIR   # LLM_PROVIDER=bridge: answer the service's model requests by hand
                                             # or as a Claude Code subagent (no API key; the farm agent's tests)
```

From the host, the database is on **5433**, not 5432. `test_kb.py` needs the `assistant_kb_test` schema
(created by `postgres/init/10-service-databases.sh`).

## Layout

```
app/routers/    nlp · kb · answer · health                        — thin
app/services/   answer (the RAG pipeline) · prompts (prompts + rules, pure) · llm (providers)
                kb_search · kb_embed · kb_crops (hybrid search) · nlp (intent + language classifier)
app/tables.py   kb_documents, kb_chunks, kb_loads (SQLAlchemy Core, no ORM)
app/models_*.py Pydantic contracts with the Node API
app/request_id.py  X-Request-ID middleware and log format
alembic/        migrations for assistant_kb
```

## Non-negotiables

- **The rules are code, not prompt.** Dose redaction, citations, the safety line and the figures check live
  in `services/prompts.py` and are unit-tested in `tests/test_prompts.py`. Telling the model is not enough.
- **Only what an answer needs comes in.** The Node API owns users and records; this service never receives
  a name, CNIC, phone or email, and must not ask for one.
- **The Node API reads these shapes.** `models_answer.py`, `models_nlp.py`, `models_kb.py` and the SSE events
  are a contract with `backend/src/utils/assistant.client.js` and `modules/assistant/assistant.service.js`;
  citations keep the camelCase shape the backend stores. Change both sides together.
- **Errors the service means** are `{"detail": {"message", "code"}}` (e.g. `LLM_NOT_CONFIGURED`); the
  backend's circuit breaker does not count them as the service failing.
- **No paid call in tests.** `tests/conftest.py` sets `LLM_PROVIDER=fake` before anything is imported.
- **The crop list is a copy** of the agro service's (`data/crops.json`); `tests/test_crops.py` guards it.
  Never read the agro database from here.
