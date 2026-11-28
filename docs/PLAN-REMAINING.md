# Plan — remaining gaps (M6, M7 app, M10, Urdu + voice)

Covers four open items from [SRS-COVERAGE.md](SRS-COVERAGE.md). Stage 8 (AI assistant) is planned
separately. Every step below follows the definition of done in [GOAL.md](GOAL.md#definition-of-done-per-feature):
migration + layered module, server-derived values, tests that fail if the rule breaks, the app reading the API,
and `API.md` / `DATA-MODEL.md` / `SRS-COVERAGE.md` updated in the same commit.

New migrations continue from **044**.

## Recommended order

| # | Work | Size | Why this position |
|---|---|---|---|
| A | Finance in the app (M7) | S | The backend already exists, so this is app work only. A quick, visible win |
| B | Urdu i18n + voice (CON-5, FR1.34/1.37, FR5.19) | L | GOAL #4. Every later worker screen is cheaper once the l10n layer exists |
| C | Disease & pest completion (M6 FE-2/4/5/6) | M–L | The code is moderate. The risk is the data (see C1) |
| D | Admin panel (M10 FE-2/3/8/9) | M | Four independent pieces, which can run in parallel with C |

## Decisions needed before starting

| Decision | Recommendation | Affects |
|---|---|---|
| New Flutter dependency `flutter_tts` | **Yes.** FR1.37 and FR5.19 cannot be met without device TTS | B |
| `flutter_localizations` + `intl` (`gen-l10n`) | **Yes.** It ships with the Flutter SDK. CONVENTIONS forbids a half i18n layer | B |
| New backend dependency `pdfkit` for PDF reports | **Yes, once**, shared by FR7.5 and FR10.5. CSV comes first with no new dependency | A, D |
| Before/after photos for treatments | **Opt-in, only on a treatment follow-up.** This breaks the stated "no photo leaves the phone" property for scans, so it must be the user's explicit choice per photo | C |
| Dosage per acre (FR6.4) | **Only from a cited source** (Punjab Agriculture Dept / PARC spray schedules). An entry without a sourced dose shows "follow the label" rather than an invented figure | C |

---

## A — Finance in the app (M7)

**What exists.** All of these endpoints already exist and are tested: `/finance/budgets` (GET/POST/PATCH),
`/finance/vendors` (GET/POST/DELETE) and `/finance/export` (CSV). `finance_repository.dart` already
wraps budgets and vendors. **What's missing:** a budget can only be set from `assign_manager_sheet.dart`.
No screen manages vendors, and nothing calls `ApiConfig.financeExport`.

**A1. Standalone budget editor**
- `budget_editor_screen.dart`, opened from `finance_tab.dart` (add button) and `parcel_budget_screen.dart` (edit).
- Fields: parcel, season (free text, matching the column), `amount_pkr`, `alert_threshold_pct` (default 80).
- Calls `AppState.setBudget` (exists) and a new `AppState.updateBudget` → `_finance.updateBudget` (exists).
- Show the server's figures after saving. Spend and utilisation stay server-derived; the screen never computes them.
- Field errors come through `e.errorFor('amountPkr')` and similar.

**A2. Vendors**
- `vendors_screen.dart`, reached from Finance → Vendors: list, add (name, phone, payment terms, notes), remove.
- A vendor picker in `add_expense_screen.dart` that sends `vendorId` (the validator already accepts it).
- FR7.5 also asks for pricing history per supplier: add `GET /finance/vendors/:id/expenses` (the repository groups
  approved expenses by vendor) and show it on the vendor detail.

**A3. Export (FR7.5)**
- Backend: `POST /finance/export/email` — builds the existing CSV, attaches it, and lists receipt links,
  sent by the existing `nodemailer` to the landowner's verified email. Owner-only through `parcel.access`.
- PDF variant (`?format=pdf`) once `pdfkit` is approved. It uses the same rows, so the two formats cannot disagree.
- App: an "Email me this report" action on `finance_tab.dart`, using the current parcel and season filters.
- Tests: a manager on the parcel gets 403; a date filter excludes rows outside the range; the CSV total
  equals `GET /finance/summary` for the same filters.

---

## B — Urdu i18n and voice guidance

**What exists.** `AppState.lang` defaults to `'en'` and is not persisted. Worker and shared screens use
inline `workerUrdu ? '…' : '…'` / `rtl ? …` ternaries (about 20 files; the worst are
`settings_detail_screen.dart`, `edit_profile_screen.dart`, `help_center.dart` and `worker_today_tab.dart`).
There's no TTS.

**B1. Localisation layer**
- Enable `flutter: generate: true`, add `l10n.yaml`, and create `lib/l10n/app_en.arb` and `app_ur.arb`.
- `MaterialApp` gets `localizationsDelegates`, `supportedLocales`, and a `locale` from `AppState`.
  RTL then comes from the locale rather than hand-set `rtl` flags.
- Move every existing ternary string into ARB keys, file by file, starting with the worker shell and
  tabs, then the shared screens (settings, profile, support, logout). Landowner and manager screens stay English
  for now (the SRS only mandates Urdu for workers), but they read from the same ARB files, so adding them later is
  translation work only.
- Server messages: the API's `message` and `errors[].message` are English. Add an `Accept-Language` header in
  `ApiService` and have the backend return Urdu for the worker-facing paths (check-in, task submit, proof upload)
  from a small message table. The client must not guess translations of server text.

**B2. Urdu by default for workers (FR1.34)**
- After login, a worker's default `lang` is `'ur'`. English only appears if the worker switches it.
- Persist `lang` per user. Today it lives only in memory (it is sent with support diagnostics, nowhere else),
  so store it with the profile fields from migration 036 through `/users/me` so it follows the worker to a new phone. Read it on bootstrap.

**B3. Read aloud (FR1.37, FR5.19)**
- `lib/data/device/speech_service.dart` wraps `flutter_tts`: `speak(text, locale)`, `stop()`, and an availability check.
- A floating listen button in `worker_shell.dart` reads the current screen's main instruction (each worker
  screen exposes a `spokenSummary`).
