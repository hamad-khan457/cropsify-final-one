# SRS coverage

What the SRS (`Cropsify_023_024.pdf`) promises vs. what the repository actually contains.
**Update this file in the same commit as the feature it describes.**

Legend: **Done** — works end to end, API + client · **Partial** — some layers exist, stated in the row ·
**None** — nothing built.

> **Updated:** the app is now wired to the API. Every getter on `AppState` falls back to `SampleData`
> until its first successful load, so a screen still renders before sign-in — but the data behind it is
> real once `bootstrap()` has run. Check the `my*` field beside each getter to see which is which.

## Summary

| Module | Backend | App | Overall |
|---|---|---|---|
| 1. User management & field ops | **Done** | **Partial** | Worker app wired 2026-10-02; no worker photo proof, no i18n/TTS |
| 2. Land portfolio & crop planning | **Done** | **Done** | ✅ calendar + plan generation landed |
| 3. Satellite monitoring & alert agent | **Done** | **Done** | ✅ real Sentinel-2 via Earth Search (no account) or Earth Engine; U-Net replaced by stated statistical checks |
| 4. Manager appointment & supervision | **Done** | **Done** | ✅ |
| 5. Task management & delegation | **Done** | **Done** | ✅ full flow tested end to end 2026-10-18 (`task-flow.test.js`): subtasks given to workers, photo proof viewable by the landowner and replaceable before submission, edit/delete/cancel |
| 6. Plant disease & pest monitoring | **Partial** | **Partial** | Detection wired on-device; treatment steps for all 57 disease classes (bundled table); no treatment history yet |
| 7. Financial overview & expense approval | **Done** | **Partial** | Budgets are set only while assigning/inviting a manager; no standalone budget editor, vendors or CSV export |
| 8. Weather intelligence | **Done** | **Done** | ✅ crop-stage advisory (FAO-56 water balance), hourly spray windows, 2-year history vs yield, manager banner — 2026-10-14 |
| 9. Agentic AI assistant | **Partial** | **Partial** | Briefing (FE-2) done; chat/NLP **[ML GAP]** |
| 10. Web admin panel | **Partial** | — | Users, KB, task + finance oversight, system health done; moderation, config, tickets missing |

**Backend: 19 modules, 134 endpoints, 22 migrations, 390 tests.**
**App: 10 repositories, 11 models, 93 endpoint constants, 49 tests.**

`backend/tests/wire-shape.test.js` asserts the API sends exactly the keys the Dart models read — 37
tests, each naming the file it protects. Nothing else checks that the two halves agree.

**5 of 10 modules are built end to end** (2, 3, 4, 5, 8); modules 1 and 7 lack app screens listed below. The rest carries real ML or data-sourcing risk: the
disease treatment history (M6 — classifier and per-class treatment steps are in; what was
applied and whether it worked is not recorded) and the assistant's NLP (M9). Each is structured so the backend contract, notifications
and task creation land first and the model arrives behind a stub.

## Module 1 — User management & role-based field operations

