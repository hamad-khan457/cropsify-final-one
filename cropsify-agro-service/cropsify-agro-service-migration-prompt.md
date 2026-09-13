# Task: migrate cropsify-agro-service from JSON files to PostgreSQL with an admin write path

## Context

This folder contains `cropsify-agro-service`, a read-only FastAPI microservice. It is stage 1 of the
Cropsify crop planner: given a farm parcel, it returns a ranked shortlist of feasible crops with the
reasoning attached. A Node.js/Express gateway calls it over HTTP; a Flutter app sits behind that.

Read `README.md` first — it documents the architecture, the data provenance and the scoring rules.

Right now all six datasets are JSON files in `data/`, loaded into memory at startup by
`app/data_loader.py` and cached with `@lru_cache`. Two scripts in `scripts/` generate the derived
files. There are 45 passing tests in `tests/test_api.py`.

## Goal

Move the data into PostgreSQL so that a React admin panel can create, edit and version these records
— crop definitions, crop calendars (sowing/growth/harvest timelines), zone-crop assignments and
district-zone assignments — while the service keeps serving reads exactly as it does today.

This is required by the project SRS: Module 10 FE-4 specifies admin CRUD over the crop, pest,
fertilizer and seed databases with version history so previous versions can be restored. NFR-S5
requires a tamper-proof audit log of admin actions.

## Hard rules — do not break these

1. **The `/api/v1/filter` request and response shapes must not change.** Flutter and Node parse them.
   Adding optional fields is fine; renaming or removing anything is not.
2. **All 45 existing tests must keep passing, unmodified.** Do not edit `tests/test_api.py` to make
   them pass. If a test fails, the implementation is wrong, not the test.
3. **Crop IDs and zone IDs are permanent identifiers.** `wheat`, `rice_basmati`, `AEZ-IV`, `PB-XIII`
   and the rest must never be renamed. They will be referenced by saved plans in other tables.
4. **Do not modify these files at all:** `app/models.py`, `app/routers/zones.py`,
   `app/routers/crops.py`, `app/routers/calendar.py`, `app/routers/filter.py`,
   `app/services/zones.py`, `app/services/calendar.py`, `app/services/filters.py`,
   `app/services/soil.py`. If you think one needs to change, stop and explain why instead.
5. **After the first seed, PostgreSQL is the source of truth, not the JSON.** The seed script must
   refuse to run if the tables already contain rows, or it will silently wipe admin edits on the next
   deployment.

## Schema

Create these tables. Use Alembic for migrations.

**`crops`** — one row per crop. Scalar columns for `id` (PK, text), `name_en`, `name_ur`,
`scientific_name`, `category`, `season`, `perennial`, `depletion_fraction_p`,
`yield_response_factor_ky`, `salinity_threshold_ec_ds_m`, `notes`. Use `JSONB` for the nested
objects: `stage_days`, `kc`, `rooting_depth_m`, `water_requirement_mm`, `temperature_c`, `soil_ph`.
Use a text array for `soil_texture_preferred` and `sources`.

**`national_zones`** and **`punjab_zones`** — scalar columns plus `JSONB` for `annual_rainfall_mm`,
`temperature_c`, `soil_texture`, `electrical_conductivity_ds_m`. `punjab_zones.parent_national_zone`
is a foreign key to `national_zones.id`.

**`districts`** — `name` (PK), `province`, `lat`, `lon`.

**`zone_districts`** — `zone_id`, `zone_layer` ('national' | 'punjab'), `district_name` FK. This
replaces the `districts` arrays inside the zone JSON files.

**`zone_crops`** — `zone_id`, `zone_layer`, `crop_id` FK, `is_dominant` boolean. This replaces both
the `suitable_crops` and `dominant_crops` arrays. A row with `is_dominant = true` is also suitable.

**`crop_calendar`** — this is the timeline table the admin will edit most, so **flatten the nested
window objects into columns** so a form can bind to them directly:

```
id                       serial PK
crop_id                  text FK -> crops.id
province                 text
season                   text
variant                  text null
sowing_start_month       int    sowing_start_fortnight   int
sowing_end_month         int    sowing_end_fortnight     int
growth_start_month       int    growth_end_month         int
harvest_start_month      int    harvest_start_fortnight  int
harvest_end_month        int    harvest_end_fortnight    int
sowing_label             text   harvest_label            text
source                   text   confidence               text
valid_from               date   valid_to                 date null
```

The API must still return the nested shape (`sowing.start.month` etc.) — reassemble it in the loader.

**`kb_audit`** — `id`, `admin_user_id`, `action` ('create'|'update'|'delete'|'restore'),
`table_name`, `record_id`, `before` JSONB, `after` JSONB, `at` timestamptz default now().

**Do NOT create a `zone_crop_suitability` table.** Those 185 rows are derived from crops + zones. If
an admin edits a crop's water requirement, every precomputed score referencing it goes stale. Compute
the scores at request time instead — for this data volume it is microseconds.

### Constraints to add

The invariants are currently enforced by the startup validator and the test suite. Once an admin can
type values into a form, that safety net arrives too late — they save a bad row and *then* the
service breaks. Move them into the database:

- Foreign keys on `zone_crops.crop_id`, `crop_calendar.crop_id`, `zone_districts.district_name`,
  `punjab_zones.parent_national_zone`
- CHECK: all month columns between 1 and 12; all fortnight columns in (1, 2)
- CHECK: `soil_ph` min and max between 0 and 14
- CHECK on `crops`: the four `stage_days` typical values must sum to
  `total_growing_period_days.typical`, and `min <= typical <= max` for every stage

