# Architecture

## Shape

A Node API acting as the **API gateway**, three Python **AI microservices** (agro, satellite, assistant),
**a database per service** on one PostgreSQL server, and on-device ML. Clients never reach anything but
the Node API. This is the SRS's AI Microservices Layer (SI-5): the backend calls each service over
internal REST.

```mermaid
flowchart LR
    phone["Flutter app<br/>landowner · manager · worker"]
    web["React admin panel"]
    api["Node API (gateway) — Express 4<br/>:5000 /api/v1"]
    agro["Agro service — FastAPI<br/>:8000 internal only"]
    satellite["Satellite service — FastAPI<br/>:8001 loopback only, no DB"]
    assistant["Assistant service — FastAPI<br/>:8002 internal only"]
    llm["Language model<br/>OpenRouter, or Ollama (optional)"]
    dbmain[("cropsify_db<br/>Node API")]
    dbagro[("cropsify_agro<br/>role agro_kb")]
    dbassist[("cropsify_assistant<br/>role assistant_kb")]
    tflite["TFLite disease model<br/>on the phone"]

    phone -- "REST + JWT" --> api
    web   -- "REST + JWT" --> api
    api   -- "X-Service-Token + X-Request-ID<br/>circuit breaker" --> agro
    api   -- "X-Service-Token + X-Request-ID<br/>circuit breaker" --> satellite
    api   -- "X-Service-Token + X-Request-ID<br/>circuit breaker, SSE" --> assistant
    assistant --> llm
    api   --> dbmain
    agro  --> dbagro
    assistant --> dbassist
    phone -.- tflite
```

All three databases live on the one PostgreSQL 16 + PostGIS server (the `cropsify_db` container).

### Why this split

- **One public door.** The Node API owns identity, roles and rate limiting. Nothing else is reachable
  from a client, so authorisation is decided in exactly one place (`auth.middleware` + `role.middleware`).
- **One job per service.** Each Python service is its own container with its own dependencies, tests,
  Dockerfile and CI workflow, and can be rebuilt and redeployed alone:

  | Service | Job | Owns |
  |---|---|---|
  | `cropsify-agro-service` | crop recommendation: zones, suitability, yield model, economics, ranking | database `cropsify_agro` |
  | `ml/satellite-service` | Sentinel-2, NDVI/NDMI, DBSCAN stress zones (strategy steps 3–6) | nothing: stateless |
  | `ml/assistant-service` | the assistant's NLP and RAG: intent and language classifier, hybrid knowledge-base search, the grounded answer through the language model, the rules on it | database `cropsify_assistant`, the language-model connection |

- **The agro service** is a different discipline from the API (Python, SQLAlchemy, numeric models, its own
  Alembic migrations). It has no host port. It trusts only `X-Service-Token`, and the caller's identity is
  always taken from the JWT the Node API verified, never from the request body (see `agro-admin.routes.js`).
- **The satellite ML** is **stateless and database-free**: the Node API sends what an analysis needs and
  stores what comes back. It is published on loopback only (`127.0.0.1:8001`) for host-run tests, never
  the LAN. It runs strategy steps 3–6 as `POST /api/v1/analyse`; Node keeps steps 1–2 (the boundary needs
  PostGIS) and step 7 (task, Risk Log, notification). See
  [ml/satellite-service/README.md](../ml/satellite-service/README.md) and [SATELLITE-SETUP.md](SATELLITE-SETUP.md).
- **The assistant service** holds everything that is NLP or language model: the classifier, the knowledge
  base and its embedding model (torch lives only here), the prompts, the call to the model and the rules
  enforced on what it answers (doses only from Pakistani passages, citations, the spraying safety line,
  the check that a figures answer copied every number). Knowledge answers stream back as server-sent
  events. The Node API keeps what needs the user's records: conversations, limits, routing, canned
  replies, the guided diagnosis, and reading the farm figures it sends for phrasing. Only the assistant
  service talks to the language model, so only it holds the OpenRouter key. See
  [ASSISTANT-ARCHITECTURE.md](ASSISTANT-ARCHITECTURE.md) and
  [ml/assistant-service/README.md](../ml/assistant-service/README.md).
- **A database per service, on one server.** `cropsify_db` is the Node API's; `cropsify_agro` belongs to
  the `agro_kb` role and `cropsify_assistant` to `assistant_kb`. Each service logs in with its own role,
  which can connect only to its own database (`CONNECT` is revoked from `PUBLIC`), so no service reads
  another's tables and data crosses only through the APIs. Created by
  `postgres/init/10-service-databases.sh` on a new volume; on an existing one the same script
  (idempotent) creates what is missing and copies the agro schema across once. One server rather than
  three is a cost decision for a student deployment: the services are already separated at the database
  level, so moving one to its own server is a connection-string change.
