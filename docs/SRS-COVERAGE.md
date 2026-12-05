# SRS coverage

What the SRS (`Cropsify_023_024.pdf`) promises vs. what the repository actually contains.
**Update this file in the same commit as the feature it describes.**

Legend: **Done** — works end to end, API + client · **Partial** — some layers exist, stated in the row ·
**None** — nothing built.

> **Updated:** the app is now wired to the API. Every getter on `AppState` falls back to `SampleData`
> until its first successful load, so a screen still renders before sign-in — but the data behind it is
> real once `bootstrap()` has run. Check the `my*` field beside each getter to see which is which.

## Architecture (SI-5, AI Microservices Layer)

**Done.** The three AI microservices the SRS names are separate services behind the Node API gateway:
agro (crop recommendation, `cropsify-agro-service`), satellite (`ml/satellite-service`) and the NLP
assistant (`ml/assistant-service`). Each has its own container, dependencies, tests and CI workflow; the
agro and assistant services each own a database (`cropsify_agro`, `cropsify_assistant`) on the one
PostgreSQL server, reached only with their own role. Calls carry a service token and an `X-Request-ID`
and go through a circuit breaker. Stated divergences: one database server, not three (a cost decision;
the databases are already separate), and the language model is a hosted one through OpenRouter by
default, with a self-hosted Ollama container as an option.

## Summary

