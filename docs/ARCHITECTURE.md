# Architecture

## Shape

A modular monolith (Node API) with one extracted microservice (agro), one shared PostgreSQL instance
split by schema, and on-device ML. Clients never reach anything but the Node API.

```mermaid
flowchart LR
    phone["Flutter app<br/>landowner · manager · worker"]
    web["React admin panel"]
    api["Node API — Express 4<br/>:5000 /api/v1"]
    agro["Agro service — FastAPI<br/>:8000 internal only"]
    db[("PostgreSQL 16 + PostGIS<br/>cropsify_db")]
    tflite["TFLite disease model<br/>on the phone"]

    phone -- "REST + JWT" --> api
    web   -- "REST + JWT" --> api
    api   -- "X-Service-Token" --> agro
    api   -- "schema: public" --> db
    agro  -- "schema: agro_kb" --> db
    phone -.- tflite
```

### Why this split

- **One public door.** The Node API owns identity, roles and rate limiting. Nothing else is reachable
  from a client, so authorisation is decided in exactly one place (`auth.middleware` + `role.middleware`).
- **The agro service is extracted because it is a different discipline** — Python, SQLAlchemy, numeric
  models, its own Alembic migrations and test suite — not because of load. It has no host port in
  `docker-compose.yml`. It trusts only `X-Service-Token`, and the caller's identity is always taken from
  the JWT the Node API verified, never from the request body (see `agro-admin.routes.js`).
- **Two schemas, one database.** `public` is the Node API's; `agro_kb` belongs to the `agro_kb` role,
  created by `postgres/init/10-agro-kb.sql` on first volume creation. Neither writes the other's tables.
  This keeps transactional integrity available if the two ever need to be joined, without coupling the
  codebases.
- **Inference on the phone.** Images never leave the device; the backend's `scan` module only records
  what the phone computed. This removes an upload path, a GPU dependency and a privacy question at once.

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

Cross-cutting: `middleware/` (auth, role, validate, error, rateLimiter), `utils/` (response envelope,
jwt, hash, otp, email, agro client), `config/` (pool, migrate runner).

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
alembic/   migrations for agro_kb
```

## Data ownership

| Schema | Owner | Holds |
|---|---|---|
| `public` | Node API | users, otps, refresh_tokens, password_resets, pending_registrations, notification_preferences, parcels (+ PostGIS `boundary`), crop_history, scans, crop_recommendations |
| `agro_kb` | agro service | crops, crops_history, national_zones, punjab_zones, districts, zone_districts, zone_crops, crop_calendar, yield_observations, market_prices, yield_models, rotation_rules, kb_audit, dataset_meta |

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
| Firebase Auth + Firebase Realtime DB + FCM (OE-7, SI-6) | Own JWT access/refresh + bcrypt; PostgreSQL; no push layer yet | Role logic and lockout rules belong next to the user table, not split across a second identity provider. Push delivery is still an open slot — FCM can be added behind the notification module without changing auth. |
| Firebase Storage for photos (SI-6) | Not yet built | Deferred with the task/expense modules that need it |
| PASSCO API for live prices (FR2.10) | `market_prices` table, admin-managed | No public PASSCO API exists; the table and the admin UI are the mechanism, a fetcher can fill it later. **Current figures are placeholders.** |
| MVC (1.11) | Layered modules, not MVC | Matches the actual shape; recorded here so the two words are not read as a contradiction |

## Environment

`docker-compose.yml`: `postgres` (postgis/postgis:16-3.4-alpine, host 5432 **and 5433**), `backend`
(:5000, runs migrate → seed-admin → server), `agro-service` (internal only, healthchecked),
`web` (:3000 nginx).

A native Windows PostgreSQL owns IPv4 `localhost:5432` on the main dev machine, so host-side tools must
use **5433** to reach the container. This is why the second port exists.