| FE | Feature | Status | Where / what is missing |
|---|---|---|---|
| 1 | Registration & OTP | **Done** | `auth` module; `pending_registrations`, `otps`, resend limits, lockout. CNIC matches `XXXXX-XXXXXXX-X` (FR1.8), phone matches `03XXXXXXXXX`, password policy enforced |
| 2 | Role-based dashboard | **Done** | Three Flutter shells; role comes from the JWT |
| 3 | Notification preferences | **Done** | `notification_preferences` table + `GET/PUT /users/me/notifications`, read and saved by the settings screen. `push_alerts` and quiet hours gate real phone push (FCM); `email_digest` drives a 7 PM daily summary email; `sms_alerts` sends critical alerts by SMS through Twilio — **implemented, disabled**: needs a paid gateway account, so it logs the text it would send |
| 4 | Profile & account control | **Done** | `/users/me`, password change, `/me/export`, deactivate |
| 5 | Task & subtask management | **Done** | `tasks` module with subtasks, photo proof, submit/approve/reject and an append-only `task_events` trail. Overdue escalation runs on a schedule |
| 6 | Worker registration, attendance, GPS | **Done** | `workers` + `attendance`; check-in is geofenced with `ST_DWithin` against the parcel boundary. `is_within_geofence` is three-state — true / false / **null when it could not be checked**, which is not the same as a failed check. Managers also **hire workers who signed up themselves**: Today → Hire workers lists available workers whose profile area is in the manager's region (own area + parcel locations), search reaches everyone, and hiring links the login (`worker_profiles`, `GET /workers/directory`). Area is set in Edit profile; it is not asked at sign-up yet |
| 7 | Worker performance & feedback | **Done** | `GET/POST /workers/:id/ratings`; attendance and task completion feed the manager's view |
| 8 | Expense recording & budget | **Done** | See Module 7 |
| 9 | Crop monitoring & irrigation planning | **Partial** | Disease scans and the seasonal calendar exist; **no irrigation planning** — weekly NDMI per parcel (M3) now exists to plan against |
| 10 | Weather alerts | **Done** | See Module 8; the manager's Today tab carries the most severe open alert as a banner (FR1.26) |
| 11 | Wage & payment transparency | **Done** | `GET /workers/:id/wages` returns a day-by-day breakdown, not just a total — including days marked outside the geofence, so a disputed figure can be traced to a day |
| 12 | Urdu worker interface + tutorials | **Partial** | Worker screens are written in Urdu, but there is **no i18n layer, no TTS, no voice guidance** (FR1.37, FR5.19). Strings are hardcoded |

## Module 2 — Land portfolio & crop planning

| FE | Feature | Status | Where / what is missing |
|---|---|---|---|
| 1 | GPS land registration + auto area | **Done** | `parcels` + PostGIS `boundary`; area is `ST_Area(::geography)` server-side; `ST_IsValid` rejects crossed boundaries with 422. Satisfies FR2.4–2.8 and ER6/ER7. The map's search is type-ahead over any Pakistani place (`GET /places/search`, Photon/OSM), with recents, pasted coordinates or Google Maps links, and "my location" named by reverse lookup; the picked place pre-fills `location`. **Corrections:** parcel → Details redraws the boundary (area re-measured) and edits name, location, soil, pH, NPK and irrigation (`PATCH /parcels/:id`) |
| 2 | Cultivation history | **Done** | `crop_history`, `POST /parcels/:id/history` |
| 3 | Autonomous crop selection & **seasonal planning agent** | **Done** | Selection: zone (Punjab sub-zone, else national) → season and feasibility → yield (wheat model for wheat with 5+ district harvests, else the 4-year district/province/national average of official MNFSR / CRS yields) → economics × parcel area → ranking, with reasons (`agro/services/`). Accepting on a parcel with no manager saves the plan `awaiting_manager` and asks for one; it starts, with the next fortnight's tasks assigned, when a manager joins. Accepting a plan now generates a dated season via `plan.generator.js` — Rabi windows crossing the new year are handled, a closed sowing window is flagged `missed` rather than silently rolled, and a `{min,max}` range with no typical value takes the midpoint instead of the wettest-year maximum. Until sowing or irrigation starts the landowner can change the crop (`POST /plans/:id/replan`, parcel → Details): the plan is withdrawn, its tasks cancelled, and a fresh recommendation is made from the parcel as it is now |
| 4 | Autonomous crop rotation | **Partial** | `rotation_rules` + `rotation.py` used as a *filter* during ranking. No end-of-season trigger that recommends the next crop unprompted (FR2.14, ER13) |
| 5 | Crop calendar with weather adjustment | **Done** | `GET /plans/calendar` plus a scheduled job that reschedules activities around forecast rain and logs why in `risk_log` |
| 6 | Cost & profit estimates | **Done** | `economics.py`; input-wise cost, yield in maunds, profit/acre |

## Module 3 — Satellite crop monitoring & autonomous alert agent

**Done — on real imagery, verified 2026-10-07.** The `poll_satellite` job (every 6 h, each parcel weekly)
runs the whole agent with no landowner in the loop (BO-10):

```
1 boundary from PostGIS → 2 trim the edges 5 m inwards → 3 NDVI + NDMI per 10 m pixel (cloud-masked)
→ 4 remove healthy pixels (NDVI ≥ 0.40) → 5 DBSCAN model: zones + centroids
→ 6 compare with the rest of the field and the last pass → 7 risk_log + investigation task for the manager
```