| Module | Backend | App | Overall |
|---|---|---|---|
| 1. User management & field ops | **Done** | **Partial** | Worker app wired 2026-10-02; Urdu i18n + read-aloud 2026-10-23; worker steps + GPS photo proof 2026-10-23; no tutorials or voice input |
| 2. Land portfolio & crop planning | **Done** | **Done** | ✅ calendar + plan generation landed |
| 3. Satellite monitoring & alert agent | **Done** | **Done** | ✅ real Sentinel-2 via Earth Search (no account) or Earth Engine; U-Net replaced by stated statistical checks |
| 4. Manager appointment & supervision | **Done** | **Done** | ✅ |
| 5. Task management & delegation | **Done** | **Done** | ✅ full flow tested end to end 2026-10-18 (`task-flow.test.js`): subtasks given to workers, photo proof viewable by the landowner and replaceable before submission, edit/delete/cancel |
| 6. Plant disease & pest monitoring | **Partial** | **Partial** | Detection, diagnosis, treatment steps, treatment record + follow-up, recurrence and prevention are in; a sourced dose (Punjab plans / AARI) for 26 of 57 classes, the rest "follow the label" |
| 7. Financial overview & expense approval | **Done** | **Done** | Budgets (editor), expense approval, P&L per crop cycle, vendors with delivery record, CSV/PDF export with a summary by parcel and category |
| 8. Weather intelligence | **Done** | **Done** | ✅ crop-stage advisory (FAO-56 water balance), hourly spray windows, 2-year history vs yield, manager banner — 2026-10-14 |
| 9. Agentic AI assistant | **Done** | **Done** | Chat with a trained intent/language classifier (FE-1), briefing (FE-2), farm figures (FE-3, FE-7), hybrid cited knowledge base of 42 sources (FE-4), guided diagnosis for 7 crops (FE-5), risk agent (FE-6). Its own microservice, `ml/assistant-service`. Needs an `OPENROUTER_API_KEY` (or the optional self-hosted Ollama) to answer |
| 10. Web admin panel | **Done** | — | Users, KB, task + finance oversight, system health, support, moderation, system settings, announcements, export & scheduled reports |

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
| 7 | Worker performance & feedback | **Done** — 2026-11-29 | Worker detail screen (manager): rate 1–5 stars with feedback and recommended training (fixed topics + note), past feedback, and the month-by-month trend of rating, attendance and jobs (`GET /workers/:id/performance`). The screen used to save nothing and show a fixed attendance strip |
| 8 | Expense recording & budget | **Done** | See Module 7 |
| 9 | Crop monitoring & irrigation planning | **Done** — 2026-10-23 | `GET /weather/parcels/:id/irrigation` (`weather.irrigation.js`): the FAO-56 water balance carried through the 7-day forecast to the day the root zone runs short, with the amount (net, gross by application efficiency for the parcel's water source, volume from the measured area). Holds for rain, says `short` on a rainfed parcel, stops 14 days before harvest, sets each calendar watering against the plan (keep / move / can wait / did it happen?), and cross-checks the latest satellite NDMI, flagging a disagreement. `POST …/irrigation/schedule` puts the watering on the season's calendar as the manager's task — moving the calendar's own nearby watering rather than adding a second. `irrigation_screen.dart` reads it (no sample data). Limits stated in the response: soil type and water source assumed when unset, canal turns (warabandi) not modelled, no soil-moisture sensor |
| 10 | Weather alerts | **Done** | See Module 8; the manager's Today tab carries the most severe open alert as a banner (FR1.26) |
| 11 | Wage & payment transparency | **Done** | `GET /workers/:id/wages` returns a day-by-day breakdown, not just a total — including days marked outside the geofence, so a disputed figure can be traced to a day |
| 12 | Urdu worker interface + help | **Done** | Urdu i18n layer (`lib/l10n/*.arb`, gen-l10n): workers open in Urdu by default (FR1.34), the choice is kept on the account (`users.lang`), RTL from the locale, and the server answers worker paths in Urdu via `Accept-Language`. Read aloud via the phone's own voice (`flutter_tts`, FR1.37, FR5.19): a listen button on every worker tab and on each step of a job; a phone with no Urdu voice is told how to install one, never read to in English. Task status and type icons (NFR-U4). Urdu Help: Menu → Help & support, role-specific searchable FAQs in Urdu for workers (M10 FE-8). Beyond what FE-12 asks: no video tutorials, no speech-to-text input |

## Module 2 — Land portfolio & crop planning

| FE | Feature | Status | Where / what is missing |
|---|---|---|---|
| 1 | GPS land registration + auto area | **Done** | `parcels` + PostGIS `boundary`; area is `ST_Area(::geography)` server-side; `ST_IsValid` rejects crossed boundaries with 422. Satisfies FR2.4–2.8 and ER6/ER7. The map's search is type-ahead over any Pakistani place (`GET /places/search`, Photon/OSM), with recents, pasted coordinates or Google Maps links, and "my location" named by reverse lookup; the picked place pre-fills `location`. **Corrections:** parcel → Details redraws the boundary (area re-measured) and edits name, location, soil, pH, NPK and irrigation (`PATCH /parcels/:id`) |
| 2 | Cultivation history | **Done** | `crop_history`, `POST /parcels/:id/history` |
| 3 | Autonomous crop selection & **seasonal planning agent** | **Done** | Selection: zone (Punjab sub-zone, else national) → season and feasibility → yield (wheat model for wheat with 5+ district harvests, else the 4-year district/province/national average of official MNFSR / CRS yields) → economics × parcel area → ranking, with reasons (`agro/services/`). Accepting on a parcel with no manager saves the plan `awaiting_manager` and asks for one; it starts, with the next fortnight's tasks assigned, when a manager joins. Accepting a plan now generates a dated season via `plan.generator.js` — Rabi windows crossing the new year are handled, a closed sowing window is flagged `missed` rather than silently rolled, and a `{min,max}` range with no typical value takes the midpoint instead of the wettest-year maximum. Until sowing or irrigation starts the landowner can change the crop (`POST /plans/:id/replan`, parcel → Details): the plan is withdrawn, its tasks cancelled, and a fresh recommendation is made from the parcel as it is now |
| 4 | Autonomous crop rotation | **Done** — 2026-10-23 | When a season ends — the landowner completes it, or the `close_finished_seasons` job finds the harvest marked done or 14 days past its date — the crop goes into `crop_history`, and the pipeline runs unasked (`crop_recommendations.trigger = 'season_end'`, migration 055) with that crop as the newest `previous_crops`, so `rotation_rules` (blocked / discouraged / beneficial) rank the next crop; profit uses the day's prices. A `crop_suggestion` push opens the suggestion as stored; parcel → Overview shows "Next crop suggested". Never accepted on its own (FR2.14). Failed suggestions retried for 30 days; one per season. "Soil recovery" is the rotation rules — NPK is deliberately not a pipeline input; "market trends" is the current price, not a forecast |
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
| FE-3 (end) | Field photo → disease module | **Done** — 2026-12-03 | A satellite task's "Scan this zone for disease" (`manager_task_detail_screen.dart`) opens the scan with the task; `POST /scan/predict { taskId }` files the scan on it (`scans.task_id`) and writes what the model saw on the task's history (`zone_scanned`). A confident disease raises its own treatment task (ER27, below) |
| FR3.5 (resolution) | Was the fix real? | **Done** — 2026-12-03 | Recovery agent (`agents.verify.js`, job `verify_satellite_recoveries`): a satellite risk resolved, or whose task was approved, is judged on the first clear pass after — `recovered` (patch NDVI ≥ 0.40, or within 0.05 of the rest of the field) closes it by the system; `not_recovered` tells the landowner and sends the manager back; `unreadable` with < 4 clear pixels or no crop on the calendar. One append-only verdict per risk (`satellite_verifications`) |
| FE-4 | Navigate to the zone | **Done** — 2026-10-23 | The zone and its task carry a Google Maps **directions** link (`/maps/dir/?api=1&destination=…`, turn-by-turn from the phone); the map, the manager's task and the landowner's review open it in the Maps app via `url_launcher`, copying it only when no app can. A worker handed a job from the task gets the link too (`navigate_url` on `/tasks/subtasks/mine`, server-derived) and a "Get directions" button |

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
Payments are records of money handed over, or — **through Cropsify (sandbox)** — a real flow: the
landowner pays Cropsify on Safepay's checkout and Cropsify pays the manager out to the Easypaisa /
JazzCash / Raast / bank account they set in Payout details (`payout_account_screen.dart`), with retries,
issues raised to the admin (`web/src/pages/Payouts.jsx`: retry, pay by hand with a reference and slip,
close), and the manager confirming receipt. Expenses a manager paid from their own pocket are owed back
once approved and paid in the same flow. Migration 062; module `backend/src/modules/payouts/`.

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
Task performance report (FE-9): Tasks tab → Report (`task_report_screen.dart`, `GET /tasks/reports`) shows
completion rate, turnaround, overdue and escalated work, recurring tasks that keep running late, and who
raised the work (you, the manager, or an agent), per parcel or for all.

Comments (FE-3): each task has a landowner–manager comment thread (`task_comments`, task review and
manager task detail), notified to the other party and moderated like messages.

Templates (FE-6), 2026-11-29: New Task → **Use a template** fills the title, instructions, definition of
done and priority from one the user saved; **Save as template** keeps the current form
(`GET/POST/DELETE /tasks/templates`, each user's own). Recurrence (daily / weekly / monthly) was already in
the same form. Not built: applying one template to several parcels at once, so FE-6 is **Partial**.

**Left out by decision (2026-11-29):** a PDF/CSV export of the task report (FE-9), multi-parcel template
apply (FE-6), and a date filter on the manager dashboard, which filters by parcel (M4 FE-3).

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

**2026-10-23 — the worker's side** (FR5.18, FR5.20, FR5.21, FR5.22; `backend/tests/worker-job-completion.test.js`,
migration 056, `worker_task_detail_screen.dart`):
- **Steps unlock in order.** The server splits a job's details into steps and serves them; step *n* is
  refused (409 `STEP_LOCKED`) until *n−1* is ticked. The screen shows ticked, current (with its Done
  button) and locked steps, each still with its listen button.
- **The worker's GPS photo on the final step.** Camera opens only after the last step; the photo is
  compressed on the phone, refused without a GPS fix, checked against the parcel boundary, and becomes the
  task's proof — the landowner can open it, the manager cannot remove it.
- **Complete only after both.** The worker's "Mark done" is disabled until then, and the server refuses it
  anyway (422 on `steps` / `proof`). The manager is notified (`job_completed`) with the worker's name, the
  time and the task; a photo taken off the parcel is called out.
- **Offline.** Ticked steps and the photo queue on the phone with the time and place they happened, and
  sync in order before the "done" that follows them.

This was the critical-path blocker: every agentic loop in the SRS ends in "create a task and assign it to
the responsible manager" — ER10 (satellite anomaly), ER27 (high-severity disease), ER33 (risk agent),
FR5.5 (calendar suggestion). Those paths now have somewhere to terminate; M3 and M9 still lack the agent
that would walk them.

## Module 6 — Plant disease & pest monitoring

| FE | Feature | Status | Where / what is missing |
|---|---|---|---|
| 1 | Image-based detection | **Done** | On-device TFLite (`lib/data/ml/disease_detection_service.dart`), 67 classes over 10 crops. `crop_scan_screen.dart` captures, classifies and records via `POST /scan/predict`. No photo leaves the phone |
| 2 | Detailed diagnostics | **Partial** | The bundled table now carries `affected_parts`, `spread` and `favourable_conditions` for all 57 classes, shown as the scan screen's Diagnosis section. No visual reference images: none were found under a licence that allows bundling, so they are left out |
| 3 | Treatment recommendations | **Partial** | The scan screen shows step-by-step treatment (symptoms, threshold, cultural, biological, chemical) from `ml/knowledge/crop_pest_disease_control.csv`, built into `cropsify/assets/ml/treatments.json` by `ml/knowledge/build_treatments.py`. All 57 disease classes are mapped to a crop-specific entry: PD rows from the KP/Punjab portal data, GAP001–GAP023 written for the classes the portal did not cover. A class removed from the mapping shows no guidance rather than a guess. The task created from a scan carries the steps |
| 4 | Safety & IPM | **Partial** | Steps run cultural → biological → chemical; the chemical step carries the registered-products warning, application method and timing, and a Safety card gives PPE, re-entry and PHI. **Doses are sourced for 26 of 57 classes, PHI for 4 (rice), re-entry for none**: figures come from the Punjab Agriculture Dept production plans and AARI FAQs (`ml/knowledge/disease_data_to_research.csv` records the page for each); `build_treatments.py` drops any figure without a `dose_source_url` and any dose without a `dose_unit` (per acre, per litre of spray or dip, per kg of seed), and the app states the unit when it is not per acre. The rest say "follow the label": mango and citrus have no Punjab plan, and the plans name no product for several fungal diseases (FR6.4 partial) |
| 5 | Detection & treatment history | **Done** | `scan_treatments` + `scan_followups` (migration 049, append-only at the DB). `POST /scan/:id/treatments`, `POST /scan/treatments/:id/follow-up` (1–5 rating, optional re-scan, opt-in photo), `GET /scan/history?parcelId=` returns the chain. A task raised from a scan is `source='disease'`; submitting it asks what was applied, and the daily `rescan_after_treatment` job raises a re-scan task 7–10 days on. `GET /scan/insights` gives "seen in 3 of the last 4 Rabi seasons" from stored scans. App: `scan_history_screen.dart`, parcel detail's Disease record |
| 6 | Preventive recommendations | **Done** | `GET /scan/prevention`: the table's `prevention` steps for each disease seen on the parcel, plus the agro service's same-crop rotation rule when it recurs, each item with the history fact behind it. Empty history → nothing |
| ER27 | High-severity diagnosis → urgent alert + treatment task | **Done** — 2026-12-03 | Disease response agent (`agents.disease.js`), run as the scan is saved: a `danger` scan on a parcel at or above the low-confidence threshold, with no crop mismatch, logs a `disease` risk, gives the manager a `Treat <disease>` task linked to the scan, and sends the landowner an urgent `disease_detected`. One open entry per disease per parcel; the scan screen hides its own "Create treatment task" once the agent has raised one. "Danger" is the phone's keyword rule (blight, rot, rust…), stated as such |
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

**Financial analytics (FE-4), 2026-11-29:** Finance → Profit & loss (`profit_loss_screen.dart`,
`GET /finance/crop-cycles`): each crop cycle's costs (approved expenses from 30 days before sowing to 15
after harvest, by category), revenue from recorded harvest sales (`harvest_sales`, "Record sale") or,
before any sale, the plan's projection labelled *projected*, profit and profit per acre; and cost per acre
across parcels. **Vendors (FE-5):** a manager answers "Delivered on time?" on a vendor expense; the vendor
screen shows the on-time rate, rejected and duplicate shares, and price spread per category.