- **Fault isolation.** Every client in the Node API (`agro.client`, `satellite.client`,
  `assistant.client`) goes through a circuit breaker (`utils/circuitBreaker.js`): after 5 consecutive
  failures (unreachable, timeout, 5xx) calls fail at once with a 503 for 30 s, then one trial call decides
  whether it closes. A 4xx, or an error the service answered on purpose (a language model not
  configured), is not a failure. The callers' fallbacks still apply: the assistant answers a message as a
  knowledge question when the classifier is unavailable.
- **Observability.** Every request gets an `X-Request-ID` (`middleware/requestId.middleware.js`, kept in
  `AsyncLocalStorage`): accepted from the caller if well formed, otherwise made. It is returned on the
  response, printed on the access and error logs, and sent on every service call; each FastAPI service
  logs it on every line (`app/request_id.py`), and the assistant forwards it to the language model. One
  request can be followed through every container's logs with `docker compose logs | grep <id>`.
- **Inference on the phone.** Images never leave the device; the backend's `scan` module only records
  what the phone computed. This removes an upload path, a GPU dependency and a privacy question at once.
  It also removes the failure the SRS cares most about: a 2 MB leaf photo on rural 3G is the one request
  that would not complete, and diagnosis is the feature most likely to be wanted standing in a field.
  The cost is a 21 MB model inside the APK and an accuracy ceiling set at build time — accepted, because
  a diagnosis that arrives is worth more than a slightly better one that times out. The server still
  records the result, so history, parcel records and admin counts are unaffected by where the maths ran.
  A client could lie about a scan the same way it could lie about anything it computes; a scan claims no
  money and no wage, so the check on it is only that the parcel is one the caller can reach.

## Request paths

**Ordinary client call**
`Flutter screen → AppState → Repository → ApiService (JWT attach + refresh) → Express route → validator
→ controller → service → repository → pg`

**Crop recommendation** (the one cross-service path)
`POST /api/v1/recommendations → recommendation.service builds the request from the **database row**
(never client input) → agro.client with AGRO_RECOMMEND_TOKEN → agro POST /recommend
→ zones → suitability filter → yield model → economics → ranking → result stored verbatim in
crop_recommendations.result`

The result is a snapshot on purpose: retraining a model or editing a market price must not change a plan
a landowner already accepted.

**Admin knowledge-base call**
`web → /api/v1/admin/agro/... → authenticate + authorize('admin') → agro.client with AGRO_ADMIN_TOKEN
→ agro /admin/... → writes with versioning + kb_audit`

Two distinct service tokens, deliberately: a leaked recommend token cannot write the knowledge base.

## Layering

### Backend (`backend/src/modules/<feature>/`)

```
<feature>.routes.js       mount path, middleware order, validator wiring
<feature>.validators.js   express-validator chains — shape only
<feature>.controller.js   req/res, calls one service function, next(err)
<feature>.service.js      business rules, ownership checks, cross-module calls
<feature>.repository.js   the only place SQL is written
```

Cross-cutting: `middleware/` (auth, role, validate, error, rateLimiter, requestId), `utils/` (response
envelope, jwt, hash, otp, email, the agro/satellite/assistant clients, circuitBreaker, requestContext),
`config/` (pool, migrate runner).

A module may call another module's **service**, never its repository. `recommendation.service` reads
parcels through `parcel.repository` — acceptable because it is a read of the owning module's own shape;
prefer the service when a rule applies.

### Flutter (`cropsify/lib/`)

```
data/api/          ApiService (envelope parsing, token refresh), ApiConfig, AppException, TokenStorage
data/models/       fromJson — snake_case in, typed out; DECIMAL arrives as String from pg
data/repositories/ one per backend module
state/app_state.dart   single ChangeNotifier, provided at the root
screens/, widgets/, theme.dart
```

`AppState` is currently half-migrated: `auth` and `parcels` go through repositories; tasks, expenses,
workers, attendance, payments, threads and notifications still return `SampleData`. **A screen rendering
data is not evidence that the feature exists** — check `AppState` for the field's source first.

### Agro service (`cropsify-agro-service/app/`)

```
routers/   FastAPI routers — recommend, filter, crops, zones, calendar, admin, admin_training
services/  zones · suitability · soil · yield_model · economics · rotation · calendar · recommend
tables.py  SQLAlchemy Core table definitions (no ORM)
models*.py Pydantic request/response models
alembic/   migrations for agro_kb (database cropsify_agro)
```

