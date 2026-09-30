# Data model

One PostgreSQL 16 database, `cropsify_db`, split into two schemas owned by two roles.
Source of truth: `backend/migrations/*.sql` (schema `public`) and
`cropsify-agro-service/alembic/versions/*.py` (schema `agro_kb`). This file is the map, not the authority.

## `public` — owned by the Node API

### Identity

**`users`** — `id uuid pk`, `full_name`, `email unique`, `phone unique`, `cnic unique`,
`password_hash`, `role` ∈ `landowner|manager|worker|admin`, `is_verified`, `is_active`, `is_locked`,
`failed_attempts`, `locked_until`, timestamps. Indexed on email, phone, role.

**`pending_registrations`** — a signup that has not passed OTP yet. Keeps unverified rows out of `users`,
so `users.email` stays unique and meaningful.

**`otps`** — `user_id`, `otp_code`, `otp_type` ∈ `email_verification|phone_verification`, `is_used`,
`attempts`, `expires_at`. Attempt and resend ceilings come from env (`OTP_MAX_ATTEMPTS`,
`OTP_MAX_RESEND_ATTEMPTS`), added in migration 007.

**`refresh_tokens`** — `token_hash unique` (SHA-256, never the token), `device_info`, `ip_address`,
`is_revoked`, `expires_at`. Refresh tokens carry a `jti` so two sign-ins in the same second cannot
produce byte-identical JWTs and collide on the unique hash.

**`password_resets`** — reset links (migration 003); OTP-based reset shares the `otps` table.

**`notification_preferences`** — one row per user: `push_alerts`, `email_digest`, `sms_alerts`,
`quiet_hours_start/end`. **Stored but not yet consumed** — no delivery channel exists.

### Land

**`parcels`**

| Column | Notes |
|---|---|
| `id uuid pk`, `owner_id → users` | cascade delete |
| `name`, `location` | `location` is free text; the recommender splits it on commas to guess a district |
| **`area_acres decimal(10,3)`** | **Server-derived.** `ROUND(ST_Area(boundary::geography) / 4046.8564224, 3)`. Never written from a request |
| `soil_type`, `ph_level`, `soil_ec_ds_m`, `nitrogen`, `phosphorus`, `potassium`, `irrigation` | agronomic inputs; `soil_ec_ds_m` added in 009 |
| **`coordinates jsonb`** | `[{lat, lng}]` — the app's wire format, kept for the client |
| **`boundary geometry(Polygon,4326)`** | **Authoritative shape.** GIST-indexed (`idx_parcels_boundary`). Added and backfilled in 010 |
| `active_crop`, `ndvi_score decimal(4,3)` | `ndvi_score` is **written by nothing** — reserved for Module 3 |
| `is_active` | soft delete |

