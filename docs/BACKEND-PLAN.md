# Backend build plan — landowner side

Everything the landowner's side of the app needs from the API, in dependency order.
ML work is called out as **[ML GAP]** and deliberately left as a slot: the table, the API and the
notification path around it are built now, so wiring the model in later is an integration job, not a
redesign.

Status: [x] done · [ ] not started · [~] partial
Update this file as each task lands. Companion: [SRS-COVERAGE.md](SRS-COVERAGE.md).

---

## Already done

- [x] Auth: register, OTP, login, refresh, logout, password reset, lockout
- [x] Users: profile, password, notification preferences (stored), export, deactivate
- [x] Parcels: CRUD, PostGIS boundary, server-measured area, crop history
- [x] Crop recommendation pipeline: zone → feasibility → yield → economics → ranking
- [x] Admin: users, knowledge base, training data, market prices, audit

## Not in scope here

Disease-detection model wiring (phone-side), the AI assistant's NLP, and the satellite CNN.
Their **backend halves** are in Phase 8.

---

## Phase 0 — Foundation

Nothing else can be built cleanly without these three. Small, and every later phase depends on them.

### 0.1 Notifications — **DONE** (migration 011, 18 tests)
- [x] Migration: `notifications` (user_id, type, title, body, entity_type, entity_id, is_read, created_at)
- [x] `notification.service.js` with one internal entry point: `notify(userId, type, {title, body, entity})`
      — every other module calls this, nobody writes the table directly
- [x] Respect `notification_preferences` (quiet hours, channel toggles) at send time — the table exists
      and is currently consumed by nothing
- [x] `GET /notifications` (paginated, `unreadOnly`), `PATCH /notifications/:id/read`, `POST /notifications/read-all`, `GET /notifications/unread-count`
- [x] Delivery is **in-app only** for now. Push is a separate adapter behind the same `notify()` call —
      do not scatter FCM calls through the modules
- [x] Tests: preference honoured, quiet hours defer, unread count, another user's notification is 404

### 0.2 Attachments / file upload — **DONE** (migration 012, 17 tests)
Needed by task photo proof (FR5.14, FR5.20) and expense receipts (FR7.12) — build once.
- [x] Migration: `attachments` (uploaded_by, kind, mime_type, size_bytes, storage_path, original_name, lat, lng, captured_at)
- [x] `multer` (already a dependency, currently unused) → disk storage under a Docker volume; add the volume to `docker-compose.yml`
- [x] `POST /attachments` (multipart, kind + optional lat/lng/capturedAt), `GET /attachments/:id` (streams, owner- or role-scoped)
- [x] Validate mime type (jpeg/png/pdf) and size (10 MB, per FR6.1); reject by magic bytes, not just the header
- [x] **GPS and timestamp are stored as columns from the client's report, and the server's receipt time is
      stored separately.** Never let a client-reported capture time pass as proof
- [x] Tests: oversize rejected, wrong mime rejected, non-owner gets 404, GPS persisted

### 0.3 Job runner — **DONE with Phase 2** (in-process scheduler + `job_runs`)
Recurring tasks, overdue escalation, weather polling and daily briefings all need a scheduler, and none
of them exist yet. Building it now would mean guessing at the shape of jobs that have no caller, so it
lands with the first real one (task escalation) instead.
- [x] Minimal in-process scheduler (`node-cron`) started from `server.js`, **off under `NODE_ENV=test`**
- [x] `jobs/` folder, one file per job, each idempotent and safe to run twice
- [x] `job_runs` table (job_name, started_at, finished_at, status, detail) so a missed run is visible
- [x] Tests: each job's function is exported and tested directly, not through the timer

---

## Phase 1 — Managers (SRS M4) — **DONE** (migration 013, 33 tests)

A task needs an assignee. This comes before tasks.

- [x] Migration: `parcel_managers` (parcel_id, manager_id, assigned_by, permission_level ∈ view_only|standard|full,
      max_expense_amount, can_create_tasks, is_active, assigned_at, revoked_at; unique active pair)