Read the assertions in `tests/test_api.py` — they already encode these rules. Port them, do not
invent new ones.

## Files to create

| Path | Purpose |
|---|---|
| `app/db.py` | SQLAlchemy engine and session factory |
| `app/tables.py` | Table definitions |
| `app/models_write.py` | Write schemas: `CropUpsert`, `CalendarEntryUpsert`, `ZoneCropUpsert`, `DistrictUpsert`. These carry the field validation, mirroring the CHECK constraints |
| `app/routers/admin.py` | Admin write endpoints plus `POST /admin/reload` |
| `app/services/suitability.py` | The scoring logic, moved out of `scripts/build_suitability.py` and called at request time |
| `scripts/seed_from_json.py` | One-time load from `data/*.json`; refuses to run if any table has rows |
| `alembic/` | Migrations |

## Files to rewrite

**`app/data_loader.py`** — the main change. `get_store()` queries PostgreSQL instead of reading
files. **Keep the `Store` dataclass shape and all its lookup methods exactly as they are** — that is
what keeps every downstream file untouched. Replace `@lru_cache` with a TTL cache (default 600
seconds, configurable) plus an explicit `reload_store()` that the admin reload endpoint calls.

`suitability_for_zone()` should now call `app/services/suitability.py` rather than returning
pre-computed rows.

**`app/config.py`** — add `DATABASE_URL`, `CACHE_TTL_SECONDS`, `ADMIN_SERVICE_TOKEN`. Remove
`CROPSIFY_DATA_DIR`. Change the `CORS_ORIGINS` default from `*` to empty — this service should only
ever be called by the Node gateway on a private network, and server-to-server calls do not need CORS.

## Admin endpoints

All under `/api/v1/admin`, all requiring a `X-Service-Token` header matching `ADMIN_SERVICE_TOKEN`.
Return 401 without it. The Node gateway authenticates the admin user and enforces the role before
calling; this service only verifies the service token and records the `admin_user_id` passed in the
request body.

```
POST   /admin/crops                 PUT /admin/crops/{crop_id}          DELETE /admin/crops/{crop_id}
POST   /admin/calendar              PUT /admin/calendar/{id}            DELETE /admin/calendar/{id}
PUT    /admin/zones/{zone_id}/crops                  (replace the zone's crop list)
PUT    /admin/districts/{name}                       (reassign a district's zones)
GET    /admin/history/{table}/{record_id}            (list past versions)
POST   /admin/history/{table}/{record_id}/restore    (restore a past version)
POST   /admin/reload                                 (bust the cache)
```

Every write must, in one transaction: apply the change, write a `kb_audit` row capturing before and
after, and close off the previous version by setting its `valid_to`.

## Version history

Two distinct requirements — implement both:

1. **Restore a previous version.** `valid_from` / `valid_to` on versioned records, plus the audit
   table holding the full before/after payloads.
2. **Old plans must not change retroactively.** When a farmer accepts a plan, the calling service
   stores the resolved output along with the data version that produced it. Support this by accepting
   an optional `as_of` date parameter on `/api/v1/filter` and the calendar endpoints — when supplied,
   query the record version that was current on that date. When omitted, use the current version.

Without this, an admin editing the wheat sowing window in March silently rewrites a plan that was
generated the previous November.

## Order of work

1. Write the schema and the Alembic migration.
2. Write `scripts/seed_from_json.py` and run it once against a local database.
3. **Rewrite `app/data_loader.py` to read from PostgreSQL. Then run the existing 45 tests,
   unmodified. Stop here and report the result.** If they all pass, the refactor is proven correct
   and everything after it is purely additive. Do not write a single admin endpoint before this
   checkpoint is green — otherwise a later bug is impossible to attribute between the database swap
   and the new write path.
4. Move the suitability scoring into `app/services/suitability.py` and compute on the fly. Run the
   tests again.
5. Add the admin write endpoints, the audit log and the write-time validation.
6. Add the TTL cache and `POST /admin/reload`.
7. Add version history, restore, and the `as_of` parameter.

## Also do

- Add a `docker-compose.yml` with the service plus a Postgres container, so the whole thing runs with
  one command.
- Update `Dockerfile` — the service now needs a database connection at startup. Make the healthcheck
  fail if the database is unreachable.
- Add tests for the write path: authentication, validation rejection, audit rows being written,
  cache invalidation after a write, and `as_of` returning the older version.
- Update `README.md` to describe the new architecture, the admin endpoints, and the environment
  variables.

## Acceptance criteria

- All 45 original tests pass without modification.
- `GET /api/v1/health` reports the same row counts as before the migration.
- `POST /api/v1/filter` with `{"district": "Okara", "season": "rabi", "sowing_month": 11}` returns
  wheat as `primary` at score 1.0, exactly as it does today.
- An admin can change wheat's sowing window through the API, and `/api/v1/filter` reflects it after
  `/admin/reload` without a restart.
- Calling `/api/v1/filter` with an `as_of` date before that edit returns the old window.
- Re-running the seed script against a populated database refuses and exits non-zero.
- Every admin write has a corresponding `kb_audit` row.

## Do not do

- Do not add authentication beyond the service token. The Node gateway owns user auth and RBAC.
- Do not change the scoring weights or the soil coarseness logic. Port them as they are.
- Do not delete the JSON files in `data/` — they stay as the seed and as reviewable history.
- Do not add an ORM relationship layer or a repository abstraction. Plain SQLAlchemy Core queries in
  the loader are enough for six tables.