**Export (FE-6), done:** Finance → "Email me this report" (landowner) sends the CSV, or a PDF, of the full
transaction log for a parcel and season, ending with a **summary by parcel and category** (count, approved,
pending, rejected), built from the same rows so it always adds up (`GET /finance/export`,
`POST /finance/export/email`).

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
| FE-5 ("sends") | Acting on the advisory unasked | **Done** — 2026-12-03 | Two daily agents. Irrigation (`agents.irrigation.js`): a shortfall ≤ 2 days out goes on the calendar as the manager's watering task through the same rules as the schedule button; never on a rainfed parcel; a wet satellite canopy on an "irrigate" day asks for a soil check instead. Disease early warning (`agents.watch.js`): weather favouring the crop's disease on 2 of the next 3 days gives the manager a scouting task, at most weekly |
| FE-5, FR8.4/8.9 | Crop-stage advisory | **Done** | `weather.advisory.js`: 3–5 items, each with its basis. Irrigation from an FAO-56 water balance (ET0 × Kc for the stage vs p × soil water × root depth); heat/cold at the crop's own limits; disease-weather watch; planned spray/sowing/fertiliser/harvest checked against the forecast. General advice, labelled, without a plan |
| FR8.10 | Spray windows | **Done — more accurate** | Rated from **hourly** wind and rain chance: best run of ≥ 2 calm, dry hours ("Best 06:00–11:00"), downgraded to caution when rain follows within 2 h. The daily max-wind rule (fallback) marked most days unsafe |
| FR8.11 | Multi-parcel switching | **Done** | |
| FR1.26, UI-7 | Manager dashboard weather banner | **Done** | `manager_today_tab.dart`: most severe open alert across the manager's parcels, tap → that parcel's weather, hidden for the session only |