- [x] Migration: `manager_invitations` (landowner_id, parcel_id, email, phone, token_hash, expires_at, accepted_at)
- [x] Migration: `manager_ratings` (manager_id, landowner_id, parcel_id, month, stars 1–5, note)
- [x] `GET /managers/search?q=&location=&crop=` — registered managers, with experience and rating (FR4.1, FR4.2)
- [x] `POST /managers/assignments` · `PATCH /managers/assignments/:id` · `DELETE /managers/assignments/:id` (soft revoke)
      — one mount point instead of nesting under parcels; the service still checks parcel ownership
- [x] `POST /managers/invite` → emails a tokenised link; accepting during registration auto-links the parcel (FR4.4)
- [x] `GET /managers/:id/performance?parcelId=&from=&to=` — completion rate, overdue count, budget usage (FR4.3)
- [x] `POST /managers/:id/ratings` monthly 1–5 stars (FR4.7)
- [x] **Authorisation helper** `assertParcelAccess(userId, parcelId, level)` in a shared service — every
      later module uses it. A manager may only ever see parcels assigned to them
- [x] Tests: unassigned manager cannot read the parcel; permission level gates expense ceiling;
      revoked manager loses access immediately; invite token expires

**Performance score (FR4.5)** — weights live in `SCORE_WEIGHTS` in `manager.service.js`. Task completion,
timeliness and expense accuracy have no source until Phases 2 and 3, so the score is computed over the
components that *can* be measured and the response reports which those were plus its `coverage`. An
unrated manager scores `null`, not zero: "unmeasured" and "failing" are different claims.

Also added beyond the original list: `manager_profiles` (the SRS assumes location and crop expertise on a
manager, and `users` has neither), `GET /managers/me/parcels`, `PUT /managers/me/profile`, and invitation
listing/revocation.

---

## Phase 2 — Tasks & delegation (SRS M5) — **DONE** (migration 014, 30 tests)

The critical path. Every agentic loop in the SRS ends here.

- [x] Migration: `tasks` (parcel_id, created_by, assigned_to, title, instructions, success_criteria,
      priority, status ∈ pending|in_progress|done|pending_review|approved|needs_redo|cancelled,
      due_at, source ∈ landowner|manager|calendar|satellite|weather, blocked_by, recurrence,
      recurrence_parent, escalated_at, submitted_at, approved_at, rejection_reason)
- [x] Migration: `subtasks` (task_id, title, details, assigned_worker_id, is_done, done_at, sort_order)
- [x] Migration: `task_events` — **append-only** lifecycle log (FR5.10). No update or delete endpoint, ever
- [x] Migration: `task_templates` (FR5.6)
- [x] `POST /tasks` create + assign → notify manager (FR5.1, FR5.2, ER14)
- [x] `GET /tasks` filtered by parcel, status, assignee, overdue · `GET /tasks/:id` with subtasks, events, attachments
- [x] `PATCH /tasks/:id/status` — enforce the state machine in the service; reject illegal transitions with 422
- [x] `POST /tasks/:id/submit` (manager, requires ≥1 proof attachment) → `pending_review` (FR5.17, ER16)
- [x] `POST /tasks/:id/approve` (landowner) → `approved`, bumps the manager's score (FR5.8, ER17)
- [x] `POST /tasks/:id/reject` — **feedback is mandatory** → `needs_redo` (FR5.9, ER18)
- [x] `POST /tasks/:id/subtasks`, `PATCH /subtasks/:id` (FR5.12)
- [x] Dependencies: a task with an unfinished `blocked_by` cannot leave `pending` (FR5.3)
- [x] Job: overdue > 24 h → `escalated_at`, notify landowner (FR5.5/ER15)
- [x] Job: recurrence → spawn the next instance
- [x] `GET /tasks/reports?parcelId=&from=&to=` — completion rate, average time, most-delayed types (FR5.9)
- [x] Tests: state machine rejects illegal moves; submit without proof is 422; reject without feedback is 422;
      blocked task cannot start; `task_events` has no mutating route; escalation job is idempotent