- A listen button on each step in `worker_task_detail_screen.dart` reads that step's text through the device speaker.
- **Degrade honestly.** Many phones have no Urdu voice installed. If `isLanguageAvailable('ur-PK')` is false, the
  button opens a one-time Urdu explanation with a link to install Google Speech Services. It never falls back to
  reading Urdu with an English voice.

**B4. Icons (NFR-U4)**
- Audit worker screens so every task type and status carries a distinct icon beside its label. Add a
  `taskTypeIcon` / `taskStatusIcon` map in `widgets/common.dart` if one does not exist.

**Verification.** Run `flutter analyze` and add a widget test that pumps the worker shell in `ur` and asserts no
English label appears (FR1.34). Check TTS by hand on one Android phone with and one without the Urdu voice.

---

## C — Disease & pest completion (M6)

**What exists.** On-device detection, a `scans` table and `/scan/history`, and `treatments.json` built from
`ml/knowledge/crop_pest_disease_control.csv` by `build_treatments.py`. It has symptoms, threshold, cultural,
biological and chemical steps, plus a PHI warning. Low-confidence handling is done.

**C1. Knowledge data (FE-2, FE-3 dosage, FE-4)** — *the long pole*
- Extend the CSV with these columns: `affected_parts`, `spread`, `favourable_conditions`, `dose_per_acre`,
  `application_method`, `timing`, `ppe`, `reentry_hours`, `phi_days`, `prevention`, and `dose_source_url`.
- `build_treatments.py` copies them into `treatments.json`. A dose without a `dose_source_url` is dropped at
  build time, so an unsourced figure can never ship.
- Source material: Punjab Agriculture Dept spray schedules, PARC crop guides, and pesticide labels registered under
  the Agricultural Pesticides Ordinance. Prioritise the 10 crops the model covers, then all 57 classes.
- `TreatmentGuide` / `Treatment` in `treatment_guide.dart` gain the new fields. `crop_scan_screen.dart` shows
  a Diagnosis section (parts, spread, conditions) and a Safety card (PPE, re-entry, PHI).
- "Visual reference examples" (FE-2): bundle one licensed reference image per class only where the licence
  allows it. Otherwise leave it out and say so.

**C2. Treatment record + history (FE-5)**
- *Built as migration **049** (044–048 were taken by B and D in parallel); see SRS-COVERAGE M6.*
- Migration 044 `scan_treatments`: `id`, `scan_id`, `parcel_id`, `applied_by`, `applied_at` (server UTC),
  `method` (`cultural|biological|chemical`), `product`, `dose_text`, `notes`, `task_id` (when applied through the
  task created from the scan). Append-only, like the task trail.
- Migration 044 also adds `scan_followups`: `treatment_id`, `follow_up_scan_id`, an `effectiveness` score of 1–5,
  `rated_by`, and `rated_at`.
- Add `treatment_photo` to the `attachments.kind` CHECK (guarded `DO` block, following the 024/030/033 pattern).
  These photos are opt-in only (see decisions).
