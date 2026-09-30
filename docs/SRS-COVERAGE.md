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
| 1. User management & field ops | **Done** | **Done** | ✅ |
| 2. Land portfolio & crop planning | **Done** | **Done** | ✅ calendar + plan generation landed |
| 3. Satellite monitoring & alert agent | **Partial** | — | Risk log + task pipeline ready; **[ML GAP]** |
| 4. Manager appointment & supervision | **Done** | **Done** | ✅ |
| 5. Task management & delegation | **Done** | **Done** | ✅ |
| 6. Plant disease & pest monitoring | **Partial** | **Partial** | Scan history only; model not wired, no disease KB |
| 7. Financial overview & expense approval | **Done** | **Done** | ✅ |
| 8. Weather intelligence | **Done** | **Done** | ✅ |
| 9. Agentic AI assistant | **Partial** | **Partial** | Briefing (FE-2) done; chat/NLP **[ML GAP]** |
| 10. Web admin panel | **Partial** | — | Users, KB, task + finance oversight, system health done; moderation, config, tickets missing |

**Backend: 18 modules, 126 endpoints, 21 migrations, 294 tests.**
**App: 8 repositories, 9 models, 88 endpoint constants, 26 tests.**

`backend/tests/wire-shape.test.js` asserts the API sends exactly the keys the Dart models read — 32
tests, each naming the file it protects. Nothing else checks that the two halves agree.

**7 of 10 modules are built end to end.** What remains carries real ML or data-sourcing risk: the
satellite pipeline (M3), the disease treatment knowledge base (M6 — a *data* gap, the classifier already
exists in `ml/`), and the assistant's NLP (M9). Each is structured so the backend contract, notifications
and task creation land first and the model arrives behind a stub.

## Module 1 — User management & role-based field operations

| FE | Feature | Status | Where / what is missing |
|---|---|---|---|
| 1 | Registration & OTP | **Done** | `auth` module; `pending_registrations`, `otps`, resend limits, lockout. CNIC matches `XXXXX-XXXXXXX-X` (FR1.8), phone matches `03XXXXXXXXX`, password policy enforced |
| 2 | Role-based dashboard | **Done** | Three Flutter shells; role comes from the JWT |
| 3 | Notification preferences | **Partial** | `notification_preferences` table + `GET/PUT /users/me/notifications`. Stored but **nothing consumes them** — no delivery channel exists |
| 4 | Profile & account control | **Done** | `/users/me`, password change, `/me/export`, deactivate |
| 5 | Task & subtask management | **None** | No `tasks` table, no module. Flutter screens are sample data |
| 6 | Worker registration, attendance, GPS | **None** | No `workers` / `attendance` tables. The PostGIS boundary needed for the ±100 m geofence (FR1.38) **does now exist** |
| 7 | Worker performance & feedback | **None** | |
| 8 | Expense recording & budget | **None** | See Module 7 |
| 9 | Crop monitoring & irrigation planning | **Partial** | Scan results are recorded; no irrigation planning, no satellite data to plan against |
| 10 | Weather alerts | **None** | See Module 8 |
| 11 | Wage & payment transparency | **None** | Depends on attendance |
| 12 | Urdu worker interface + tutorials | **Partial** | Worker screens are written in Urdu, but there is **no i18n layer, no TTS, no voice guidance** (FR1.37, FR5.19). Strings are hardcoded |

## Module 2 — Land portfolio & crop planning

| FE | Feature | Status | Where / what is missing |
|---|---|---|---|
| 1 | GPS land registration + auto area | **Done** | `parcels` + PostGIS `boundary`; area is `ST_Area(::geography)` server-side; `ST_IsValid` rejects crossed boundaries with 422. Satisfies FR2.4–2.8 and ER6/ER7 |
| 2 | Cultivation history | **Done** | `crop_history`, `POST /parcels/:id/history` |
| 3 | Autonomous crop selection & **seasonal planning agent** | **Partial** | Selection is done: zone → feasibility → yield model → economics → ranking, with reasons (`agro/services/`). **The planning half is missing** — accepting a plan does not generate a week-by-week calendar (FR2.12, ER12). `accepted_crop_id` is recorded and nothing happens |
| 4 | Autonomous crop rotation | **Partial** | `rotation_rules` + `rotation.py` used as a *filter* during ranking. No end-of-season trigger that recommends the next crop unprompted (FR2.14, ER13) |
| 5 | Crop calendar with weather adjustment | **None** | Needs FE-3 and Module 8 |
| 6 | Cost & profit estimates | **Done** | `economics.py`; input-wise cost, yield in maunds, profit/acre |

## Module 3 — Satellite crop monitoring & autonomous alert agent

**None.** No Google Earth Engine client, no Sentinel-2 fetch, no NDVI/NDMI computation, no U-Net
autoencoder, no DBSCAN clustering, no Risk Log table.

`parcels.ndvi_score` exists as a column and **nothing ever writes it** — the Flutter health badge reads a
value that is always null. The PostGIS boundary and GIST index added in migration 010 are the
prerequisite for tiling this per parcel, so the groundwork is in place.

This is the module the SRS leans on hardest for novelty (BO-10, the literature review, the contribution
section). It is also the largest single gap.

## Module 4 — Manager appointment & supervision

**None.** No manager–parcel linkage table, no permission levels, no invitations, no performance scoring.
`managers_screen.dart`, `manager_performance_screen.dart` and `invite_manager_screen.dart` are sample data.