---

## Phase 3 — Expenses & budgets (SRS M7) — **DONE** (migration 015, 28 tests)

- [x] Migration: `budgets` (parcel_id, season, amount_pkr, alert_threshold_pct default 80, created_by)
- [x] Migration: `vendors` (owner_id, name, phone, payment_terms)
- [x] Migration: `expenses` (parcel_id, submitted_by, category, amount_pkr, description, receipt_attachment_id,
      vendor_id, status ∈ pending|approved|rejected, reviewed_by, reviewed_at, review_note,
      is_possible_duplicate, duplicate_of, submitted_at)
- [x] `POST /expenses` — **receipt attachment required** (FR7.12, CON-9); `submitted_at` is `NOW()` server-side,
      never the device clock (FR7.14, ER22); description ≥ 20 chars (FR7.11)
- [x] Duplicate detection: same category, amount within ±small tolerance, last 7 days → flag, do not block (FR7.13, ER23)
- [x] `GET /expenses?parcelId=&status=` · `POST /expenses/:id/approve` · `POST /expenses/:id/reject` (reason mandatory)
- [x] Approving deducts from the parcel budget and notifies the manager (FR7.8)
- [x] Approval that would cross the threshold returns a **warning the client must confirm** (FR7.4, ER24) —
      a `confirm: true` flag on the request, not a silent pass
- [x] Manager's `max_expense_amount` from `parcel_managers` is enforced at submission
- [x] `GET /finance/summary?parcelId=&season=` — revenue, profit, spend, remaining; category breakdown; per-parcel bars (FR7.1–7.3)
- [x] `GET /finance/export?format=pdf|csv` (FR7.5, FR10.9)
- [x] Tests: no receipt → 422; device timestamp ignored; duplicate flagged not blocked; over-ceiling submission
      rejected; threshold crossing needs confirmation; reject without reason → 422

---

## Phase 4 — Workers, attendance, wages (SRS M1 FE-6/7/11) — **DONE** (migration 016, 29 tests)

Managers write; the landowner reads for oversight and payroll visibility.

- [x] Migration: `workers` (manager_id, parcel_id, full_name, phone, skill, daily_wage_pkr, user_id nullable, is_active)
- [x] Migration: `attendance` (worker_id, parcel_id, work_date, check_in_at, check_out_at,
      status ∈ present|absent|late|leave, check_in_lat, check_in_lng, is_within_geofence,
      override_by, override_reason)
- [x] Migration: `worker_ratings` (worker_id, manager_id, stars, feedback ≥ 10 chars)
- [x] `POST /workers`, `GET /workers?parcelId=`, `PATCH /workers/:id`
- [x] `POST /attendance/check-in` — **geofence via PostGIS**:
      `ST_DWithin(p.boundary::geography, ST_MakePoint(lng,lat)::geography, 100)`.
      Outside → record and flag `Location Mismatch`, do not reject (ER19/ER20)
- [x] `POST /attendance/check-out`; job auto-checks-out at end of day, flagged `Auto Checkout` (ER21)
- [x] `PATCH /attendance/:id` manual override — **reason mandatory**, logged with manager id (FR1.30)
- [x] `GET /workers/:id/wages?month=` — present = full rate, late = configurable deduction, absent = 0 (FR1.42).
      **Computed server-side from attendance**, never accepted from a client
- [x] Tests: check-in outside the boundary is flagged not rejected (uses a real polygon); device timestamp
      ignored; wage maths matches attendance exactly; override without reason → 422

---

## Phase 5 — Messaging (SRS M4 FE-6) — **DONE** (migration 017, 16 tests)

- [x] Migration: `message_threads` (parcel_id, landowner_id, manager_id), `messages` (thread_id, sender_id, body, read_at)
- [x] `GET /threads`, `GET /threads/:id/messages`, `POST /threads/:id/messages` → notify the other party
- [x] A thread is always scoped to one parcel; both participants must have access to it
- [x] Tests: a third party cannot read a thread; messages are ordered; unread count is right

