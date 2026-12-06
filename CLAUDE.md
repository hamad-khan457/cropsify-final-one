# Cropsify

Intelligent farm management for Pakistani absentee landowners, their managers and field workers.
Final Year Project, COMSATS Islamabad. The requirements baseline is the SRS (`Cropsify_023_024.pdf`);
what is actually built is tracked in [docs/SRS-COVERAGE.md](docs/SRS-COVERAGE.md).

**Read before planning any feature work:** [docs/GOAL.md](docs/GOAL.md) (what "done" means and the build
order) and [docs/SRS-COVERAGE.md](docs/SRS-COVERAGE.md) (what exists vs. what the SRS promises).
Much of the Flutter UI renders `SampleData`, so a screen existing does **not** mean the feature exists.

## Components

| Path | What | Run |
|---|---|---|
| `backend/` | Node 18 + Express 4 REST API, PostgreSQL via `pg`. The only entry point for clients. | `npm run dev` · `npm test` |
| `cropsify/` | Flutter 3.24 app — landowner, manager, worker roles in one binary | `flutter run` · `flutter analyze` |
| `cropsify-agro-service/` | FastAPI crop-recommendation microservice, own database `cropsify_agro` (schema `agro_kb`). Never public. | `uvicorn app.main:app --reload --port 8000` · `pytest -q` |
| `ml/satellite-service/` | FastAPI satellite ML microservice — Sentinel-2 fetch, NDVI/NDMI, DBSCAN stress zones (strategy steps 3–6). Stateless, no database; loopback only. | `uvicorn app.main:app --reload --port 8001` · `pytest -q` |
| `ml/assistant-service/` | FastAPI AI assistant microservice (M9) — classifier, hybrid KB search, RAG answer through the LLM (OpenRouter / Ollama / fake), safety rules. Own database `cropsify_assistant`. Never public. | `uvicorn app.main:app --reload --port 8002` · `pytest -q` |
| `web/` | Vite + React + Tailwind admin panel | `npm run dev` |
| `ml/` | TFLite disease model artifacts. Inference runs in the Flutter app, not here. | — |
| `backend/migrations/` | Plain SQL, applied in filename order on every API start. Must be idempotent. | `npm run migrate` |

Architecture, data flow and service boundaries: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
Schema: [docs/DATA-MODEL.md](docs/DATA-MODEL.md). Endpoints: [docs/API.md](docs/API.md).
Per-component conventions: [docs/CONVENTIONS.md](docs/CONVENTIONS.md) and the `CLAUDE.md` in each component folder.

## Rules

- **Follow the existing layering.** Backend: `routes → validators → controller → service → repository`,
  raw SQL in the repository only. Flutter: `screen → AppState → repository → ApiService`. No shortcuts
  past a layer, no SQL outside a repository, no `http` calls outside `ApiService`.
- **Never trust the client for anything the server can derive.** Parcel area is measured from the
  PostGIS boundary, not taken from the request; timestamps are server-side UTC. Apply the same rule to
  wages, budgets and scores when those modules are built.
- **Microservices talk only through their APIs.** Each Python service owns its own database and role; never
  read one service's database from another, or from the backend. Backend clients for them live in
  `backend/src/utils/*.client.js`, go through `circuitBreaker.js` and forward `X-Request-ID`.
- **Every API response uses the envelope** `{ success, message, data }` (`backend/src/utils/response.utils.js`).
  Field-level errors are `errors: [{ field, message }]` — the Flutter client reads that exact shape via
  `AppException.errorFor(field)`.
- **Migrations are replayed in full on every start.** There is no migration-tracking table, so each file
  must be safe to run repeatedly (`IF NOT EXISTS`, guarded `DO` blocks, no unconditional `INSERT`).
- **Verify what you change, at the smallest useful scope:** `cd backend && npm test`,
  `cd cropsify && flutter analyze` (plus `flutter test test/<file>`), `cd cropsify-agro-service && pytest -q`.
  Report failures with the output — never claim a check passed without running it.
- **Secrets live only in `.env`** (gitignored, along with `backups/`). Never commit, print or index them.
- **Do not add Firebase or a new external dependency** without saying so explicitly first — the SRS names
  Firebase, the build deliberately uses its own JWT/bcrypt auth. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#deliberate-divergences-from-the-srs).
- Prefer targeted edits. Read the real source before editing; do not rewrite a file to change three lines.

## Repo graph — query before exploring

Indexes Dart only (`tools/repo-index/components.json`); backend/web are `_planned`.

```
R="python tools/repo-index/repograph.py"
$R build                  # incremental refresh (run after edits)
$R where <Symbol>         # declaration site
$R uses <Symbol>          # files referencing it
$R shared <Symbol>        # declaration + all dependents (before editing shared code)
$R file <file>            # outline: symbols, imports, importers, edges
$R routes [Screen]        # navigation edges
$R state [member]         # AppState consumers
$R feature <term>         # files a feature change likely touches
```

The graph is navigation, not truth — always read the real source before editing. If output looks stale,
run `$R build`. Blind spots: callbacks that navigate indirectly, role-dependent widget trees,
`showDialog`/`showModalBottomSheet` bodies, and capitalised function calls read as constructions.

## Local environment quirks

- **A native Windows PostgreSQL owns `localhost:5432`.** The Docker database is therefore also published
  on **5433** — use that from the host (`psql -h 127.0.0.1 -p 5433`, backend tests, Alembic). Port 5432
  from the host reaches the wrong database and fails with a misleading auth error.
- The Docker database image is `postgis/postgis:16-3.4-alpine`. One server, a database per service:
  `cropsify_db` (backend), `cropsify_agro` (role `agro_kb`), `cropsify_assistant` (role `assistant_kb`),
  made by `postgres/init/10-service-databases.sh` (idempotent; run it by hand on an old volume).
- Backend tests are integration tests against a **real PostGIS database** and default to `127.0.0.1:5433`;
  override with `TEST_DB_HOST` / `TEST_DB_PORT` / `TEST_DB_NAME` / `TEST_DB_USER` / `TEST_DB_PASSWORD`.
- The backend container runs `migrate → seed-admin → server` on start, so `docker compose up` applies migrations.
- **On this laptop the assistant container runs on the GTX 1650** (docs/GPU-SETUP.md 2d). Start the stack with
  `docker compose -f docker-compose.yml -f docker-compose.gpu.yml -f docker-compose.gpu-local.yml up -d`;
  a plain `docker compose up` recreates the assistant as the CPU image without the reranker. Its models are
  mounted from `B:\finalapp\` and the build installs from `B:\finalapp\linux-wheels` (served on 8765 while
  building). The no-Docker route (2c, scheduled task "Cropsify GPU assistant") is disabled; never run both:
  two model copies overflow the 4 GB card. Keep the laptop plugged in: on battery the GPU sits at 300 MHz.
- Commits: no Claude attribution, and stage only the files for the change at hand — the working tree
  carries unrelated pre-existing edits.