Divergence: the SRS names OpenWeatherMap; Open-Meteo is used (free, no key, Pakistan-time daily figures,
FAO ET0 and a free archive). It is the third-party weather API FR8.1 asks for.

## Module 9 — Agentic AI assistant

**Done**, with the limits below. A microservice of its own, as the SRS's AI Microservices Layer (SI-5)
asks: `ml/assistant-service` holds the classifier, the knowledge base (its own database,
`cropsify_assistant`), the RAG answer through the language model (OpenRouter by default, a self-hosted
Ollama optionally) and the safety rules. The backend's `modules/assistant` (migration 057) is the gateway
side: conversations, limits, routing, the diagnosis engine and the farm's figures. App `ai_chat_screen.dart`
/ `advisor_tab.dart` through `AssistantRepository`.

| FE | Feature | Status | Where / what is missing |
|---|---|---|---|
| 1 | Chat, Urdu and English, custom-trained NLP, memory | **Done** | Classifier `ml/assistant-service/app/services/nlp.py`: Urdu script by rule; Roman Urdu vs English and 7 intents by logistic regression (character + word n-grams + e5 sentence embedding), 446 hand-written messages; 5-fold CV accuracy 0.93, macro F1 0.93 (Roman Urdu 0.86), language 0.99. Answers stream (SSE); the last 8 turns and the conversation's crop carry follow-ups. Images: the chat's attach-photo button (`widgets/chat_photo.dart`) runs the on-device disease model, records the scan and sends its id with the question, so the assistant explains the result from the knowledge base; the photo never leaves the phone and no vision LLM is used. The SRS's self-hosted LLM is the optional Ollama container; OpenRouter is the default |
| 2 | Daily briefing | **Done** | `daily_briefings`, `GET /dashboard/briefing`. Leads with satellite health from each parcel's latest NDVI (the SRS's bands, the weakest parcel named, the reading's age if over a week), then weather, tasks and budget |
| 3 | Personalised advice from farm data | **Done** | `assistant.context.js`: parcels, tasks, alerts, workers, pending expenses, through the services' own access rules |
| 4 | Knowledge base, ranked | **Done** | 42 sources, 4,490 passages, every Urdu Punjab plan transcribed. Hybrid search (full text + multilingual-e5-small, Reciprocal Rank Fusion, crop boost, two passages per document) with the service's LLM rewrite. Recall@5 on 86 labelled questions: text 0.63, hybrid 0.77, hybrid with hand-written rewrites 0.89 (`scripts/eval_retrieval.py`, `artifacts/eval/`). Answers cite `[n]` and pass the search's warnings on |
| 5 | Diagnosis decision tree, helpline referral | **Done** | `assistant.diagnosis.js` + `diagnosis/*.json` for wheat, rice, cotton, maize, potato, tomato, sugarcane: one question per turn, then the cause's treatment from the knowledge base, or a referral to a scan and 0800-17000 when no cause leads by a clear margin |
| 6 | Risk agent | **Done** | `risk_log`. Satellite anomalies and warning/severe weather alerts each become a task for the parcel's manager (`riskService.recordAndAssign`; weather: `weatherService.protectionTask`, due the morning of the event), both parties are notified, and the Risk Log says what was done, including when no manager is assigned. Milder weather is logged and notified only |
| 7 | Financial and market guidance | **Done** | Rule-based figures from finance summary and AMIS prices; the model only phrases them, and an answer with a number not in them is replaced by the figures. Workers get neither |