---

## Phase 6 — Seasonal plan & crop calendar (SRS M2 FE-3/5) — **DONE** (migration 019, 31 tests)

Closes the gap where accepting a recommendation currently records a choice and does nothing.

- [x] Migration: `seasonal_plans` (parcel_id, recommendation_id, crop_id, crop_name, season, start_date, end_date, status)
- [x] Migration: `plan_activities` (plan_id, activity_type, title, details, scheduled_start, scheduled_end,
      original_start, reschedule_reason, status, task_id)
- [x] `POST /recommendations/:id/accept` → generate the week-by-week plan from the agro service's
      `crop_calendar` for that crop and zone, scaled to `area_acres` and anchored to real dates (FR2.12, ER12)
- [x] `GET /parcels/:id/calendar?from=&to=`
- [x] Job: activity due within 3 days → suggest a task to the assigned manager, one-tap confirm (FR5.5)
- [x] Tests: accepting generates activities at the right dates; accepting twice does not duplicate;
      the source recommendation snapshot is unchanged

---

## Phase 7 — Weather (SRS M8) — **DONE** (migration 018, 29 tests)

- [x] Migration: `weather_observations`, `weather_forecasts`, `weather_alerts`
- [x] Provider client behind one interface (OpenWeatherMap first) — **cache per parcel**, poll every 30 min
      (ER28), never call the provider per client request
- [x] `GET /parcels/:id/weather` current + 7-day (FR8.1, FR8.2)
- [x] Job: extreme event within 48 h (storm, frost, >50 mm/day rain, >42 °C) → alert + notify both parties (FR8.3, ER29)
- [x] `GET /parcels/:id/spray-windows` — 5 days rated Safe/Caution/Unsafe from wind < 10 km/h and rain (FR8.10)
- [x] Calendar conflict → reschedule the activity, record `reschedule_reason`, notify (FR8.5, ER30)
      — **closed by Phase 6**: `plan.jobs.rescheduleForWeather` reads the alerts the poller raised
- [x] Tests: provider is stubbed (no network in tests); the polling job is idempotent; thresholds fire
      exactly at the boundary values; a provider outage degrades to stale-with-timestamp, never to a wrong answer

---

## Phase 8 — Aggregates, and the backend half of the ML features

### 8.1 Dashboard & briefing — **DONE** (migration 021)
- [x] `GET /dashboard` — parcel count, pending tasks, active alerts, budget utilisation (FR1.19)
- [x] Migration: `daily_briefings` (user_id, briefing_date, payload jsonb)
- [x] Job at 07:00 local: compose from satellite health, weather, open tasks, budget → notify (FR1.18, ER32).
      Rule-based templates over live data — no model needed

### 8.2 Risk Log — **DONE** (migration 020) · 24 tests cover 8.1 and 8.2
- [x] Migration: `risk_log` (parcel_id, source ∈ satellite|weather|disease|agent, risk_type, severity,
      detected_at, details jsonb, action_taken, task_id, status, resolved_at) — **append-only** (FR3.5)
- [x] `GET /parcels/:id/risks`, `GET /risks`
- [x] Weather alerts write here immediately; satellite fills the same table in 8.3
- [x] Tests: no mutating route exists; a resolved entry stays readable

### 8.3 Satellite monitoring (SRS M3) — **done**, on real imagery
Built in `backend/src/modules/satellite/` + `src/jobs/satellite.jobs.js`. The names below are the
ones this section planned; the shipped schema uses different ones, noted inline.
- [x] Migration `022_satellite.sql`: `satellite_scenes` (planned as `satellite_scans`),
      `satellite_zones` (planned as `anomaly_zones`, with `centroid geometry(Point,4326)` as
      specified), plus `satellite_parcel_status` for per-parcel retry (NFR-P3)
- [x] No internal POST endpoint — the pipeline runs *inside* the API as the `poll_satellite` job,
      so there is nothing to guard with a service token. `/satellite/*` is read-only (API.md)