### Assistant service (`ml/assistant-service/app/`)

```
routers/   nlp (classify) · kb (search, documents, passage) · answer (knowledge SSE, figures) · agent (step) · health
services/  nlp · kb_search · kb_embed · kb_crops · prompts · llm · answer · agent
tables.py  kb_documents, kb_chunks, kb_loads (SQLAlchemy Core)
alembic/   migrations for assistant_kb (database cropsify_assistant)
```

### AI farm agent (backend `modules/agents/agents.*.js` + assistant `/agent/step`)

```
trigger hooks (weather, satellite, overdue, budget jobs; daily review; Run now; simulate)
   └─▶ agents.queue  ── agent_runs (one per parcel/trigger/day) ──▶ job process_agent_runs (1/min)
         agents.llm: ≤ 4 rounds ──▶ assistant POST /agent/step (stateless: one model call with tools,
                                    schema repair, number check on write calls)
            read tool  ─▶ agents.tools ─▶ agents.repository / other modules' services
            write tool ─▶ agents.policy.decide (code) ─▶ agents.actions: done │ awaiting_approval │ refused │ shadow
```

The model only proposes; the backend decides in code and carries out through `task.service` and
`notifications`. The service sees references (p1, t1, u1), never an id, name or phone. Every round and
tool call is in `agent_steps`. Details: [AGENT-IMPLEMENTATION.md](AGENT-IMPLEMENTATION.md).

## Offline

```
screen → AppState ──(no signal)──▶ Outbox (documents/offline/<userId>/outbox.json + copied photos)
                                     │  SyncService: every 30 s, on app resume, on reconnection
                                     ▼
                         repository → ApiService (Idempotency-Key = item id) → API
ApiService.authGet ── success ──▶ OfflineCache (one JSON file per URL)  ◀── network failure: served instead
```

Connectivity is learned from the requests themselves (`ApiService.onReachability`), not a plugin. The
server stays the authority: queued attendance keeps the phone's time only within 48 h and is marked
`recorded_offline` for the manager; a retried request is answered from `idempotency_keys`, never re-run.

## Data ownership

| Database · schema | Owner (role) | Holds |
|---|---|---|
| `cropsify_db` · `public` | Node API | users, otps, refresh_tokens, password_resets, pending_registrations, notification_preferences, parcels (+ PostGIS `boundary`), crop_history, scans, crop_recommendations, assistant_sessions, assistant_messages, and every other module's tables |
| `cropsify_agro` · `agro_kb` | agro service (`agro_kb`) | crops, crops_history, national_zones, punjab_zones, districts, zone_districts, zone_crops, crop_calendar, yield_observations, market_prices, mandi_prices, yield_models, rotation_rules, kb_audit, dataset_meta |
| `cropsify_assistant` · `assistant_kb` | assistant service (`assistant_kb`) | kb_documents, kb_chunks (with embeddings), kb_loads |