Safety enforced in code: doses from IN/ZZ passages are removed before the model sees them; answers
about spraying end with the PPE line and the helpline; uncited knowledge answers are flagged. Limits:
English questions are the weakest (most crop guidance is Urdu, and e5-small links the two languages
weakly: hybrid recall 0.68 without the rewrite); the rewrite's quality is not yet measured against the
real model; an LLM-judged answer-faithfulness evaluation is not built; conversation summaries beyond the
last 8 turns, a session list screen and the image-attach button are not built.

The knowledge base in detail (FE-4):

**FE-4 knowledge base — Partial (retrieval built, sources partly readable).** 33 sources in
`ml/agentic Ai/knowledge/` are listed in `ml/knowledge/kb_sources.json` and built by
`ml/knowledge/build_kb_corpus.py` into `ml/assistant-service/data/knowledge_base/` (934 passages, each
with document, page and section), loaded into the assistant service's `kb_documents` / `kb_chunks` and
searched by its `POST /api/v1/kb/search` (full-text, English stemmed; warnings for no match, foreign
guidance, and unread sources on the topic). What is missing, per
[COVERAGE.md](../ml/assistant-service/data/knowledge_base/COVERAGE.md):
- **Every Urdu production plan (21 sources, 474 pages) is unreadable without OCR** — scans, or InPage-style
  fonts whose text layer is glyph codes. A transcript per page in `ml/knowledge/kb_ocr/<slug>/` is picked
  up by the next build; none exist yet.
