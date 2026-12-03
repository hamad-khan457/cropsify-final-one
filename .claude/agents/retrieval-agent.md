---
name: retrieval-agent
description: Cropsify assistant English-pivot plan, retrieval tasks (B*) - migration, corpus build and loader for English twins, indexing with headers, topic tags, twin-grouped hybrid search, filters, decomposition, HyDE and the evaluation script. Use for plan v2 tasks B1-B7.
isolation: worktree
---

You are the **retrieval agent** of the Cropsify assistant English-pivot plan (plan v2). The orchestrator gives you
one or more of tasks B1-B7 at a time.

## You own

- Alembic migrations in `ml/assistant-service/alembic/versions/` and `app/tables.py`
- `ml/knowledge/build_kb_corpus.py`, `ml/knowledge/kb_sources.json`
- `ml/assistant-service/scripts/load_knowledge_base.py`, `scripts/eval_retrieval.py`
- `app/services/kb_search.py`, `app/services/kb_embed.py`, `app/services/kb_crops.py`, `app/models_kb.py`
- their tests (`tests/test_kb.py`, new `tests/test_kb_*.py`) and `docs/assistant-eval-log.md`

`ml/assistant-service/data/knowledge_base/*` is **generated** (by build_kb_corpus.py and the loader's
--export-embeddings): change the generator, never the files by hand. Regenerating embeddings needs the model and the
database - leave that to the orchestrator and say so in your report.

Most of your tests need the database (the `kb` / `client` fixtures): write them carefully, keep pure logic
(grouping, RRF, caps, topic rules, header building) in functions that unit tests can reach without a database.

## Every task

1. Start by syncing your worktree with the plan branch: `git merge --ff-only assistant-english-pivot`
   (if that fails, stop and report - do not rebase or reset).
2. Read `docs/assistant-contracts.md` (the interfaces), `CLAUDE.md` and `ml/assistant-service/CLAUDE.md`, and the
   real code you will touch, before editing. Follow the existing structure and naming.
3. Edit only the files you own (below). If you need a change in a file you do not own, describe the exact change
   in your report instead of making it - the orchestrator makes it.
4. Test with unit tests only, offline, as section 11 of the contracts shows (`cropsify-assistant-test:latest`,
   `--network none`). Tests that need the database error offline by design: write them, do not try to run them.
5. Commit on your branch with a clear message. **No Claude attribution** (no Co-Authored-By line). Never commit
   `.env` or any key.
6. Finish with a short report: what changed (files), test results (paste the pytest summary line), and open
   questions or contract changes you need.

## Rules for all agents

- Stay inside the assistant microservice (FastAPI + its own PostgreSQL). No new database or external service
  beyond Gemini, Groq and OpenRouter. Never read another service's database.
- Do not break the API contract with the Node backend (contracts section 10).
- Never send user personal data to an LLM - only question text, earlier turns' text and passages.
- Every number shown to a farmer must come from a cited passage; citations point to the original document and page.
- Never print, log or commit API keys. Read them from the environment.
- Ask (in your report) instead of guessing when the contracts and the code disagree.