- New endpoints in the `scan` module: `POST /scan/:id/treatments`, `POST /scan/treatments/:id/follow-up`, and
  `GET /scan/history` extended with treatments and follow-ups. Ownership comes from `parcel.access`.
- Completing a `source='disease'` task prompts "record what was applied", pre-filled from the task.
- A follow-up job (`jobs/scan.jobs.js`, runs daily) creates a "re-scan this spot" task 7–10 days after a treatment
  that has no follow-up.
- Recurring issues: `GET /scan/insights?parcelId=` groups by disease × parcel × season (season derived
  server-side from the date). The app shows "Rust seen in 3 of the last 4 Rabi seasons on Parcel B".
- Tests: a treatment on someone else's scan returns 404; an effectiveness score outside 1–5 returns a field error;
  history returns the treatment chain in order; insights count seasons correctly across a year boundary.

**C3. Preventive recommendations (FE-6)**
- Rule-based and explained, following the recommendation pipeline's "every output has its reasons" pattern:
  the `prevention` column (resistant varieties, sanitation, monitoring schedule) for diseases in the parcel's
  history, plus the existing `rotation_rules` when the same disease recurs. Each item carries the history fact behind it.
- `GET /scan/prevention?parcelId=` is shown on the parcel detail and in the scan history screen.
- With no history it returns nothing. It does not invent a generic tip list.

---

## D — Admin panel (M10)

**D1. Content moderation (FE-2)**
- What can be moderated: message text and voice, profile photos, worker rating comments, and support ticket text.
- **What can never be removed: task proof, expense receipts, `task_events`, risk log entries.** That is evidence
  (GOAL: "Evidence is immutable"), so moderation can only annotate it.
- Migration 045 `content_reports`: `entity_type`, `entity_id`, `reporter_id` (null when auto-flagged), `reason`,
  `status` (`open|dismissed|actioned|appealed|upheld|overturned`), plus resolution fields.
- Auto-flagging is a stated rule, not "AI": a maintained Urdu/English abuse word list, applied when a message
  or comment is created. Label it in the panel as "flagged by word list".
- Actions: dismiss, warn (a notification to the user), or hide. Hiding sets `hidden_at` on the content and never
  deletes it. The user can appeal once, and the appeal goes back into the queue. Every action needs a reason and
  goes to `admin_audit_log`.
- App: a "Report" action on messages, profile photos and ratings. Web: a `Moderation.jsx` queue.

**D2. System configuration (FE-3)**
- Migration 046 `system_settings` (`key`, `value` JSONB, `updated_by`, `updated_at`), with a history table and
  audit log rows on every change.
- Settings: feature flags (SMS alerts, satellite job, weather polling, email digest) and parameters (default
  budget alert %, overdue escalation hours, auto-checkout time, scan low-confidence threshold). The backend reads
  them through a small cached `settings.service` with defaults in code, so a missing row never breaks the API.
- **API keys stay in `.env`.** The panel shows only configured/missing status and a live health check per
  integration (FCM, Open-Meteo, Earth Search, S3, SMTP). It never shows a key's value and never accepts one,
  which preserves the rule that secrets live only in `.env`.
- Web: `Settings.jsx`. Every change needs a reason, following the house rule for this surface.

**D3. Announcements (FR10.14)**
- Migration 047 `announcements` (`title`, `body`, `body_ur`, `target_roles`, `starts_at`, `ends_at`, `created_by`)
  plus `announcement_dismissals`.
- Publishing calls `notify()` for push and shows an in-app banner through `GET /announcements/active` for the
  caller's role. Workers see `body_ur` (this depends on B).
- Web: an Announcements tab in `Support.jsx`.

**D4. Data export & scheduled reports (FE-9, FR10.5)**
- `GET /admin/export?dataset=users|finance|tasks|kpis&from&to&format=csv|pdf`. The date range is enforced in SQL,
  CNIC is never exported in clear, and each export is written to `admin_audit_log`.
- Migration 048 `report_schedules` (dataset, weekly or monthly, recipients). A job in `jobs/` emails the report and
  records itself in `job_runs`, so `SystemHealth.jsx` shows it as stale if it stops running.
- Web: export buttons on Dashboard, TaskInsights and FinancialOversight, plus a schedules page.
- Tests: a non-admin token gets 403 (NFR-S4); rows outside the range are excluded; the CNIC column is masked;
  the export audit row exists.

---

## Out of scope here

- The AI assistant (M9 chat): stage 8, planned on its own.
- Translating the landowner and manager screens into Urdu: the B1 layer makes this translation-only work later.
- Real-money payouts: excluded by GOAL.md.