`coordinates` and `boundary` are written together in one transaction (`parcel.repository.create/update`)
so the stored area always belongs to the stored shape. See
[ARCHITECTURE.md](ARCHITECTURE.md#key-decisions-and-their-reasons).

**`crop_history`** — `parcel_id`, `crop_name`, `season` ∈ `rabi|kharif|zaid`, `year`, `yield_mds`, `notes`.
Feeds the recommender's rotation check as "previous crops".

### Activity

**`scans`** — one row per disease detection: `user_id`, `parcel_id`, `disease`, `raw_label`,
`confidence`, `status` ∈ `healthy|warning|danger`, `top5 jsonb`. The phone runs the model; this only
records the outcome.

**`crop_recommendations`** — `user_id`, `parcel_id`, `request jsonb`, `result jsonb`, `yield_model_id`,
`accepted_crop_id`, `accepted_at`.

> `result` is a **snapshot**, never recomputed. Retraining a yield model or editing a market price must
> not change a plan the landowner already saw. Do not add an endpoint that refreshes it in place.

### Operations (migrations 011–021)

**`notifications`** — one row per thing a user should be told about. Nothing writes it directly; every
module calls `notification.service.notify()`, which is also where the delivery rules live (channel
toggles, quiet hours, which types may ignore them). The in-app row is **always** written — preferences
govern *channels*, not whether the event is recorded.

**`attachments`** — task proof and expense receipts, one table for both. The file type is decided from
the leading bytes, and the stored path is generated (`kind/YYYY/MM/<uuid>.<ext>`) so nothing the client
sent contributes to it. `client_lat` / `client_lng` / `client_captured_at` are what the **device
claimed**; `created_at` is when the server received the bytes. They are kept apart because a phone's
clock and GPS are both settable by hand, so only `created_at` is evidence.

**`manager_profiles`, `parcel_managers`, `manager_invitations`, `manager_ratings`** —
`parcel_managers` is the authorisation table the whole landowner side reads through
`parcel.access.js`. Revocation is a soft close so past responsibility stays answerable. Invitation
tokens are stored **hashed**, never raw.

**`tasks`, `subtasks`, `task_attachments`, `task_events`, `task_templates`** — `task_events` is
**append-only** (FR5.10). There is no update or delete path to it and there must never be one: it is the
evidence that work was actually done.

**`expenses`, `budgets`, `vendors`** — note what is *not* here: no `spent` column on `budgets`.
Utilisation is summed from approved expenses on read. A stored running total drifts the first time an
approval is reversed, and a budget figure that disagrees with the expenses behind it is worse than none.
`submitted_at` is the server's clock (FR7.14).

**`workers`, `attendance`, `worker_ratings`** — `attendance.is_within_geofence` is **three-state**:
true inside, false outside, **null when the parcel has no boundary drawn**. "We checked and it failed"
and "we could not check" are different facts, and collapsing them into false would accuse a worker of
something the data does not show. No wage column anywhere — pay is computed from the day's status and
the worker's rate on request (FR1.42).

**`message_threads`, `messages`** — two-party, always scoped to a parcel. `UNIQUE (parcel_id,
landowner_id, manager_id)` makes opening a thread idempotent.

**`weather_observations`, `weather_forecasts`, `weather_alerts`** — polled every 30 minutes and cached
per parcel (ER28); the API never calls the provider on a client's request. Everything carries
`fetched_at` so a reading can be reported as stale rather than passed off as current. Alerts are
`ON CONFLICT DO NOTHING`, deliberately not `DO UPDATE` — re-raising would wipe an acknowledgement every
half hour and put the same undismissable card back in front of someone who already dealt with it.

**`seasonal_plans`, `plan_activities`** — generated from the recommendation's stored snapshot, not a
fresh agro call, so the plan matches the decision the landowner actually accepted. `original_date` never
changes; the gap between it and `scheduled_date` is what makes a weather reschedule visible as a change
(FR8.5).

**`risk_log`** — the ledger the agentic claim rests on (FR3.5). **Append-only for the detection**; only
the resolution fields are writable. No delete route exists and none may be added. `source` and the
free-form `details` are generic because satellite (8.3) and disease (8.4) will write to the same table.

**`daily_briefings`** — the 07:00 push, stored as composed rather than regenerated on request. The
briefing is a statement about a moment; regenerating it at noon would quietly rewrite what the landowner
was told at seven.

**`job_runs`** — every scheduled run, so a missed one is visible rather than silent.

### Still not built

No tables for satellite scans, anomaly zones, disease knowledge or assistant chat sessions.
See [SRS-COVERAGE.md](SRS-COVERAGE.md).

## `agro_kb` — owned by the agro service

Defined in `cropsify-agro-service/app/tables.py` (SQLAlchemy Core, no ORM).

| Table | Holds |
|---|---|
| `crops` | crop definitions: climate, soil, water, pH, salinity tolerance, duration, input costs |
| `crops_history` | previous versions of a crop row — admin edits are versioned, not destructive |
| `national_zones`, `punjab_zones` | the two agro-ecological zone layers |
| `districts` | 124 districts with **headquarters centroids**, not polygons |
| `zone_districts`, `zone_crops` | zone ↔ district and zone ↔ crop suitability mappings |
| `crop_calendar` | PARC sowing/harvest windows per crop per zone |
| `yield_observations` | training rows for the yield model |
| `market_prices` | price per 40 kg; **admin-managed, currently placeholder figures** |
| `yield_models` | trained model versions + fitted parameters; one is active |
| `rotation_rules` | which crop should not follow which |
| `kb_audit` | append-only admin write log: action, before, after, `admin_user_id` (from the verified JWT), timestamp |
| `dataset_meta` | dataset version and provenance |

**Known limitation:** district resolution uses **nearest headquarters point**, not polygon containment —
`districts.json` says so explicitly and `zones.py` attaches a warning to every such resolution. PostGIS is
now installed and the `agro_kb` role's `search_path` includes `public`, so replacing this with
`ST_Contains` over real district polygons is unblocked.

## Conventions

- **UUID primary keys** in `public` (`gen_random_uuid()`); integer keys in `agro_kb`.
- **`TIMESTAMPTZ`, always UTC, always server-generated.** Never accept a client timestamp.
- **`DECIMAL` for anything measured or monetary** — never float. The `pg` driver returns DECIMAL as a
  **string**, so every Dart model puts numbers through `_d()` / `double.tryParse` and JS code uses
  `Number(...)`. Forgetting this yields `"1.040" > 2` style bugs.
- **`ON DELETE CASCADE` from the owning user or parcel**, so account deletion is complete and tests can
  clean up by deleting one user.
- **Soft delete via `is_active`** where history matters (`parcels`, `users`), hard delete elsewhere.
- **JSONB for payloads that must be preserved verbatim** (`crop_recommendations.request/result`,
  `scans.top5`, `parcels.coordinates`) — not as a substitute for columns you query on.

## Migrations

**Backend**: plain SQL in `backend/migrations/`, run in filename order by `src/config/migrate.js` on every
API start. **There is no migration-tracking table** — every file is replayed each time, so each must be
idempotent:

- `CREATE TABLE IF NOT EXISTS`, `ADD COLUMN IF NOT EXISTS`, `CREATE INDEX IF NOT EXISTS`
- backfills filtered to rows that still need it (`WHERE boundary IS NULL`)
- updates that are no-ops on a second run (`WHERE col IS DISTINCT FROM <new value>`)
- no unconditional `INSERT`

`010_postgis_parcels.sql` is the reference for a non-trivial migration: per-row sub-transactions with an
`EXCEPTION` handler so one bad row cannot abort the run, `RAISE NOTICE` counts instead of a failure, and
a repair path (`ST_MakeValid` → `ST_CollectionExtract`) for shapes that can be saved.

**Agro service**: Alembic (`alembic upgrade head`), then `seed_from_json.py` and `seed_training_data.py`.
Both seeds refuse to run over existing rows unless given `--if-empty`.
