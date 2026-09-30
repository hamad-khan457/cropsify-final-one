# Conventions

House style. Match the surrounding code over anything written here; where they disagree, the code wins
and this file is wrong — fix it.

## All languages

- **Comments explain *why*, never *what*.** The code already says what it does. A comment earns its place
  by recording a decision, a constraint, or a bug it prevents. The best examples in this repo read like
  `// ST_MakePoint takes (x, y) = (longitude, latitude). Getting this the wrong way round puts every
  Pakistani parcel off the coast of Somalia.`
- **No commented-out code, no `TODO` without an owner and a reason.**
- **Names say the unit.** `area_acres`, `soil_ec_ds_m`, `yield_mds`, `OTP_EXPIRES_MINUTES`,
  `SQ_METRES_PER_ACRE`. A bare `area` or `duration` is a bug waiting to happen in a project mixing
  acres, hectares, maunds and kg.
- **Fail with a message the user can act on.** "Boundary lines cross each other. Please redraw the
  parcel." beats "invalid geometry". Internal detail goes to the log, not the response.
- **British/neutral spelling in prose**, following the existing comments.

## Backend (Node / Express)

**Layering** — `routes → validators → controller → service → repository`. Each layer does one thing:

| Layer | Does | Must not |
|---|---|---|
| routes | mount path, middleware order | contain logic |
| validators | `express-validator` chains, shape only | hit the database |
| controller | unwrap `req`, call **one** service function, `success(...)`, `next(err)` | contain business rules |
| service | rules, ownership checks, cross-module calls | write SQL |
| repository | SQL, the `pg` pool, transactions | know about `req`/`res` |

- **Errors are thrown, not returned.** `throw Object.assign(new Error('Parcel not found'), { statusCode: 404 })`.
  Attach `errors: [{ field, message }]` for field-level failures and `details` for machine-readable context.
  `error.middleware` turns them into the envelope.
- **Parameterised SQL only.** Never interpolate a value into a statement. Column names in a dynamic
  `UPDATE` come from a hardcoded allow-list map, never from request keys.
- **Explicit column lists in `SELECT` and `RETURNING`.** `SELECT *` leaks new columns to clients the day
  someone adds one — that is exactly how `boundary` would have reached the app as WKB hex.
- **One transaction per write that spans more than one statement**, via `config/database.transaction()`.
  If you validate and then store, both belong in the same transaction so the stored value matches what
  was validated.
- **`async/await` throughout**, no callbacks, no `.then` chains.
- 2-space indent, single quotes, semicolons, trailing commas in multiline literals.

**Testing** — `backend/tests/*.test.js`, Jest + Supertest, `npm test`. These are **integration tests
against a real PostGIS database** because the behaviour under test (geodesic area, `ST_IsValid`) cannot
be usefully faked. Create your own fixtures and delete them in `afterAll` — cascade from one test user.
Test the rule (`a client-sent areaAcres of 500 is ignored`), not the implementation.

## Flutter / Dart

**Layering** — `screen → AppState → repository → ApiService`. A screen never constructs an HTTP call.

- **`AppState` is a single `ChangeNotifier`** provided at the root, and a shared edit surface. Run
  `python tools/repo-index/repograph.py shared AppState` before changing it.
- **Models parse defensively.** `pg` returns `DECIMAL` as a **string**, so every numeric field goes
  through `_d()` / `double.tryParse`. Payload keys are snake_case; Dart fields are camelCase.
- **Repositories return models, never raw maps**, and throw `AppException` on failure.
- **Errors reach the user through `AppException`.** Prefer the specific field message —
  `e.errorFor('coordinates') ?? e.message` — over the first error in the list.
- Navigation is imperative `MaterialPageRoute`; there are **no named routes**. Keep it that way unless
  the whole app moves at once.
- **Urdu strings in worker screens are currently hardcoded.** There is no i18n layer yet; do not add a
  half-one for a single screen — either introduce it properly or stay consistent with what is there.
- `flutter analyze` must be clean before you call a change done. `flutter test test/<file>` when a test
  covers it.

## Agro service (Python / FastAPI)

- **SQLAlchemy Core, not the ORM.** Tables live in `app/tables.py`; queries are explicit `select()`.
- **Routers are thin**; the logic lives in `app/services/`. A router validates, calls a service, shapes
  the response.
- **Pydantic models define the contract** (`models.py`, `models_pipeline.py`, `models_write.py`). The
  Node API depends on these shapes — changing one is a breaking change to a consumer you can see.
- **Admin writes are versioned and audited**, never destructive: previous rows go to a `*_history` table
  and the action goes to `kb_audit` with the `admin_user_id` the gateway supplied.
- **Every recommendation carries its reasons.** `warnings` and per-crop reason lists are part of the
  contract — an unexplained ranking is not acceptable output for this product.
- Type hints throughout. `pytest -q` before calling a change done.

## Web (React / Vite)

- Function components with hooks. Axios through `src/api/axios.js` so the token interceptor applies.
- Auth state lives in `src/context/AuthContext.jsx`; routes are guarded by `ProtectedRoute`.
- Tailwind utility classes; shared primitives in `src/components/ui/`.
- **This is an admin surface** — every destructive action needs a confirmation and a reason note that
  reaches the audit log.

## SQL / migrations

- **Every migration must be idempotent** — they are replayed in full on every API start. See
  [DATA-MODEL.md](DATA-MODEL.md#migrations) and `010_postgis_parcels.sql` as the worked example.
- Wrap in `BEGIN`/`COMMIT`. A data backfill that can hit bad rows uses per-row sub-transactions with an
  `EXCEPTION` handler and reports counts with `RAISE NOTICE` rather than aborting.
- Comment the header of each migration with what it does **and why**.
- Never write a migration that mutates history tables or audit logs.

## Git

- Commit messages: a short imperative subject (`feat: PostGIS parcel boundary + server-side area`), then
  a body that explains the **problem** and the **decision**, not a list of files.
- **No Claude attribution** in commits, tags or PRs.
- **Stage only the files for the change at hand.** The working tree carries unrelated pre-existing edits;
  `git add -A` will sweep them in.
- Never commit `.env`, `backups/`, or anything with credentials.
