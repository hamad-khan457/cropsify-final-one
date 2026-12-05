# Data model

One PostgreSQL 16 server with **a database per service**, each owned by its service's role
(`postgres/init/10-service-databases.sh`):

| Database · schema | Owner | Source of truth |
|---|---|---|
| `cropsify_db` · `public` | Node API | `backend/migrations/*.sql` |
| `cropsify_agro` · `agro_kb` | agro service, role `agro_kb` | `cropsify-agro-service/alembic/versions/*.py` |
| `cropsify_assistant` · `assistant_kb` | assistant service, role `assistant_kb` | `ml/assistant-service/alembic/versions/*.py` |

No service reads another's database; data crosses only through the APIs. This file is the map, not the
authority.

## `public` — owned by the Node API

### Identity

**`users`** — `id uuid pk`, `full_name`, `email unique`, `phone unique`, `cnic unique`,
`password_hash`, `role` ∈ `landowner|manager|worker|admin`, `is_verified`, `is_active`, `is_locked`,
`failed_attempts`, `locked_until`, timestamps. Indexed on email, phone, role. Migration 036 adds
`qualification varchar(120)` (free text, nullable) and `photo_id → attachments` (`ON DELETE SET NULL`).
Migration 044 adds `lang varchar(2)` ∈ `en|ur`, nullable: `NULL` means never chosen, and the app applies
the role default (Urdu for a worker, FR1.34).
Migration 040 encrypts CNIC at rest (NFR-S3), here and in `pending_registrations`: `cnic text` holds
AES-256-GCM ciphertext (`v1:` + base64, `src/utils/pii.utils.js`, key `PII_ENCRYPTION_KEY`) and
`cnic_hash char(64)` — a keyed HMAC of the digits, **unique** — serves duplicate checks and exact admin
search. Never compare or `LIKE` on `cnic` itself. `npm run migrate` converts rows written before 040.

**`email_change_requests`** — one pending email change per user (`user_id pk → users`, cascade):
`new_email`, `otp_code`, `attempts`, `expires_at`. Asking again replaces the row; `users.email` changes only
when the code is confirmed, in the same transaction that deletes the row (and any `pending_registrations`
for that address).

**`pending_registrations`** — a signup that has not passed OTP yet. Keeps unverified rows out of `users`,
so `users.email` stays unique and meaningful.

**`otps`** — `user_id`, `otp_code`, `otp_type` ∈ `email_verification|phone_verification`, `is_used`,
`attempts`, `expires_at`. Attempt and resend ceilings come from env (`OTP_MAX_ATTEMPTS`,
`OTP_MAX_RESEND_ATTEMPTS`), added in migration 007.

**`refresh_tokens`** — one row per refresh token, grouped into **sessions** (migration 027): `session_id`,
`session_started_at`, `last_used_at`, `device_name`, `location`, `location_source` ('gps' | 'ip') are copied
forward on every rotation, so one sign-in on one phone stays one entry in Security & devices.
`device_id` (migration 066) is the app's install id, also copied forward: a new sign-in with it revokes the
same user's live sessions with that id or the same (non-generic) `device_name`, so signing in again on one
phone replaces its entry instead of adding one.
`device_tokens.session_id` ties a phone's push registration to its session. Plus `token_hash unique` (SHA-256, never the token), `device_info`, `ip_address`,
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
| `active_crop`, `ndvi_score decimal(4,3)` | `ndvi_score` is written by the `poll_satellite` job from each usable pass's mean NDVI; `ndvi_observed_on` dates it |
| `is_active` | soft delete |

