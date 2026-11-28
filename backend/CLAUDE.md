# backend/ — Node API

Express 4 + PostgreSQL via `pg`. The only public entry point for every client.
Root rules: [../CLAUDE.md](../CLAUDE.md). Endpoints: [../docs/API.md](../docs/API.md).
Schema: [../docs/DATA-MODEL.md](../docs/DATA-MODEL.md).

## Commands

```bash
npm run dev       # nodemon
npm test          # jest + supertest, integration against a real PostGIS DB
npm run migrate   # replays every migration in filename order
npm run satellite:run -- <parcelId|all> [--save]   # satellite steps 1–7 on real imagery, printed
```

Tests default to `127.0.0.1:5433` (the container's second host port — a native Windows PostgreSQL owns
5432). Override with `TEST_DB_HOST` / `TEST_DB_PORT` / `TEST_DB_NAME` / `TEST_DB_USER` / `TEST_DB_PASSWORD`.
They create and cascade-delete their own user, but they **write to the dev database** — expect that.

## Module anatomy

```
src/modules/<feature>/
  <feature>.routes.js       mount path, middleware order      — no logic
  <feature>.validators.js   express-validator chains          — no DB access
  <feature>.controller.js   req/res, one service call, next(err) — no rules
  <feature>.service.js      rules, ownership, cross-module    — no SQL
  <feature>.repository.js   SQL, pool, transactions           — no req/res
```

Mount in `src/app.js`. A module may call another module's **service**, never its repository.

## Non-negotiables

- **Envelope.** `success(res, data, message, code)` / thrown errors → `error.middleware`. Field errors are
  `err.errors = [{ field, message }]`; machine-readable context is `err.details`. The Flutter client reads
  that exact shape.
- **Explicit column lists.** No `SELECT *`, no `RETURNING *`. This is how `parcels.boundary` would reach
  a client as unreadable WKB hex.
- **Scope every query by `req.user.sub`** and return **404, not 403**, for a row owned by someone else.
- **Server-derived values.** Area comes from `ST_Area`, timestamps from `NOW()`. Anything a client could
  inflate in its own favour is computed here, and a client-sent copy is accepted-and-ignored rather than
  rejected, so older app builds keep working.
- **Validate and store in the same transaction.** `parcel.repository` measures the polygon and inserts it
  inside one `transaction()` so the stored area always belongs to the stored shape.
- **Dynamic `UPDATE` columns come from a hardcoded allow-list map**, never from request keys. Note the
  camelCase↔snake_case trap: the old allow-list was snake_case while the client sends camelCase, so every
  PATCH silently dropped `soilType` and `phLevel`.
- **Migrations replay on every start** — no tracking table, so each must be idempotent. `010_postgis_parcels.sql`
  is the reference for a non-trivial one.

## Geometry (`src/modules/parcels/parcel.geometry.js`)

`buildBoundary(client, coordinates)` is the single gate for parcel shape. Takes a `pg` client so it runs
inside the caller's transaction. Validates ≥3 distinct points (≤1000), closes the ring, then lets PostGIS
decide: `ST_IsValid` + `ST_IsValidReason`, and `ST_Area(::geography)` for the acreage. Throws 422 with
`field: 'coordinates'`.

**`ST_MakePoint` takes `(longitude, latitude)`.** Swapping them puts every Pakistani parcel in the Indian
Ocean, and the resulting polygon is still perfectly valid — nothing will catch it but a test that asserts
the stored centroid is inside Pakistan's bounding box. There is one; keep it.

## Environment

Reads `backend/.env` (gitignored, may not exist locally — the Docker container gets its env from
`docker-compose.yml`). The container's start command is `migrate → seed-admin → server`, so
`docker compose up` applies migrations.

`email.utils.js` opens an SMTP connection at import time, which keeps Jest alive — hence `--forceExit`
in the test script.