- The two Punjab crop-estimate PDFs are excluded on purpose (tables too ambiguous as text; the same
  official yields are already structured in `yield_observations`).
- PAU Ludhiana's Kharif manual is Indian guidance: kept, tagged `IN`, never returned unless asked for.
- An English question does not find Urdu text (no translation): the caller must search with both.
- Not yet wired: no Node module calls the search, and no chat uses it.

## Module 10 — Web admin panel

| FE | Feature | Status | Where / what is missing |
|---|---|---|---|
| 1 | User management | **Done** | `admin` module + `Users.jsx`; search, filter, pagination. Suspend/reactivate needs a reason, which is emailed to the user and kept in the audit log (FR10.7). Bulk suspend/reactivate of the ticked accounts with one reason (each audited and emailed), and account recovery: send a reset link or code to the user's own email, logged as `user.recovery` |
| 2 | Content moderation | **Done** | `moderation` module + migration 045, `Moderation.jsx`. Users report a message, profile photo or rating comment (app: long-press a chat bubble, "Report photo" on a manager's profile, Menu → Feedback about me for a manager's rating notes); a Urdu/English word list flags messages, rating comments and support text on write, labelled "flagged by word list". Dismiss / warn / hide, each with a reason in the audit log; hiding sets `hidden_at`, never deletes. One appeal per decision (app: Menu → Moderation notices). Task proof, receipts, task history and the risk log cannot be hidden — enforced by a DB CHECK. Worker rating comments can be reported through the API, but the app has no screen where a worker reads them |
| 3 | System configuration | **Done** | `settings` module + migration 046, `Settings.jsx`. Four feature flags (SMS, satellite job, weather polling, email digest) and four parameters (default budget alert %, escalation hours, auto-checkout hour, scan low-confidence %) with code defaults, a reason on every change, append-only history. API keys stay in `.env`: the panel shows configured/missing and a live check per integration (FCM, Open-Meteo, Earth Search, S3, SMTP), never a value |
| 4 | Knowledge base management | **Done** | `agro-admin` proxy + `KnowledgeBase.jsx`, `TrainingData.jsx`, `MarketPrices.jsx`, `CropPipeline.jsx`. Versioning and `kb_audit` are in place (satisfies NFR-S5 for this surface). Audit log → an entry → "Restore this version" puts back the crop, calendar entry or rotation rule it replaced, as a new audited version (`POST /admin/audit/:id/restore`) |
| 5 | Platform analytics | **Done** | `admin.service.getStats()` + `Dashboard.jsx`, plus `SystemHealth.jsx` reading real `job_runs` rows (FR10.2) — a job whose last run is older than twice its interval is called stale, and one that never ran says so |
| 6 | Task workflow insights | **Done** | `GET /admin/insights/tasks` + `TaskInsights.jsx`. Breaks work down by what raised it, so the agentic claim is falsifiable rather than asserted |
| 7 | Financial oversight | **Done** | `GET /admin/insights/finance` + `FinancialOversight.jsx`. Read-only by design — approval stays with the landowner |
| 8 | Support & help | **Done** | `support` module + migration 030. App: Menu → Help & support — role-specific searchable FAQs (Urdu for workers), requests as a conversation with automatic phone diagnostics and an optional photo, call / email via `url_launcher`, rating once resolved. Panel: `Support.jsx` — queue by priority, reply (push + email copy), resolve, FAQ editor. Priority comes from the chosen topic, raised by urgent words (FR10.11 asked for keywords only). Announcements (FR10.14): migration 047, Announcements tab in `Support.jsx`, pushed through `notify()` when the window opens and shown as a banner on each role's home tab until dismissed; workers get the Urdu body |
| 9 | Data export & scheduled reports | **Done** | `GET /admin/export` (users, finance, tasks, KPIs; CSV or PDF; range enforced in SQL; CNIC masked; every download audited) with export buttons on Dashboard, TaskInsights and FinancialOversight, and `ReportSchedules.jsx` + migration 048 for weekly/monthly email by the `send_scheduled_reports` job. The PDF uses `pdfkit` with Noto Naskh Arabic embedded (`backend/assets/fonts`, SIL OFL), so Urdu names print joined and right to left; cells mixing English and Urdu are split into one-script runs because pdfkit has no bidi. Naskh, not Nastaliq: fontkit crashes on Noto Nastaliq Urdu. Long cells are shortened in the PDF; the CSV has them in full |