A volume from before the split still has the old `agro_kb` schema inside `cropsify_db`, which nothing
reads any more; drop it by hand once the agro service is checked against `cropsify_agro` (the command is
in the script's header).

Full column detail: [DATA-MODEL.md](DATA-MODEL.md).

## Key decisions and their reasons

**Parcel geometry is authoritative, `coordinates` JSONB is the wire format.**
`parcels.boundary geometry(Polygon,4326)` is what the server validates (`ST_IsValid`) and measures
(`ST_Area(::geography)`). `coordinates` stays as `[{lat,lng}]` because the app already reads it. Both are
written in one transaction by `parcel.geometry.js` + `parcel.repository`, so the stored area always
belongs to the stored shape. Client-sent `areaAcres` is accepted for old builds and ignored — it feeds
the recommender's cost, revenue and profit, so it cannot be client-controlled.

**Migrations replay in full on every start.** `config/migrate.js` reads `migrations/*.sql` in filename
order and runs each through `pool.query`. There is no tracking table, so **every migration must be
idempotent** — `IF NOT EXISTS`, guarded `DO` blocks, backfills that filter on `WHERE col IS NULL`, and
no unconditional `INSERT`. Migration 010 is the reference for a non-trivial one: per-row sub-transactions
so a bad row cannot abort the run, and `RAISE NOTICE` counts instead of a crash.

**No ORM anywhere.** Raw SQL in Node repositories, SQLAlchemy Core (not ORM) in the agro service.
Queries stay readable and reviewable, and PostGIS expressions are written directly.

**Single `AppState` ChangeNotifier.** One provider, imperative `MaterialPageRoute` navigation, no named
routes. Adequate at this size; the cost is that `AppState` is a shared edit surface — run
`repograph.py shared AppState` before changing it.

## Deliberate divergences from the SRS

Flag these in any report; they are decisions, not omissions.

| SRS says | Built | Why |
|---|---|---|
| Firebase Auth + Firebase Realtime DB + FCM (OE-7, SI-6) | Own JWT access/refresh + bcrypt; PostgreSQL; **FCM for push only** (`notifications/push.provider.js`, `device_tokens`, app `data/push/push_service.dart`) | Role logic and lockout rules belong next to the user table, not split across a second identity provider. FCM is used purely as the delivery pipe behind `notify()`; it knows nothing about accounts. Off until configured — see [PUSH-SETUP.md](PUSH-SETUP.md). |
| Firebase Storage for photos (SI-6) | Not yet built | Deferred with the task/expense modules that need it |
| PASSCO API for live prices (FR2.10) | AMIS.pk import into `mandi_prices` → median per crop in `market_prices` (Punjab) | No public PASSCO API exists. AMIS has no API either: its pages are parsed, and a page that is not the expected grid in Rs/100 kg is refused rather than stored. Plain HTTP (its TLS fails). Other provinces and three crops stay admin-managed. |
| MVC (1.11) | Layered modules, not MVC | Matches the actual shape; recorded here so the two words are not read as a contradiction |
| Google Earth Engine for Sentinel-2 (SI-4, OE-10) | Earth Engine when `GEE_PROJECT` + a service-account key are set; otherwise **Element 84 Earth Search** — the public STAC catalogue over the Sentinel-2 L2A COGs on AWS | Earth Engine needs a registered Google Cloud project; Earth Search needs nothing, so monitoring runs on real imagery from a fresh checkout. Same bands, cloud mask and per-pixel maths either way. The satellite service makes the choice; `SATELLITE_PROVIDER=gee\|earth-search\|off` pins it ([SATELLITE-SETUP.md](SATELLITE-SETUP.md)). Earth Search downloads tiles itself (~80 s a pass on a slow link), so it runs 5 parcels per wake-up with a 14-day first look-back |
| Weather API (unnamed provider, ER28) | **Open-Meteo**, no key (`WEATHER_API_BASE` overrides) | Free for non-commercial use and needs no account, so weather works from a fresh checkout; daily figures come in Pakistan time |
| Map search (FR2.4 registration) | **Photon** (OpenStreetMap) behind `GET /api/v1/places`, no key (`PLACES_API_BASE` overrides) | Built for search-as-you-type, which Nominatim's usage policy forbids; proxied so the app keeps one HTTP path (`ApiService`) and the answers are cached server-side |
| Not in the SRS: billing | Free / Pro plans, paid through **Safepay's hosted checkout** (`billing/safepay.provider.js`), one prepaid 30-day period at a time | Added for the presentation. Safepay is a Pakistani gateway with a self-serve sandbox (Stripe does not onboard Pakistani businesses; JazzCash's sandbox sign-up was broken). The app only opens the checkout link; the card is typed on Safepay's page and never reaches Cropsify. The server makes the order and the amount, and only Safepay's own report on the tracker (`TRACKER_ENDED` for that amount) — asked by the server from the return page, the app's refresh, a signed webhook or the hourly job — makes anyone Pro. Nothing renews by itself; the `billing_renewals` job reminds before expiry. No new dependency (Node `fetch`/`crypto`, `url_launcher` already in the app). See [BILLING-SETUP.md](BILLING-SETUP.md) |
| U-Net autoencoder confirms anomaly clusters (ER10) | Two statistical checks: the zone is ≥ 0.15 NDVI below the rest of the parcel, or ≥ 20% lower than on the previous pass | There is no labelled Pakistani anomaly dataset to train one on. The stored `confirmation` says which check fired, so the rule is auditable |

## Environment

`docker-compose.yml`: `postgres` (postgis/postgis:16-3.4-alpine, host 5432 **and 5433**), `backend`
(:5000, runs migrate → seed-admin → server), `agro-service` (internal only), `satellite-service`
(loopback 8001), `assistant-service` (internal only; migrates and loads its knowledge base on start),
`web` (:3000 nginx), and, only with `docker compose --profile llm up`, `ollama` (a self-hosted language
model for `LLM_PROVIDER=ollama`). The backend starts once every service reports healthy.

CI: one GitHub Actions workflow per component in `.github/workflows/`, each run only when its own folder
changes (path filters). It runs that component's tests (with a PostGIS container where it needs one) and
builds its Docker image. Nothing is pushed or deployed.

A native Windows PostgreSQL owns IPv4 `localhost:5432` on the main dev machine, so host-side tools must
use **5433** to reach the container. This is why the second port exists.