Steps 1–2 and 7 live in `satellite.strategy.js`, shared by the job and by `npm run satellite:run` (a dry
run that prints every step for a parcel; `--save` stores it). Steps 3–6 — fetching the imagery, NDVI/NDMI,
removing healthy pixels, the DBSCAN model (`dbscan-py-v1`, recorded on every zone) and the comparison —
run in the satellite microservice `ml/satellite-service` as `POST /api/v1/analyse`, since the SRS asks for
ML services to be microservice-based. It is tested there against PostGIS `ST_ClusterDBSCAN`,
`ST_Transform` and `ST_SquareGrid`. There is no local fallback, so a zone's `model_version` is always the
model that actually drew it; an unreachable service marks the parcel `retry` instead.

| FE / ref | Feature | Status | Where / what is missing |
|---|---|---|---|
| FR3.1, ER8 | Weekly NDVI/NDMI per parcel | **Done** | `ml/satellite-service`: `earthsearch.py` (public Element 84 catalogue, no account) or `gee.py` (Earth Engine, when configured — [SATELLITE-SETUP.md](SATELLITE-SETUP.md)). Cloudy passes are stored as `cloudy`, never clustered |
| FR3.2, ER9 | Stressed-zone clustering | **Done** | `ml/satellite-service` `dbscan.py`, DBSCAN in the parcel's UTM zone (eps 15 m, 4 pixels); zones under 0.1 ha dropped (LI-8). Edge pixels within 5 m of the boundary are trimmed first |
| FR3.3 | Zone detail: area, drop, cause, action | **Done** | `GET /satellite/zones/:id`; cause from NDVI/NDMI rules — water stress, rapid decline, weak growth — stated as *likely*, not a diagnosis |
| FR3.4 | Health map + task badge | **Done** | `health_map_screen.dart` draws the real pixels and zone outlines; the badge shows only a task that exists |
| FR3.5 | Risk Log | **Done** | Satellite risks file through `risk.service`; a persisting patch joins its open entry rather than raising a second task |
| ER10 | U-Net confirmation | **Divergence** | No labelled dataset to train one. Statistical checks instead (contrast with the rest of the parcel, or a ≥ 20% drop since the last pass), with the reason stored — see [ARCHITECTURE.md](ARCHITECTURE.md#deliberate-divergences-from-the-srs) |
| NFR-P3 | Retry failed parcels within 24 h | **Done** | `satellite_parcel_status`; retried after 6 h. A failed run is shown to the user as a limitation |
| FE-4 | Navigate to the zone | **Partial** | Coordinates + a Google Maps link in the task and on the map; the app copies the link (no `url_launcher`) |

**Verified on live data:** a 4.2 ha field near Faisalabad (31.42 N, 73.08 E) — three real passes
(26 Sep, 1 Oct, 6 Oct 2026), 425 clear pixels each, NDVI mean 0.07. A bare post-harvest field: one zone
covering the whole parcel, correctly **not** confirmed, so no task was raised. ~80 s per pass over the
dev machine's link to the AWS bucket.

**Limits that remain:** Earth Search reads 5 parcels per wake-up, ~20 new parcels a day. The confirmation thresholds are
untuned against ground truth — they are the SRS's NDVI bands plus two stated rules.

## Module 4 — Manager appointment & supervision

**Done.** `parcel_managers` with three permission levels (`view_only` / `standard` / `full`), search,
email invitations (single-use token, returned exactly once), assignment, removal and performance scoring.
One manager per parcel (a manager may run several), enforced by a unique index; the assign sheet offers
"Replace …" when the chosen parcel already has one.

**Manager salary (beyond the SRS):** monthly salary from an admin-published area-band scale applied to the
parcel's measured area, adjustable by the landowner with a reason; earned/paid/owed computed server-side;
payments recorded (with optional receipt photo) and voidable, never deleted; a manager owed money cannot be
removed or replaced — "Pay & remove" settles and removes in one transaction. App: parcel → Manager →
`parcel_manager_screen.dart` (salary, owed, payments, recent tasks, reviews, removal); managers see
`my_pay_screen.dart` from their Ledger tab; admin edits the scale at `web/src/pages/ManagerSalaryScale.jsx`.
Payments are records of money handed over, not transfers.

In the app, `managers_screen.dart` is one directory of every manager (search by name, speciality or exact
email), with the landowner's own hires marked "Hired" in the same list rather than kept apart.
`manager_profile_screen.dart` reads `GET /managers/:id` and carries the Assign button. Assigning and
inviting both require the **parcel's budget** (`budgetPkr`), which sets the parcel's live season budget —
the first app UI that sets a budget at all. Invitations take an optional mobile number. The invitation
email stays a short note with a "View invitation" button; the `/invite/:token` page it opens carries the
detail — the parcel's boundary drawn from PostGIS, its location, area and live budget, the landowner, a
Google Maps link, an inactive download button until `APP_DOWNLOAD_URL` is set, and the three
registration steps.

**In-app messaging** follows the same chain: landowner ↔ manager and manager ↔ worker (never landowner ↔
worker), per parcel, text and **voice messages** (recorded in the app as .m4a, stored as `voice_message`
attachments, playable only by the other participant). "New message" lists exactly the people the server
allows (`GET /messages/contacts`); conversations refresh every few seconds while open and arrive as push
notifications that open the thread.

`parcels/parcel.access.js` is the single authority every parcel-scoped module asks — one place to read,
one place to get right. A stranger gets **404, never 403**, because a 403 confirms the parcel exists and
belongs to someone. Manager performance reports its own `scoreBasis`: a score computed from four tasks
says so rather than presenting itself as a judgement, and an unscored manager is not a failing one.

## Module 5 — Task management & delegation

**Done.** `tasks`, `subtasks`, `task_events` (append-only), photo proof via `attachments`, priority,
due dates, recurrence, submit → review → approve/reject with a reason, and scheduled overdue escalation.

**2026-10-18 — the flow, fixed and tested end to end** (`backend/tests/task-flow.test.js`, 14 steps):
- A manager could not submit a landowner's task: `pending → pending_review` was refused and the app has no
  start button. Submitting now starts a `pending`/`needs_redo` task first, in the log.
- The landowner could not open the manager's proof photos (or expense receipts): the attachment rule only
  admitted the uploader, and the review screen drew placeholder squares. `task_proof` and
  `expense_receipt` are now visible to anyone with access to the linked task / expense's parcel, and the
  review screen shows the real photos (tap for full size), each job with its worker, and the history.
- Manager: give each subtask to a worker of the parcel (in the new-subtask dialog or from the row's chip);
  remove/replace own photos until submitted. A subtask can no longer be given to someone outside the parcel.
- Landowner: Tasks tab is All · Assigned · Review · Closed; edit a task still with the manager (manager
  notified); delete it while no work is recorded, otherwise cancel it (history kept).
- A worker registered by phone before signing up is linked to their login at sign-up or sign-in.

This was the critical-path blocker: every agentic loop in the SRS ends in "create a task and assign it to
the responsible manager" — ER10 (satellite anomaly), ER27 (high-severity disease), ER33 (risk agent),
FR5.5 (calendar suggestion). Those paths now have somewhere to terminate; M3 and M9 still lack the agent
that would walk them.

## Module 6 — Plant disease & pest monitoring

| FE | Feature | Status | Where / what is missing |
|---|---|---|---|
| 1 | Image-based detection | **Done** | On-device TFLite (`lib/data/ml/disease_detection_service.dart`), 67 classes over 10 crops. `crop_scan_screen.dart` captures, classifies and records via `POST /scan/predict`. No photo leaves the phone |
| 2 | Detailed diagnostics | **None** | No disease knowledge base. `agro_kb` covers crops/zones/calendar, not diseases or pests. The scan screen says so rather than inventing a diagnosis |
| 3 | Treatment recommendations | **Partial** | The scan screen shows step-by-step treatment (symptoms, threshold, cultural, biological, chemical) from `ml/knowledge/crop_pest_disease_control.csv`, built into `cropsify/assets/ml/treatments.json` by `ml/knowledge/build_treatments.py`. All 57 disease classes are mapped to a crop-specific entry: PD rows from the KP/Punjab portal data, GAP001–GAP023 written for the classes the portal did not cover. A class removed from the mapping shows no guidance rather than a guess. The task created from a scan carries the steps |
| 4 | Safety & IPM | **Partial** | Steps run cultural → biological → chemical, and the chemical step carries the registered-products / label-dose / PHI warning. No PPE or re-entry guidance |
| 5 | Detection & treatment history | **Partial** | `scans` table + `GET /scan/history` store every detection with its top-5 and crop. No treatment record, no before/after, no effectiveness rating |
| 6 | Preventive recommendations | **None** | |
| FR6.6, ER26 | Low-confidence handling | **Done** | Below 60% (`ScanResultModel.lowConfidenceBelow`) the result is labelled uncertain, treatment and the treatment task are withheld, and the screen offers a tap-to-call to the Punjab Agriculture helpline (0800-17000) |

**Accuracy is stated, not hidden.** `label.json` reports 75.1% field accuracy across all 67 classes and
90.3% when the crop is given, so the screen asks for the crop and prints both numbers. Crop conditioning
renormalises within one crop's classes, which can make a wrong answer look certain — when the
unconstrained model favours a *different* crop the result says so
(`ScanResultModel.openTopCrop`) instead of showing a confident 95%.

## Module 7 — Financial overview & expense approval

**Done.** `finance` module: budgets per parcel and season, vendors, expense submission with a mandatory
receipt attachment, approve/reject with a reason, duplicate detection on submission, budget-threshold
warning on approval (409 with the figures, so the landowner confirms deliberately), `GET /finance/summary`
and `GET /finance/export` (CSV). Spend and utilisation are server-derived — a client never states how much
of a budget is gone. `expense_screen.dart`, `add_expense_screen.dart`, `parcel_budget_screen.dart` and
`finance_tab.dart` read the API.

## Module 8 — Weather intelligence & advisory

**Done — completed 2026-10-14.** `weather` module: a polled provider client, stored current/forecast
readings per parcel, alerts with acknowledgement, spray windows, crop advisory and history. A scheduled
job reschedules calendar activities around forecast rain and raises risk-log entries. The provider is
Open-Meteo (no key); a parcel whose reading is over 30 minutes old is fetched afresh when its screen
opens. `weather_screen.dart` shows one parcel at a time with a switcher row of every parcel, labels a
stale reading as stale, and has no sample-data fallback.

| FE / ref | Feature | Status | Where / how |
|---|---|---|---|
| FE-1, FR8.1/8.2/8.7, ER28 | Current weather + forecast per parcel | **Done** | Polled every 30 min for the boundary centroid. **7 days** — meets "7 to 14"; days 8–14 deliberately not shown (poor forecast skill = false precision) |
| FE-2, FR8.3/8.8, ER29 | Extreme alerts, push, acknowledgement | **Done** | Alerts on a planted parcel lead with a **crop- and stage-specific** action (`protectionFor`), which is also the push body |
| FE-3, FR8.6 | Two years of history + crop performance | **Done** | `weather_history_screen.dart`: 30 d / 3 m / 1 y / 2 y, monthly rain, *this season vs the last two* (% rain difference), each recorded season's rain and temperature beside its yield. Backfilled from the Open-Meteo archive (`backfill_weather_history`, `npm run weather:backfill`) |
| FE-4, FR8.5, ER30 | Calendar sync | **Done** | `plan.jobs.rescheduleForWeather`; the weather screen lists every moved activity, old → new date, with the reason |
| FE-5, FR8.4/8.9 | Crop-stage advisory | **Done** | `weather.advisory.js`: 3–5 items, each with its basis. Irrigation from an FAO-56 water balance (ET0 × Kc for the stage vs p × soil water × root depth); heat/cold at the crop's own limits; disease-weather watch; planned spray/sowing/fertiliser/harvest checked against the forecast. General advice, labelled, without a plan |
| FR8.10 | Spray windows | **Done — more accurate** | Rated from **hourly** wind and rain chance: best run of ≥ 2 calm, dry hours ("Best 06:00–11:00"), downgraded to caution when rain follows within 2 h. The daily max-wind rule (fallback) marked most days unsafe |
| FR8.11 | Multi-parcel switching | **Done** | |
| FR1.26, UI-7 | Manager dashboard weather banner | **Done** | `manager_today_tab.dart`: most severe open alert across the manager's parcels, tap → that parcel's weather, hidden for the session only |

Divergence: the SRS names OpenWeatherMap; Open-Meteo is used (free, no key, Pakistan-time daily figures,
FAO ET0 and a free archive). It is the third-party weather API FR8.1 asks for.

## Module 9 — Agentic AI assistant

**Partial.** The daily briefing (FE-2) and the risk agent are built: `daily_briefings` and `risk_log`
tables, a scheduled job that composes a morning briefing per landowner, and `GET /dashboard/briefing`.
**[ML GAP]** No NLP model, no retrieval layer and no chat persistence, so `ai_chat_screen.dart` and
`advisor_tab.dart` are still sample data.

The PARC-derived knowledge base the assistant is meant to retrieve from (FR9.6) partly exists in
`agro_kb` — crops, calendars, zones — which is a usable starting corpus.

## Module 10 — Web admin panel

| FE | Feature | Status | Where / what is missing |
|---|---|---|---|
| 1 | User management | **Done** | `admin` module + `Users.jsx`; search, filter, pagination. Suspend/reactivate needs a reason, which is emailed to the user and kept in the audit log (FR10.7) |
| 2 | Content moderation | **None** | |
| 3 | System configuration | **None** | No API-key/feature-flag panel |
| 4 | Knowledge base management | **Done** | `agro-admin` proxy + `KnowledgeBase.jsx`, `TrainingData.jsx`, `MarketPrices.jsx`, `CropPipeline.jsx`. Versioning and `kb_audit` are in place (satisfies NFR-S5 for this surface) |
| 5 | Platform analytics | **Done** | `admin.service.getStats()` + `Dashboard.jsx`, plus `SystemHealth.jsx` reading real `job_runs` rows (FR10.2) — a job whose last run is older than twice its interval is called stale, and one that never ran says so |
| 6 | Task workflow insights | **Done** | `GET /admin/insights/tasks` + `TaskInsights.jsx`. Breaks work down by what raised it, so the agentic claim is falsifiable rather than asserted |
| 7 | Financial oversight | **Done** | `GET /admin/insights/finance` + `FinancialOversight.jsx`. Read-only by design — approval stays with the landowner |
| 8 | Support & help | **Done** (except announcements) | `support` module + migration 030. App: Menu → Help & support — role-specific searchable FAQs (Urdu for workers), requests as a conversation with automatic phone diagnostics and an optional photo, call / email via `url_launcher`, rating once resolved. Panel: `Support.jsx` — queue by priority, reply (push + email copy), resolve, FAQ editor. Priority comes from the chosen topic, raised by urgent words (FR10.11 asked for keywords only). Announcements (FR10.14) not built |
| 9 | Data export & scheduled reports | **Partial** | Per-user export exists on the app side; no admin CSV/PDF export or scheduling |

## App wiring — corrected 2026-10-02

An audit found the manager and worker sides of the app far less wired than this file claimed. Fixed:

- **Worker record.** `GET /workers` returned `[]` to a worker (parcel access covers owners and
  managers only), so the worker app never loaded attendance or wages and GPS check-in never reached
  the server. A worker now gets their own record; registering a worker by phone links their login.
- **Manager tasks and ledger** rendered `SampleData` permanently. They now read the server lists.
  On a real task the manager attaches photo proof and submits to the landowner; the old "Approve
  work" button, which only changed the phone, is gone — approval is the landowner's alone.
- **Worker jobs** were sample-only. `GET /tasks/subtasks/mine` lists them; a worker marks one done.
- **Add worker**, **subtask add/tick/remove**, **notification switches** and **"Sync now"** now
  reach the server. Delete on a real task or expense is no longer offered: neither has a delete
  route, by design.
- Manager **Today** KPIs and the ledger's budget bar are computed from server data, not fixed text.
- A failed load after sign-in now shows a banner instead of silently falling back to sample data.

Still not wired: worker photo proof (needs an upload a worker may make without parcel access),
budgets/vendors/export screens, and the AI chat. **Help & support is now real** (see Module 10 row 8). **Billing & plan is now real (beyond the SRS)**: Free /
Pro with limits the server enforces (402 `PLAN_LIMIT`), Pro bought one prepaid month at a time through
**Safepay's hosted checkout** (sandbox; card typed on Safepay's page), renewal reminders, admin grant
from the web panel — see [BILLING-SETUP.md](BILLING-SETUP.md). **Security & devices is now real**: every phone
logged in to the account with model, city and login time, log out one or all others (immediate), real
sign-out sheet.

## Cross-cutting gaps

| Item | SRS ref | Status |
|---|---|---|
| Push notifications (FCM) | SI-6, CI-6, most ER rows | **Done.** `notify()` → FCM to every registered phone (`device_tokens`), urgent/general Android channels, taps open the matching screen. Firebase project configured ([PUSH-SETUP.md](PUSH-SETUP.md)): app (`google-services.json`) and backend key on the same project; verified 2026-10-18 — Google issues the key a token, FCM accepts a dry-run send, and the registered Android phone's token validates. iOS configured, unverified (needs a Mac, APNs key and `GoogleService-Info.plist`) |
| Firebase Auth / Storage / Realtime DB | OE-7, SI-6 | **Deliberately not used** for auth — see [ARCHITECTURE.md](ARCHITECTURE.md#deliberate-divergences-from-the-srs). Storage still needed for photo proof and receipts |
| File/photo upload | FR5.14, FR5.20, FR7.12, CI-4 | **Done.** `attachments` module stores task proof and expense receipts with GPS metadata, on a local volume by default or in an S3 bucket with `STORAGE_DRIVER=s3` ([STORAGE-SETUP.md](STORAGE-SETUP.md)) |
| Urdu i18n + TTS/STT | CON-5, FR1.37, FR5.19, FR9.2 | **None.** Urdu strings are hardcoded, no localisation layer |
| Live market prices (PASSCO) | FR2.10, ER13 | **Partial.** No public PASSCO API exists; AMIS.pk (Punjab mandis) is scraped every 6 h into `mandi_prices`, and each crop's Punjab price is the median FQP that day (18 of 21 crops). App screen `market_prices_screen.dart` shows the price, its status and every mandi's quote. Not covered: other provinces (national placeholder until an admin enters one), sugarcane/berseem/soybean, harvest-time price forecasting, input costs (still admin figures) |
| AES-256 at-rest encryption | NFR-S3 | **Done for CNIC.** AES-256-GCM per value with a keyed lookup hash (migration 040, `pii.utils.js`); the API refuses to start without `PII_ENCRYPTION_KEY`. Admin CNIC search is exact-match only. Phone stays plaintext — it is the login identifier and the key for worker/invite matching. Passwords are bcrypt-hashed |
| Offline caching for workers | OE-9, FR5.22 | **Done, and wider.** Every role's screens show the last-synced data offline (read cache in `ApiService.authGet`, per user, wiped on sign-out) with an "Offline · data from 2 h ago" banner. Field work queues on the phone (`data/offline/outbox.dart`) and syncs automatically: worker check-in/out (phone's time, bounded 48 h, marked `recorded_offline`), job ticks, proof photos, task submit, expenses with receipts, text and voice messages. Retries are safe (`Idempotency-Key`). Landowner approvals stay online-only |
| Admin action audit log | NFR-S5 | **Done for admin actions.** `admin_audit_log` (migration 039) records suspensions, plan grants and salary-scale publishes with admin, target, reason and detail; a trigger makes it append-only at the database. Panel: `AuditLog.jsx`. Knowledge-base edits stay in `kb_audit`. Landowner/manager edits to financial tables are not audited beyond their own append-only histories |

## What to build next

Ordered by what unblocks the most, not by SRS number. Rationale in [GOAL.md](GOAL.md#build-order).

1. **Tasks & delegation (M5)** — unblocks M3, M6, M9 and half of M10
2. **Managers & workers (M4, M1 FE-6/7)** — gives tasks an assignee
3. **Attendance & wages (M1 FE-6/11)** — the geofence can use the PostGIS boundary already built
4. **Expenses & budgets (M7)** — needs file upload, which tasks also need
5. **Weather (M8)** — cheapest external integration, feeds advisories
6. ~~Wire the disease model (M6 FE-1)~~ — **done.** Treatment steps are in for all 57 disease classes (FE-2/3); what remains is treatment history (FE-4)
7. ~~Satellite pipeline (M3)~~ — **done** on real Sentinel-2; the one divergence (no U-Net) is stated in ARCHITECTURE.md
8. **AI assistant (M9)** — retrieval over data that must exist first