## Module 5 — Task management & delegation

**None.** No `tasks` or `subtasks` tables, no module, no notifications.

**This is the critical-path blocker.** Every agentic loop in the SRS ends in "create a task and assign it
to the responsible manager" — ER10 (satellite anomaly), ER27 (high-severity disease), ER33 (risk agent),
FR5.5 (calendar suggestion). Modules 3, 6 and 9 cannot deliver their headline behaviour until this exists.

## Module 6 — Plant disease & pest monitoring

| FE | Feature | Status | Where / what is missing |
|---|---|---|---|
| 1 | Image-based detection | **Partial** | `ml/model/cropsify_disease_b3_fp16.tflite` + `ml/flutter/disease_detection_service.dart` exist but are **not wired into the app** — no `tflite_flutter` dependency in `cropsify/pubspec.yaml`, no import in `lib/`. `POST /scan/predict` records a result the phone computes |
| 2 | Detailed diagnostics | **None** | No disease knowledge base. `agro_kb` covers crops/zones/calendar, not diseases or pests |
| 3 | Treatment recommendations | **None** | |
| 4 | Safety & IPM | **None** | |
| 5 | Detection & treatment history | **Partial** | `scans` table + `GET /scan/history` store the detection. No treatment record, no before/after, no effectiveness rating |
| 6 | Preventive recommendations | **None** | |

## Module 7 — Financial overview & expense approval

**None.** No `expenses`, `budgets` or `vendors` tables. No approval workflow, duplicate detection, receipt
storage, threshold alerts or export. `expense_screen.dart`, `add_expense_screen.dart`,
`parcel_budget_screen.dart` and `finance_tab.dart` are sample data.

## Module 8 — Weather intelligence & advisory

**None.** No weather API client, no stored forecasts, no alerts, no spray-window calculation.
`weather_screen.dart` is sample data.

## Module 9 — Agentic AI assistant

**None.** No NLP model, no retrieval layer, no chat persistence, no daily briefing scheduler, no risk
agent. `ai_chat_screen.dart` and `advisor_tab.dart` are sample data.

The PARC-derived knowledge base the assistant is meant to retrieve from (FR9.6) partly exists in
`agro_kb` — crops, calendars, zones — which is a usable starting corpus.

## Module 10 — Web admin panel

| FE | Feature | Status | Where / what is missing |
|---|---|---|---|
| 1 | User management | **Done** | `admin` module + `Users.jsx`; search, filter, suspend/reactivate, pagination |
| 2 | Content moderation | **None** | |
| 3 | System configuration | **None** | No API-key/feature-flag panel |
| 4 | Knowledge base management | **Done** | `agro-admin` proxy + `KnowledgeBase.jsx`, `TrainingData.jsx`, `MarketPrices.jsx`, `CropPipeline.jsx`. Versioning and `kb_audit` are in place (satisfies NFR-S5 for this surface) |
| 5 | Platform analytics | **Partial** | `admin.service.getStats()` + `Dashboard.jsx`. No engagement metrics, no system-health panel (FR10.2) |
| 6 | Task workflow insights | **None** | Blocked on Module 5 |
| 7 | Financial oversight | **None** | Blocked on Module 7 |
| 8 | Support & help | **None** | No tickets, FAQ or announcements |
| 9 | Data export & scheduled reports | **Partial** | Per-user export exists on the app side; no admin CSV/PDF export or scheduling |

## Cross-cutting gaps

| Item | SRS ref | Status |
|---|---|---|
| Push notifications (FCM) | SI-6, CI-6, most ER rows | **None.** Preferences are stored; no delivery path exists. Many modules assume it |
| Firebase Auth / Storage / Realtime DB | OE-7, SI-6 | **Deliberately not used** for auth — see [ARCHITECTURE.md](ARCHITECTURE.md#deliberate-divergences-from-the-srs). Storage still needed for photo proof and receipts |
| File/photo upload | FR5.14, FR5.20, FR7.12, CI-4 | **None.** `multer` is a dependency but no upload endpoint exists |
| Urdu i18n + TTS/STT | CON-5, FR1.37, FR5.19, FR9.2 | **None.** Urdu strings are hardcoded, no localisation layer |
| Live market prices (PASSCO) | FR2.10, ER13 | **None.** Table is admin-managed and currently holds placeholder figures |
| AES-256 at-rest encryption | NFR-S3 | **None.** Passwords are bcrypt-hashed; other sensitive columns are plaintext |
| Offline caching for workers | OE-9, FR5.22 | **None** |
| Data-at-rest audit for app tables | NFR-S5 | **Partial.** `kb_audit` covers the knowledge base only; no audit on user/financial tables |

## What to build next

Ordered by what unblocks the most, not by SRS number. Rationale in [GOAL.md](GOAL.md#build-order).

1. **Tasks & delegation (M5)** — unblocks M3, M6, M9 and half of M10
2. **Managers & workers (M4, M1 FE-6/7)** — gives tasks an assignee
3. **Attendance & wages (M1 FE-6/11)** — the geofence can use the PostGIS boundary already built
4. **Expenses & budgets (M7)** — needs file upload, which tasks also need
5. **Weather (M8)** — cheapest external integration, feeds advisories
6. **Wire the disease model (M6 FE-1)** — the artifact already exists; this is integration, not research
7. **Satellite pipeline (M3)** — largest lift, and needs 1–2 to have somewhere to send an investigation
8. **AI assistant (M9)** — retrieval over data that must exist first