`coordinates` and `boundary` are written together in one transaction (`parcel.repository.create/update`)
so the stored area always belongs to the stored shape. See
[ARCHITECTURE.md](ARCHITECTURE.md#key-decisions-and-their-reasons).

**`crop_history`** — `parcel_id`, `crop_name`, `season` ∈ `rabi|kharif|zaid`, `year`, `yield_mds`, `notes`.
Feeds the recommender's rotation check as "previous crops".

### Activity

**`scans`** — one row per disease detection: `user_id`, `parcel_id`, `disease`, `raw_label`,
`confidence`, `status` ∈ `healthy|warning|danger`, `top5 jsonb`, `task_id` (migration 064: the task the
scan was taken for — a satellite task's "scan this zone"; nullable, `ON DELETE SET NULL`). The phone runs
the model; this only records the outcome.

**`scan_treatments`** (migration 049) — what was applied against a scan: `scan_id`, `parcel_id` (copied
from the scan by the server), `applied_by`, `applied_at` (server `NOW()`), `method` ∈
`cultural|biological|chemical`, `product` (required for chemical, by CHECK), `dose_text`, `notes`,
`task_id` (the task raised from the scan, when applied through it).
**`scan_followups`** — `treatment_id`, `follow_up_scan_id`, `effectiveness` 1–5 (CHECK), `photo_id`
(an opt-in `treatment_photo` attachment), `notes`, `rated_by`, `rated_at`.
Both are **append-only at the database**: a trigger refuses `UPDATE`/`DELETE` issued directly, while
foreign-key cascades (an account, parcel or scan removed) still run — they execute at trigger depth > 1.
**`scan_rescan_requests`** — `treatment_id` (PK), `task_id`, `requested_at`: the daily job's claim, so a
treatment gets one re-scan task however often the job runs. Kept apart so the two tables above never update.
`tasks.scan_id` links a task to the scan it was raised from; `attachments.kind` gains `treatment_photo`.

**`crop_recommendations`** — `user_id`, `parcel_id`, `request jsonb`, `result jsonb`, `yield_model_id`,
`accepted_crop_id`, `accepted_at`, `trigger` (`landowner` / `season_end`, migration 055) and
`source_plan_id` — the season whose end raised a suggestion, unique where set, so one season gets at most
one suggestion.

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
`parcel.access.js`. **A parcel has at most one active manager** (`idx_parcel_managers_one_per_parcel`, partial
unique on `parcel_id WHERE is_active`, migration 032); a manager may hold any number of parcels. Writes that
give a parcel a manager lock the parcel row first. Revocation is a soft close so past responsibility stays answerable. Invitation
tokens are stored **hashed**, never raw.

**`manager_salary_scales`, `manager_salary_rates`, `manager_payments`** (migration 033) — manager pay.
All append-only: a scale change is a new version (the latest is current; `bands` JSONB of area bands), a
salary change is a new rate row per assignment (`basis` `scale`, with the area and scale snapshotted, or
`landowner`, reason required), and a mistaken payment is **voided with a reason**, never deleted. Earned is
never stored — computed from the rates and the assignment dates on every read, like worker wages.
`manager_invitations.monthly_salary_pkr` carries an offered salary to acceptance; `attachments.kind` gains
`salary_receipt` (readable by the uploader and the manager it was paid to).

**`manager_salary_proposals`** (migration 065) — a landowner's salary change waits for the manager.
`status` `pending` → `accepted` (writes the rate row from that day, linked by `rate_id`), `declined` (with an
optional `response_note`) or `withdrawn` (by the landowner, or replaced by a newer proposal). A partial
unique index allows one `pending` row per assignment. The first salary at assignment/invitation and a new
admin scale still write rates directly.

**`payout_accounts`, `manager_transfers`, `manager_transfer_events`** (migration 062) — paying a manager
through Cropsify (sandbox). `payout_accounts`: the manager's wallet / Raast ID / IBAN, `account_number`
AES-GCM encrypted like a CNIC with `account_last4` beside it; a change is a new row (`is_current`, one per
user by partial unique index) and `usable_from` holds a changed account for the safety hold.
`manager_transfers`: one landowner → manager payment with two legs — `collect_*` (Safepay checkout,
`collect_ref` = tracker) and `payout_*` (`payout_status` `waiting → queued → processing → sent`, or
`on_hold` / `failed` / `manual` / `cancelled`; `payout_ref` is the rail's reference) — plus the manager's
word (`received_at`, `disputed_at`) and an `issue` (`payout_failed`, `no_account`, `not_received`,
`late_payment`) open until `issue_resolved_at`, with how it was resolved. `amount_pkr = salary_pkr +
reimbursement_pkr`, enforced by a CHECK. `manager_transfer_events` is the append-only timeline (actor:
system, landowner, manager, admin, safepay, payout). Also: `manager_payments.transfer_id` and method
`cropsify`; `expenses.paid_by_submitter`, `reimbursement_transfer_id` (reserved while a checkout is open),
`reimbursed_at`, `reimbursed_method`; `attachments.kind` gains `payout_slip`.

**`tasks`, `subtasks`, `task_attachments`, `task_events`, `task_templates`** — `task_events` is
**append-only** (FR5.10). There is no update or delete path to it and there must never be one: it is the
evidence that work was actually done.

Migration 056 adds the worker's completion state to `subtasks`: `steps_done smallint` (≥ 0; the steps
themselves are derived from `details` by the service, never stored, so the count cannot be supplied by a
phone), `proof_attachment_id` (the worker's GPS photo, `ON DELETE SET NULL`) and `proof_within_parcel`
(true / false / NULL = not checkable, like attendance's geofence). The photo is also a `task_attachments`
row added by the worker.

**`expenses`, `budgets`, `vendors`** — note what is *not* here: no `spent` column on `budgets`.
Utilisation is summed from approved expenses on read. A stored running total drifts the first time an
approval is reversed, and a budget figure that disagrees with the expenses behind it is worse than none.
`submitted_at` is the server's clock (FR7.14).

**`idempotency_keys`** (migration 026) — `(user_id, key)` → the stored 2xx reply of a write made with an
`Idempotency-Key`, so a retried offline request is answered instead of repeated; `status_code = 0` while
the first attempt is still running. Pruned after 7 days by `prune_idempotency_keys`.

**`workers`, `attendance`, `worker_ratings`** — `attendance.recorded_offline` (migration 026) marks a
check-in/out queued without signal: `check_in_at`/`check_out_at` are then the phone's time (bounded to 48 h),
and `check_in_received_at`/`check_out_received_at` are the server's, kept side by side. `attendance.is_within_geofence` is **three-state**:
true inside, false outside, **null when the parcel has no boundary drawn**. "We checked and it failed"
and "we could not check" are different facts, and collapsing them into false would accuse a worker of
something the data does not show. No wage column anywhere — pay is computed from the day's status and
the worker's rate on request (FR1.42).

**`worker_profiles`** (migration 042) — what a worker says about themselves: `location` (free text, the
area they look for work in), `skills TEXT[]`, `years_experience`, `is_available`. One row per worker
*login*, separate from `workers` (one employment on one parcel, made by a manager). A manager's hiring
directory matches `location` by place name against their region — their own `manager_profiles.location`
plus their parcels' `location`s, split on commas, province/country names dropped. `is_available = false`
hides the worker from the regional list and makes a hire by `userId` a 409.

**`message_threads`, `messages`** — two-party, always scoped to a parcel. A thread's `kind` is
`landowner_manager` (landowner_id + manager_id) or `manager_worker` (manager_id + worker_user_id,
landowner_id NULL), enforced by `message_threads_kind_check`. `UNIQUE (parcel_id, landowner_id, manager_id)`
and the partial unique index on `(parcel_id, manager_id, worker_user_id)` make opening a thread idempotent.
A message's `kind` is `text` (non-empty `body`) or `voice` (`attachment_id` → an `attachments` row of kind
`voice_message`, `duration_ms` > 0), enforced by `messages_content_check` (migration 024).

**`device_tokens`** — one FCM registration token per app install (`token` PK), moved to whoever signs in
on that phone; pruned when FCM reports it dead. Feeds push in `notification.service` (migration 023).

**`weather_observations`, `weather_forecasts`, `weather_alerts`** — polled every 30 minutes and cached
per parcel (ER28); the API never calls the provider on a client's request. Everything carries
`fetched_at` so a reading can be reported as stale rather than passed off as current. Alerts are
`ON CONFLICT DO NOTHING`, deliberately not `DO UPDATE` — re-raising would wipe an acknowledgement every
half hour and put the same undismissable card back in front of someone who already dealt with it.
`weather_forecasts` holds one row per parcel per Pakistani day, **past days included** (migration 029):
`source` is `'forecast'` (future days, plus the provider's report of the last 7) or `'archive'` (the
two-year backfill). A forecast upsert never overwrites an archived day. `et0_mm` (FAO reference
evapotranspiration) drives the irrigation advice, `mean_c` the history, and `hourly` (06:00–18:00 wind,
rain chance, rain) the spray windows.

**`seasonal_plans`, `plan_activities`** — generated from the recommendation's stored snapshot, not a
fresh agro call, so the plan matches the decision the landowner actually accepted. `status` is `active`,
`awaiting_manager` (accepted on a parcel with no manager — it starts by itself, `activated_at` set, when
one joins; a late start moves the pending activities by the delay), `completed` or `abandoned`; one live
(`active` or `awaiting_manager`) plan per parcel (migration 038). `close_reason` (migration 041) says why
a plan was closed when that is not obvious — set by `POST /plans/:id/replan`, which drops a crop before
sowing and leaves the plan `abandoned`, so a swapped crop is not mistaken for a failed season. Activities due within 14 days of a
running season are turned into tasks for the manager (`plan.service.assignWindow`, the
`assign_activities` job). `original_date` never
changes; the gap between it and `scheduled_date` is what makes a weather reschedule visible as a change
(FR8.5).

**`risk_log`** — the ledger the agentic claim rests on (FR3.5). **Append-only for the detection**; only
the resolution fields are writable. No delete route exists and none may be added. `source` and the
free-form `details` are generic because satellite (8.3) and disease (8.4) will write to the same table.

**`satellite_scenes`** (migration 022) — one Sentinel-2 pass over one parcel, `UNIQUE (parcel_id,
acquired_on)` so re-reading an overlapping window never stacks a pass twice. `status` is `usable` or
`cloudy` (more than 60% of the parcel's pixels masked, LI-1); a cloudy pass keeps its figures but not its
pixels. `pixels` is a JSONB array of `[lon, lat, ndvi, ndmi]` — read whole, never queried into, so not a
row per pixel. `image_ids` names the source granules, so any figure can be traced to the imagery.

**`satellite_scenes.edge_trim_m`** — how far inside the boundary a pixel's centre had to be (strategy step 2;
0 when the parcel was too narrow to trim). **`satellite_zones.model_version`** — the clustering model that
drew the zone (`dbscan-py-v1`, the DBSCAN model in `ml/satellite-service`; older rows carry
`dbscan-v1` from when it ran in-process in Node).

**`satellite_zones`** — stressed pixels (NDVI < 0.40) clustered by the DBSCAN model in the parcel's
UTM zone. Area is pixel count × pixel area, not the outline's area. `confirmed` is false for a field that
is low everywhere (bare soil, fresh sowing) — drawn, never acted on — and `confirmation` says which check
fired. `risk_id` links the Risk Log entry it filed or joined; a patch that persists joins the open entry.

**`satellite_parcel_status`** — per-parcel run state for NFR-P3: `retry` after a failure (retried after
6 h), `ok` after a success (next visit in 7 days). `parcels.ndvi_observed_on` dates the `ndvi_score`
badge, which the job now writes.

**`daily_briefings`** — the 07:00 push, stored as composed rather than regenerated on request. The
briefing is a statement about a moment; regenerating it at noon would quietly rewrite what the landowner
was told at seven.

**`job_runs`** — every scheduled run, so a missed one is visible rather than silent.

### Billing (migrations 028, 034, 035)

**`subscriptions`** — one row per landowner who has paid or been given Pro; **no row means Free**.
`paid_until` is the end of the prepaid Pro period, moved 30 days on by each payment Safepay confirms
(from today or from the current end, whichever is later). `granted_by_admin` is Pro without payment.
The plan in force is `billing/plans.js effectivePlan`: admin grant, or `paid_until` in the future;
otherwise Free. `reminded_for` / `expired_notified_for` hold the `paid_until` a reminder / "Pro has
ended" notice was sent for, so each goes once per period. `BILLING_DEFAULT_PLAN=pro` puts landowners
with no row on Pro (pilots, and the test suite).

**`payments`** — one row per checkout: `txn_ref_no` (ours: the order id and the key in the return URL),
`provider_ref` (Safepay's tracker, `track_…`, unique), `amount_pkr` (from `plans.js`), `status`
`pending`/`paid`/`failed`, Safepay's tracker state in `response_code` / `response_message`,
`paid_until_after`. A row leaves `pending` once; only that change moves `paid_until`. No card details
are ever seen or stored — the card is typed on Safepay's page. Migration 034 dropped the Stripe-era
columns; 035 dropped the JazzCash-era ones (`wallet_label`, `retrieval_ref`, `gateway`, `paid_via`).

### Help & support (migration 030)

**`support_faqs`** — the help centre. `slug` (unique; seeded rows use `ON CONFLICT DO NOTHING`, so
an admin's edit survives replays), `category`, `roles TEXT[]`, `question`/`answer` plus
`question_ur`/`answer_ur`, `sort_order`, `is_published` (hidden, never deleted), `updated_by`.

**`support_tickets`** — one request. `ref BIGSERIAL` is the "#1042" users quote. `topic`, `subject`,
`priority` (`urgent`/`medium`/`low`, set by `support.service`), `status`
(`open`/`answered`/`resolved`), `diagnostics JSONB` (whitelisted keys only), `rating` 1–5 +
`rating_note` once resolved, `resolved_at`, `last_message_at`.

**`support_messages`** — the conversation: `from_staff`, `body`, optional `attachment_id` (kind
`support_photo`, added to `attachments_kind_check` by this migration).

### Admin audit (migration 039)

**`admin_audit_log`** — NFR-S5. One row per admin action that changes someone else's account or the
platform's money rules: `admin_id` (from the verified JWT) and a snapshot of `admin_email`, `action`
(`user.deactivate` / `user.activate` / `plan.grant` / `plan.revoke` / `salary_scale.publish`),
`target_type` + `target_id`, `reason`, `detail JSONB`, `created_at`. **Append-only at the database:**
the `trg_admin_audit_immutable` trigger refuses `UPDATE` and `DELETE`, even from a direct SQL session.
No foreign key to `users` on purpose — removing an account neither deletes its trail nor is blocked by
it. Knowledge-base edits keep their own trail in `agro_kb.kb_audit`.

### Admin panel: moderation, settings, announcements, reports (migrations 045–048)

Each widens `admin_audit_log`'s action CHECK in a guarded `DO` block (replaced only while it lacks the
new actions, so a replay never narrows it).

**`content_reports`** (045) — the moderation queue. `entity_type` ∈ `message|profile_photo|worker_rating|
manager_rating|support_message`, `entity_id`, `content_owner_id` (the author — server-derived, warned and
the only one who may appeal), `reporter_id` (NULL when `source = 'word_list'`), `reason`, `matched_terms[]`,
`report_count`, `status` ∈ `open|dismissed|actioned|appealed|upheld|overturned`, `action` ∈
`dismiss|warn|hide`, resolution and appeal fields. Partial unique index: one live (`open|appealed`) report per
piece of content. **`content_report_reporters`** — who reported, so one person counts once.
**`hidden_at`** on `messages`, `worker_ratings`, `manager_ratings`, `support_messages` and `attachments` —
hiding sets it, nothing is deleted. `attachments_hidden_kind_check` allows it only on a `profile_photo`;
evidence tables (`task_events`, `expenses`, `risk_log`, `tasks`) have no such column.

**`system_settings`** (046) — `key` PK, `value JSONB`, `updated_by`, `updated_at`. Holds only an admin's
change: the defaults and the list of keys live in `settings.service.js`, so the migration inserts nothing.
**`system_settings_history`** — `old_value` (NULL = was the default), `new_value`, `changed_by(_email)`,
`reason`; append-only by trigger. API keys are never stored here.

**`announcements`** (047) — `title`, `body`, `body_ur`, `target_roles TEXT[]` ⊆ `landowner|manager|worker`,
`starts_at`, `ends_at` (> `starts_at`), `pushed_at` (claimed once, by the publish or the job), `created_by`.
Never deleted; ending early sets `ends_at`. **`announcement_dismissals`** — PK (`announcement_id`, `user_id`).

**`report_schedules`** (048) — `dataset` ∈ `users|finance|tasks|kpis`, `format` ∈ `csv|pdf`, `frequency` ∈
`weekly|monthly`, `recipients TEXT[1..10]`, `is_active`, `next_due_at` (moved forward by the job before
sending, so overlapping runs cannot mail twice), `last_sent_at`, `last_error`. Switched off, never deleted.

### Remaining SRS features (migrations 058–061)

- **058** `worker_ratings.training_topics` (text[]) and `training_note`: the training a rating recommends (M1 FE-7).
- **059** `task_comments` (task, author, body 1–1000, `hidden_at`): the landowner–manager thread on a task
  (M5 FE-3). Moderatable like a message (`content_reports.entity_type` gains `task_comment`); separate from
  the immutable `task_events`.
- **060** `harvest_sales` (plan, parcel, quantity in 40 kg units, price per 40 kg, server-computed amount,
  buyer, date): a crop cycle's actual revenue (M7 FE-4). `expenses.delivered_on_time` (null = not
  answered): vendor delivery (M7 FE-5).
- **061** `admin_audit_log` accepts `user.recovery` (M10 FE-1).

### Farm agents (migration 064)

- `scans.task_id` — see `scans` above.
- **`satellite_verifications`** — the recovery agent's verdict on a satellite risk someone closed as fixed:
  `risk_id` (**UNIQUE** — one verdict per risk, which is also the agent's claim), `parcel_id`, `scene_id` /
  `scene_date` (the first clear pass after the closing), `outcome` ∈ `recovered|not_recovered|unreadable`,
  `reason` (the sentence with the figures), `baseline_ndvi` (the patch when flagged), `patch_ndvi` and
  `rest_ndvi` (this pass), `patch_pixels`, `closed_at` (resolved, or task approved), `follow_up_risk_id` (the
  open entry the problem continues under). **Append-only** at the database (trigger, same rule as 049).
- The other agents need no schema: they write `risk_log` (`source` `disease`, `weather` or `agent`; new
  `risk_type`s `<raw_label>`, `disease_watch`, `irrigation_check`, `not_recovered`), `tasks`,
  `plan_activities` and `task_events` (`action = 'zone_scanned'`).

### AI farm agent (migration 068)

- **`agent_runs`** — one run of the agent for one parcel: `triggers` (JSONB `[{type, reason, values, at}]`;
  triggers for a parcel whose run is still queued within the hour are merged into it), `mode`
  (`shadow|live`, set when it starts), `simulated`, `requested_by`, `status`
  (`queued|running|done|failed|skipped`), `not_before` (event runs wait 5 min so one job tick's
  triggers merge), `attempts` (a run the model could not answer before it proposed anything is queued
  again, 10 then 20 minutes later, up to 3 starts), `summary`, `error`, `rounds`, `model`, `prompt_version`, token counts, `latency_ms`,
  timestamps. Claimed with `FOR UPDATE SKIP LOCKED`, one at a time, with an advisory lock per parcel.
- **`agent_run_keys`** — `run_key` (PK) → `run_id`: a trigger queues once per parcel, type (and key, e.g.
  the task) and Pakistan day; "Run now" once per 10 minutes. Keys of a merged trigger point at the run it joined.
- **`agent_steps`** — every model round and tool call: `seq`, `kind` (`model|tool`), `tool`, `arguments`,
  `result`, `ok`, `error`, `latency_ms`. **Append-only** (trigger `agent_steps_immutable`).
- **`agent_actions`** — every write the model proposed: `kind` (`create_task|update_task|cancel_task|notify`),
  `category`, `task_id`, `payload`, `reason`, `text_en`, `text_ur`, `verdict` (`auto|approval|refused`),
  `why`, `status` (`done|shadow|awaiting_approval|approved|rejected|expired|refused|failed`),
  `task_updated_at` (snapshot: approval is refused as stale when the task changed), `decided_by`,
  `decided_at`, `decision_note`, `expires_at`. Trigger `agent_actions_guard`: the proposal never changes;
  status moves only out of `awaiting_approval`; `task_id` may be filled in when an approved create runs.
- `tasks.source` gains `ai_agent`.

### AI assistant (migration 057)

`assistant_sessions` — one conversation per row: `user_id`, `title` (the first question), `parcel_id`,
`crop_id` (the subject follow-ups inherit), `state` (a guided diagnosis in progress, written only by the
server), `last_message_at`, `archived_at` (deleting archives). `assistant_messages` — one turn: `role`
(`user` / `assistant`), `content`, `lang` (`ur` / `roman_ur` / `en`), `intent`, `intent_confidence`,
`route`, `citations` (snapshots: chunk id, document, title, page, so a rebuilt knowledge base cannot
change what an old answer rested on), `warnings`, `scan_id`, `model`, `prompt_tokens`,
`completion_tokens`, `latency_ms`, `status` (`complete` / `failed`). The daily question allowance is
counted from these rows.

### Still not built

No tables for disease knowledge. See [SRS-COVERAGE.md](SRS-COVERAGE.md).

## `agro_kb` (database `cropsify_agro`) — owned by the agro service

Defined in `cropsify-agro-service/app/tables.py` (SQLAlchemy Core, no ORM).

| Table | Holds |
|---|---|
| `crops` | crop definitions: climate, soil, water, pH, salinity tolerance, duration, input costs |
| `crops_history` | previous versions of a crop row — admin edits are versioned, not destructive |
| `national_zones`, `punjab_zones` | the two agro-ecological zone layers |
| `districts` | 124 districts with **headquarters centroids**, not polygons |
| `zone_districts`, `zone_crops` | zone ↔ district and zone ↔ crop suitability mappings |
| `crop_calendar` | PARC sowing/harvest windows per crop per zone |
| `yield_observations` | official district yields (MNFSR / Punjab CRS, by harvest year) plus province and national rows aggregated from them; read live by the yield stage and used to train the fallback model |
| `market_prices` | price per 40 kg + input cost per acre, from a date. Punjab rows are derived daily from AMIS (`source` = the AMIS label, median FQP across mandis); other rows are admin-entered, and the national seed rows are still **placeholders** |
| `mandi_prices` | raw AMIS.pk quotes: commodity, mandi, day, min / max / FQP in Rs/100 kg, `crop_id` it is pooled into. Unique per source, commodity, mandi and day — a re-import corrects the day (migration 0007) |
| `yield_models` | trained model versions + fitted parameters; one is active |
| `rotation_rules` | which crop should not follow which |
| `kb_audit` | append-only admin write log: action, before, after, `admin_user_id` (from the verified JWT), timestamp |
| `dataset_meta` | dataset version and provenance |

The assistant's `kb_documents` and `kb_chunks` were here until migration 0010 dropped them: they moved to
the assistant service's own database (below).

**Known limitation:** district resolution uses **nearest headquarters point**, not polygon containment —
`districts.json` says so explicitly and `zones.py` attaches a warning to every such resolution. PostGIS is
now installed and the `agro_kb` role's `search_path` includes `public`, so replacing this with
`ST_Contains` over real district polygons is unblocked.

## `assistant_kb` (database `cropsify_assistant`) — owned by the assistant service

Defined in `ml/assistant-service/app/tables.py`; migration `0001` carries the agro service's 0008 and 0009.
All derived data: `scripts/load_knowledge_base.py` loads it from `data/knowledge_base/` on every start.

| Table | Holds |
|---|---|
| `kb_documents` | the AI assistant's sources (M9 FE-4): title, publisher, `country` (search defaults to `PK` and `ZZ`), language, edition, `doc_type`, crops, file `sha256`, pages read vs. `pages_missing` by reason, `skip_reason` for a source left out on purpose |
| `kb_chunks` | searchable passages: `id` `<slug>:<seq>`, page range, section, `lang`, crop ids, content, `content_hash`, `meta`; generated `tsv` (English stemmed, Urdu `simple`, heading weighted) with GIN indexes on `tsv` and `crops`; `embedding` (`real[]`, 384 floats from multilingual-e5-small) and the `embedding_model` that made it |
| `kb_loads` | what each load changed: `action` (`import` / `delete`), `document_slug`, before and after (passage count, file hash), time |

## Conventions

- **UUID primary keys** in `public` (`gen_random_uuid()`); integer keys in `agro_kb` and `assistant_kb`.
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