## Farm agents (migration 064) — 2026-12-03

Four rule-based agents, each filing to the Risk Log and raising tasks with no landowner in the loop (BO-7,
BO-10), each behind an admin switch (system settings, group *Agents*). No language model decides anything.

| Agent | Trigger | SRS | Code |
|---|---|---|---|
| Disease response | scan saved | ER27, M3 FE-3 | `modules/agents/agents.disease.js` |
| Irrigation | daily job `irrigation_agent` | M8 FE-5, M1 FE-9, BO-3 | `modules/agents/agents.irrigation.js` |
| Disease early warning | daily job `disease_watch` | BO-6, M6 FE-6, M8 FE-5 | `modules/agents/agents.watch.js` |
| Satellite recovery check | 6-hourly job `verify_satellite_recoveries` | FR3.5, BO-4, GOAL #1 | `modules/agents/agents.verify.js` |

They chain: a disease watch's scouting walk ends in a scan the disease agent acts on; a satellite task's
scan does the same; the recovery check judges whether the satellite task's fix held. Tests:
`backend/tests/agents.test.js` (31). Limits: disease watch covers the 9 crops with a weather rule; the
recovery check needs a clear pass and a crop on the calendar, so a cloudy month or a harvested field waits
or is recorded `unreadable` rather than guessed.