- [x] On anomaly: `risk_log` entry, task with the cluster centroid + Maps link, assigned to the
      parcel's manager, both notified (ER9, ER10, FR3.4) — `satellite.jobs.actOnZone`
- [x] Writes `parcels.ndvi_score` and `parcels.ndvi_observed_on`
- [x] Sentinel-2 fetch, NDVI/NDMI, DBSCAN clustering, comparison — all in the `ml/satellite-service`
      microservice (`POST /api/v1/analyse`, `dbscan-py-v1`; Earth Search with no account, or Earth
      Engine when configured), called through `utils/satellite.client.js` from `satellite.strategy.js`
- [ ] **[DIVERGENCE, not a gap]** U-Net autoencoder. No labelled Pakistani anomaly dataset exists
      to train one. Replaced by two stated statistical checks (zone ≥ 0.15 NDVI below the rest of
      the parcel, or ≥ 20% down since the previous pass), with the reason stored on the zone.
      See ARCHITECTURE.md "Deliberate divergences from the SRS"
- [x] Tests: `tests/satellite.{test,strategy.test}.js` in the backend (the service stood in for), and
      `ml/satellite-service/tests/` (`pytest -q`) — the rules, DBSCAN, the COG reader, Earth Search,
      Earth Engine's orchestration, checked against PostGIS `ST_ClusterDBSCAN`, `ST_Transform` and
      `ST_SquareGrid`

### 8.4 [ML GAP] Disease knowledge base (SRS M6 FE-2/3/4/6)
- [ ] Disease/pest/treatment tables in `agro_kb` + admin CRUD, mirroring the crop KB's versioning and audit
- [ ] `GET /diseases/:key` — symptoms, causes, treatment, dosage, safety, IPM alternatives, prevention
- [ ] Link a `scans` row to its treatment record; satellite-triggered photos route here (FR3.8, ER11)
- [ ] **[ML GAP]** the classifier itself already exists in `ml/`; **[DATA GAP]** the PARC treatment content does not

### 8.5 [ML GAP] AI assistant (SRS M9)
- [ ] Migration: `chat_sessions`, `chat_messages`
- [ ] `POST /assistant/message` — context assembled from live farm data (parcels, tasks, weather, budget)
- [ ] **[ML GAP]** language detection, intent recognition, retrieval and ranking over the PARC knowledge base
- [ ] Rule-based financial answers (FR9.7) need no model and can ship first

---

## Cross-cutting, do not defer

- [ ] **`assertParcelAccess()` used by every module.** Landowner owns; manager is assigned; worker is
      assigned to a task on it. Other people's rows return **404, not 403**
- [ ] **Role guards on every route.** NFR-S4 requires this at the API, not the UI
- [ ] Every new module updates [API.md](API.md), [DATA-MODEL.md](DATA-MODEL.md) and
      [SRS-COVERAGE.md](SRS-COVERAGE.md) in the same commit
- [ ] Every migration idempotent — they replay on every start
- [ ] Every money, wage, area and score value derived server-side

## Effort shape

| Phase | Tables | Endpoints | Notes |
|---|---|---|---|
| 0 Foundation | 3 | ~8 | Small but blocking |
| 1 Managers | 3 | ~8 | |
| 2 Tasks | 4 | ~12 | Largest non-ML phase |
| 3 Expenses | 3 | ~13 | **done** — vendors, CSV export and the threshold gate included |
| 4 Workers | 3 | ~9 | PostGIS geofence |
| 5 Messaging | 2 | ~4 | Smallest |
| 6 Calendar | 2 | ~3 | Needs the agro service's calendar data |
| 7 Weather | 3 | ~4 | First third-party dependency |
| 8 Aggregates + ML halves | ~7 | ~10 | ML slots stubbed |

**Phases 0–7 are ordinary backend work.** Only 8.3, 8.4 and 8.5 carry real ML or data-sourcing risk,
and each is built so the backend contract lands first and the model arrives behind it.