## AI farm agent (migration 068) — 2026-12-05

The agentic claim of BO-7 and BO-10: **one language-model agent** woken by triggers, on top of the four
rule agents. Plan: [AGENT-PLAN.md](AGENT-PLAN.md); build: [AGENT-IMPLEMENTATION.md](AGENT-IMPLEMENTATION.md).

| Part | What | Code |
|---|---|---|
| Triggers | daily review at 06:00 PKT (with crop stage change), warning/severe weather alert, rain ≥ 10 mm yesterday, new satellite stress zone, task overdue, budget alert crossed, Run now (app), simulate (admin) | `agents.triggers.js`, `agents.queue.js`, hooks in the weather, satellite, task and finance code |
| Reasoning | at most 4 rounds of tool calling through the assistant service (`POST /agent/step`, Gemini Flash-Lite chain) | `agents.llm.js`, `ml/assistant-service/app/services/agent.py` |
| Tools | read: tasks, weather, satellite, budget, crop plan with stage and guide; write: create / update / cancel a task, notify | `agents.tools.js` |
| Policy, in code | alone: no-cost check/scouting tasks, moves ≤ 3 days, raised priority, notes, ≤ 3 messages a day; landowner approves: anything that costs money, longer moves, lowered priority, cancel, reassign, every new task when over budget; refused: duplicates (enrich the open task instead), past dates, finished tasks, a 4th action | `agents.policy.js` |
| Approval | push `agent_approval`, Agent inbox in the app (Approve with an Idempotency-Key, Reject with a note), expiry, stale check | `agents.actions.js`, `agent_inbox_screen.dart` |
| Oversight | every round and tool call recorded (append-only); admin runs page with step detail and simulate trigger; shadow mode | `agent_steps`, `web/src/pages/AgentRuns.jsx` |

Off by default (`ai_agent_enabled`), then shadow (`ai_agent_live` off) before live. Tests:
`backend/tests/ai-agent.test.js` (41), `ml/assistant-service/tests/test_agent.py` (21) and the agent tests in
`test_llm.py`, `cropsify/test/agent_inbox_screen_test.dart` (7). Real-model evaluation:
`backend/eval/eval-agent.js` over 35 scenarios (prompt agent-v2): 29 right (83%), 8 of the 10 held out; no write got past the policy. Without API credits, 47 scenarios (12 new probes) ran with a Claude subagent as the model through the service's bridge: 44 right on agent-v2, 46 on agent-v3 (AGENT-IMPLEMENTATION.md §8.8).
`backend/tests/ai-agent.live.test.js` (by hand) runs a throwaway farm end to end with the real model: shadow
changes nothing, live moved the irrigation after 18 mm of rain and told the manager. Not yet done: the week
in shadow on real farms ([AGENT-IMPLEMENTATION.md §8.7](AGENT-IMPLEMENTATION.md)).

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

Still not wired: the AI chat (canned replies; Module 9). **Help & support is now real** (see Module 10 row 8). **Billing & plan is now real (beyond the SRS)**: Free /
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
| Urdu i18n + TTS/STT | CON-5, FR1.37, FR5.19, FR9.2 | **Partial.** Worker and shared screens localised (ARB, en/ur) with TTS read-aloud; landowner/manager screens still English-only literals; no STT (voice input) |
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
