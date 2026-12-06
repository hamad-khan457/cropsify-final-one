# Cropsify — Modules 1 to 10

For each module, this page gives its features, how they are built, the libraries and outside services
they use, where their data is stored, and their known flaws and limits.

Sources: the SRS (`Cropsify_023_024.pdf`), [docs/SRS-COVERAGE.md](../docs/SRS-COVERAGE.md) and the code.

**Common to every module**

- **Request path:** Flutter screen → `AppState` (*provider*) → repository → `ApiService` (*http*) → Express
  route → validator (*express-validator*) → controller → service → repository (*pg*, raw SQL) → PostgreSQL.
- **Data store:** the `cropsify_db` database (PostgreSQL 16 + PostGIS), unless a row says otherwise.
  Photos and files go to `backend/uploads`, or to S3 when `STORAGE_DRIVER=s3`.
- **Notifications:** `notify()` sends push through FCM (*firebase-admin* on the server, *firebase_messaging*
  on the phone).
- **Login:** our own JWT (*jsonwebtoken*) and *bcrypt*. Firebase is not used for login.

## Summary

| # | Module | Status |
|---|---|---|
| 1 | User management & field operations | Mostly done (no video tutorials, no voice input) |
| 2 | Land portfolio & crop planning | Done |
| 3 | Satellite monitoring & alert agent | Done (no U-Net, see flaws) |
| 4 | Manager appointment & supervision | Done |
| 5 | Task management & delegation | Done (multi-parcel templates left out) |
| 6 | Plant disease & pest monitoring | Partial (doses sourced for only 26 of 57 diseases) |
| 7 | Financial overview & expense approval | Done |
| 8 | Weather intelligence & advisory | Done |
| 9 | Agentic AI assistant | Done (needs a language-model key) |
| 10 | Web admin panel | Done |

---

## Module 1 — User management & role-based field operations

**Features**
- Registration with OTP by email, CNIC and phone format checks, password policy, lockout after failed attempts
- One app with three role dashboards: landowner, manager, worker. The role comes from the JWT.
- Notification preferences: push, quiet hours, a daily email digest, SMS
- Profile, password change, data export, account deactivation
- Workers: registration, GPS check-in inside the parcel boundary (geofence), attendance
- Managers can find and hire workers who signed up themselves
- Worker performance: 1–5 star rating, feedback, recommended training, monthly trend
- Wage transparency: a day-by-day wage breakdown, and wages paid through Cropsify
- Irrigation planning (FAO-56 water balance)
- Worker interface in Urdu by default, with read-aloud and Urdu help pages
- Logged-in devices: see each phone, log out one or all

**How it is built**
- Backend modules `auth`, `users`, `workers`, `wages`, `settings`
- Geofence check in SQL with PostGIS `ST_DWithin` against the parcel boundary. The result is true, false or
  *unknown* (could not be checked).
- CNIC is encrypted with AES-256-GCM (`pii.utils.js`). A keyed hash allows exact lookup.
- Urdu text comes from ARB files built by `flutter gen-l10n`. The server also answers in Urdu, based on
  `Accept-Language`.

**Libraries:** *bcrypt, jsonwebtoken, nodemailer* (OTP email), *express-rate-limit* · app: *geolocator,
flutter_secure_storage, flutter_localizations, intl, flutter_tts, device_info_plus*

**Stored in:** `users`, `pending_registrations`, `otps`, `notification_preferences`, `workers`,
`worker_profiles`, `attendance`, wage and payout tables, device sessions

**Flaws and limits**
- SMS alerts (Twilio) are built but switched off: they need a paid account, so the message is only logged.
- There is no voice input (speech-to-text) and there are no video tutorials.
- Landowner and manager screens are still in English only.
- A worker's area is set in Edit profile. Sign-up does not ask for it, so hire matching can miss workers.
- Phone numbers are stored as plain text, because the phone number is the login ID.

---

## Module 2 — Land portfolio & crop planning

**Features**
- Register a parcel by drawing or walking its boundary on a satellite map. The server measures the area.
- Place search across Pakistan, with pasted coordinates or Google Maps links
- Cultivation history per parcel
- Crop recommendation pipeline: zone → season and feasibility → expected yield → profit → ranking, each with reasons
- Accepting a crop generates a dated seasonal plan, and its activities become tasks for the manager
- Automatic crop rotation suggestion when a season ends
- Crop calendar that moves activities around forecast rain
- Cost and profit estimate per acre
- Change the crop (replan) before sowing starts

**How it is built**
- Backend modules `parcels`, `plans`, `recommendations`, `places`, `prices`
- Area: `ST_Area(boundary::geography)`. `ST_IsValid` rejects a boundary whose edges cross (422).
- The backend builds the recommendation request **from the database row, not from the app**, and sends it
  to the **agro service** (FastAPI). The answer is stored as a snapshot.
- Wheat yield comes from a LightGBM model. Other crops use the official district → province → national
  average, reduced by the FAO-33 water-stress factor.
- `plan.generator.js` turns the plan into dated tasks. Jobs handle rescheduling for rain and closing finished seasons.

**Libraries:** backend *pg* + PostGIS · agro service *fastapi, sqlalchemy, psycopg, alembic, lightgbm, numpy* ·
app *flutter_map, latlong2, geolocator* · outside services: **ArcGIS** map tiles, **Photon (OpenStreetMap)**
place search, **AMIS.pk** market prices

**Stored in:** `cropsify_db` → `parcels` (PostGIS `boundary`), `crop_history`, `crop_recommendations`,
plans and activities, `mandi_prices` · `cropsify_agro` → crop knowledge, calendars, `rotation_rules`,
`yield_observations`

**Flaws and limits**
- There is no public PASSCO API. Prices are scraped from AMIS.pk, which covers Punjab mandis only, and 18
  of 21 crops.
- "Market trend" means today's price. There is no price forecast.
- NPK is deliberately not an input to the pipeline. "Soil recovery" comes only from the rotation rules.
- The wheat ML model is used only where a district has 5 or more past harvests. Other crops use averages.

---

## Module 3 — Satellite crop monitoring & autonomous alert agent

**Features**
- Weekly NDVI (greenness) and NDMI (moisture) for each parcel, from real Sentinel-2 imagery
- Finds stressed zones and shows each zone's area, drop, likely cause and suggested action
- Health map with the real pixels and zone outlines
- A confirmed zone goes into the Risk Log and becomes an investigation task for the manager, with no human
  in between
- "Scan this zone for disease" connects to Module 6
- Recovery check: on the next clear pass, the system checks whether the fix actually worked
- Google Maps directions to the zone

**How it is built**
- The `poll_satellite` job runs every 6 hours, and each parcel is processed once a week.
- Steps 1–2 (boundary, trim 5 m inwards) and step 7 (risk and task) run in the backend
  (`satellite.strategy.js`).
- Steps 3–6 run in the **satellite service**: fetch the imagery, compute NDVI/NDMI with clouds masked, drop
  healthy pixels (NDVI ≥ 0.40), group stressed pixels with **DBSCAN** (eps 15 m, 4 pixels), compare with the
  last pass.
- A zone is confirmed by statistical checks: it contrasts with the rest of the field, or it dropped 20% or
  more since the last pass.

**Libraries:** satellite service *fastapi, pydantic, earthengine-api* · app *flutter_map, url_launcher* ·
outside services: **Earth Search (Element 84, AWS)**, no account needed, or **Google Earth Engine**

**Stored in:** `cropsify_db` → satellite passes and zones, `satellite_parcel_status`, `risk_log`, `tasks`,
`satellite_verifications`. **The satellite service stores nothing.**

**Flaws and limits**
- **The SRS asks for a U-Net model, but none is used:** there is no labelled dataset to train one. The
  statistical checks replace it.
- The confirmation thresholds have not been tuned against ground truth.
- Earth Search is slow: about 80 seconds per pass, 5 parcels per wake-up, about 20 new parcels a day.
- Cloudy passes are skipped, so in a cloudy month a field may get no reading.
- If the service is down there is no local fallback. The parcel is marked `retry` and tried again 6 hours later.

---

## Module 4 — Manager appointment & supervision

**Features**
- Directory of managers, with search by name, speciality or email
- Three permission levels per parcel: `view_only`, `standard`, `full`
- Email invitation with a single-use link, and a web page showing the parcel
- One manager per parcel. A manager may run several parcels.
- Manager performance score, which states its basis
- Manager salary from an admin-set scale by parcel area, with payments and receipts
- Pay the manager through Cropsify: the landowner pays on Safepay, and Cropsify pays out to Easypaisa,
  JazzCash, Raast or a bank account
- In-app messaging, text and voice: landowner ↔ manager and manager ↔ worker

**How it is built**
- Backend modules `managers`, `payouts`, `messages`, `attachments`
- `parcels/parcel.access.js` is the single place that decides parcel access. A stranger gets **404, not
  403**, so the parcel's existence is not revealed.
- The owed amount is computed on the server. A manager who is owed money cannot be removed, except with
  "Pay & remove".
- Voice messages are recorded as `.m4a` and stored as attachments.

**Libraries:** *nodemailer, multer, @aws-sdk/client-s3, ws* (realtime) · app *record, just_audio,
path_provider, url_launcher* · outside services: **Safepay** checkout (sandbox), **SMTP**

**Stored in:** `parcel_managers` (unique index: one per parcel), invitations, salary and payment tables,
payouts, `messages`, `attachments` (+ the files in uploads/S3)

**Flaws and limits**
- Safepay is in **sandbox** mode. Real money flow is not live.
- The app reloads an open conversation every few seconds, which uses more data than a push-only design.
- The download button on the invitation page stays inactive until `APP_DOWNLOAD_URL` is set.

---

## Module 5 — Task management & delegation

**Features**
- Tasks and subtasks with priority, due date, and daily, weekly or monthly repeat
- Flow: pending → in progress → submitted for review → approved, or rejected with a reason
- Photo proof that the landowner can view
- The manager gives each subtask to a worker of that parcel
- Worker steps unlock in order. The last step needs a GPS photo taken inside the parcel.
- Comments between landowner and manager
- Task templates (save and reuse)
- Overdue tasks are escalated automatically
- Task report: completion rate, turnaround, overdue work, and who raised each task (person or agent)
- Works offline: ticks and photos wait on the phone and sync in order

**How it is built**
- Backend module `tasks`. `task_events` is an **append-only** history.
- The server refuses a locked step (409 `STEP_LOCKED`) and refuses "done" without the steps and the proof (422).
- The offline outbox (`data/offline/outbox.dart`) replays writes with an `Idempotency-Key`, so a retry
  never creates a duplicate.
- Every agent (satellite, disease, weather, AI) ends by creating a task here.

**Libraries:** *multer* (proof upload), *firebase-admin* (push) · app *image_picker, image* (compression),
*geolocator, flutter_tts*

**Stored in:** `tasks`, `subtasks`, `task_events`, `task_comments`, task templates, `attachments`

**Flaws and limits**
- A template cannot be applied to several parcels at once (FE-6 partial).
- There is no PDF or CSV export of the task report.
- The manager dashboard has no date filter, only a parcel filter.
- Landowner approvals do not work offline.

---

## Module 6 — Plant disease & pest monitoring

**Features**
- Take a leaf photo, and the model on the phone detects the disease: 67 classes over 10 crops
- Diagnosis: affected parts, how it spreads, favourable conditions
- Step-by-step treatment: cultural → biological → chemical, with a safety card (PPE, re-entry time,
  pre-harvest interval)
- Low confidence (below 60%): treatment is withheld, and the app offers a call to the helpline (0800-17000)
- Treatment record, follow-up rating, and an automatic re-scan task 7–10 days later
- Recurrence insight ("seen in 3 of the last 4 Rabi seasons") and prevention advice
- A high-severity disease automatically raises a risk, a treatment task and an urgent alert

**How it is built**
- On-device **TFLite** model (`cropsify_disease_b3_fp16.tflite`) run by `disease_detection_service.dart`.
  **The photo never leaves the phone.** Only the result is sent (`POST /scan/predict`).
- Treatment data: `ml/knowledge/crop_pest_disease_control.csv` → `build_treatments.py` →
  `assets/ml/treatments.json`, bundled in the app
- Disease response agent: `agents.disease.js`

**Libraries:** app *tflite_flutter, image, image_picker* · build script in Python

**Stored in:** on the phone → the model and `treatments.json` · `cropsify_db` → `scans`, `scan_treatments`,
`scan_followups` (append-only), `risk_log`, `tasks`

**Flaws and limits**
- **Accuracy is 75.1%** across all classes, and 90.3% when the user gives the crop.
- **Doses are sourced for only 26 of 57 diseases**, the pre-harvest interval for 4, and the re-entry time for
  none. The rest say "follow the label".
- There are no reference images, because none were found under a licence that allows bundling.
- "Danger" severity is a keyword rule (blight, rot, rust…), not a model output.
- Choosing a crop can make a wrong answer look certain. The app warns when the model prefers a different crop.

---

## Module 7 — Financial overview & expense approval

**Features**
- Budgets per parcel and season
- The manager submits an expense with a **mandatory receipt photo**
- The landowner approves or rejects it, with a reason
- Duplicate expenses are detected, and the landowner is warned before going over budget
- Profit and loss per crop cycle, and cost per acre across parcels
- Harvest sales record
- Vendors: on-time delivery rate, rejected share, price spread
- Export as CSV or PDF, by email, with a summary by parcel and category

**How it is built**
- Backend module `finance`. **Spending and budget use are computed on the server**: the app never states them.
- An approval that would exceed the budget returns 409 with the figures, so the landowner confirms on purpose.
- PDF is built with *pdfkit* and an embedded Noto Naskh Arabic font, so Urdu prints correctly.

**Libraries:** *pdfkit, nodemailer, multer* · app *image_picker*

**Stored in:** budgets, `expenses`, vendors, `harvest_sales`, `attachments` (receipts)

**Flaws and limits**
- Before any sale is recorded, revenue is a *projection* from the plan (it is labelled as projected).
- Landowner and manager edits to financial tables have no audit log beyond their own append-only histories.
- The PDF uses Naskh, not Nastaliq, because the font library crashes on Nastaliq. Long cells are shortened in the PDF.

---

## Module 8 — Weather intelligence & advisory

**Features**
- Current weather and a 7-day forecast for each parcel
- Extreme-weather alerts with an action for the crop and its stage, sent by push, with acknowledgement
- Two years of weather history compared with yield
- Crop calendar moved around forecast rain
- Advisory for the crop stage: irrigation, heat, cold, disease watch, spray, sowing
- Hourly spray windows ("Best 06:00–11:00")
- Weather banner on the manager's dashboard
- Agents: an irrigation task when water runs short, and a scouting task when the weather favours disease

**How it is built**
- Backend module `weather`. The `weather.jobs` job polls every 30 minutes at the boundary's centroid.
- `weather.advisory.js` uses the FAO-56 water balance (ET0 × Kc compared with soil water).
- History is backfilled from the Open-Meteo archive.

**Libraries:** backend *pg* (and the built-in `fetch`) · outside service: **Open-Meteo** (free, no key)

**Stored in:** weather readings and forecasts per parcel, weather alerts, weather history, `risk_log`,
moved plan activities

**Flaws and limits**
- The SRS names OpenWeatherMap. Open-Meteo is used instead (a deliberate divergence).
- The forecast covers 7 days only. Days 8–14 are hidden because they are unreliable.
- Canal turns (warabandi) are not modelled, and there is no soil-moisture sensor. Soil type and water
  source are assumed when not set.

---

## Module 9 — Agentic AI assistant

**Features**
- Chat in Urdu, Roman Urdu and English, with answers streamed live
- Intent and language classifier (7 intents)
- Knowledge base of 42 farming guides (4,490 passages) with cited answers `[n]`
- Advice based on the user's own farm: parcels, tasks, alerts, workers, expenses
- Daily briefing: satellite health, weather, tasks, budget
- Guided diagnosis for 7 crops (one question per turn), or referral to a scan or the helpline
- Risk agent: satellite and weather risks become tasks
- Financial and market guidance (the figures come from rules, the model only phrases them)
- **AI farm agent:** woken by triggers (daily review, weather, rain, satellite, overdue task, budget). It
  uses tools, and the landowner approves risky actions in the Agent inbox.

**How it is built**
- **Assistant service** (FastAPI, `ml/assistant-service`): classifier (logistic regression on character and
  word n-grams + e5 embeddings), hybrid search (full text + `multilingual-e5-small`, Reciprocal Rank Fusion,
  optional GPU reranker), prompt with the found passages (RAG), language model, safety rules.
- Backend `modules/assistant`: conversations, limits, routing, diagnosis trees (`diagnosis/*.json`), farm context.
- Backend `modules/agents`: triggers, queue, policy in code, approvals. Up to 4 rounds of tool calling.
- Answers stream from service to backend to app (SSE).

**Libraries:** assistant service *fastapi, sqlalchemy, psycopg, alembic, numpy, scikit-learn,
sentence-transformers (torch), httpx* · outside services: **OpenRouter** (language model; the agent uses a
Gemini Flash-Lite chain), or self-hosted **Ollama**

**Stored in:** `cropsify_assistant` → `kb_documents`, `kb_chunks`, embeddings · `cropsify_db` → conversations
and messages, `daily_briefings`, `risk_log`, agent runs, `agent_steps` (append-only), agent actions

**Flaws and limits**
- **It needs an `OPENROUTER_API_KEY`**, or the Ollama container, to answer at all.
- English questions are the weakest (recall 0.68 without the rewrite), because most guidance is in Urdu.
- The quality of the answers has not been measured by an LLM judge.
- Memory covers only the last 8 turns. There is no list of past sessions.
- The AI agent scores 83% on 35 test scenarios. It is off by default and has not yet run for a week in
  shadow mode on real farms.
- On this laptop the reranker needs the 4 GB GPU, so running two copies of the model overflows it.

---

## Module 10 — Web admin panel

**Features**
- User management: search, suspend or reactivate with a reason (emailed and audited), bulk actions, account recovery
- Content moderation: reports, Urdu/English word list, dismiss, warn or hide, appeals
- System settings: feature flags and parameters, with change history. Shows each API key's status, never its value.
- Knowledge base management: crops, calendars, rotation rules, training data, market prices, with versions and restore
- Platform analytics and system health (job runs)
- Task workflow insights and financial oversight (read-only)
- Support tickets, FAQ editor, announcements
- Data export (CSV/PDF) and scheduled email reports
- Payout issues, manager salary scale, AI agent runs

**How it is built**
- React pages in `web/src/pages/` (for example `Users.jsx`, `Moderation.jsx`, `Settings.jsx`,
  `KnowledgeBase.jsx`, `SystemHealth.jsx`, `AgentRuns.jsx`)
- Backend modules `admin`, `moderation`, `settings`, `support`, `announcements`, `reports`, `agro-admin`.
  The last one forwards knowledge-base edits to the agro service.
- `admin_audit_log` is append-only, enforced by a database trigger.

**Libraries:** *react, react-dom, react-router-dom, axios, recharts, react-hot-toast, date-fns*, Vite,
Tailwind · served by nginx · backend *pdfkit, nodemailer*

**Stored in:** `cropsify_db` → `admin_audit_log`, moderation tables, settings and history, support tickets,
announcements, report schedules · `cropsify_agro` → `kb_audit` and versioned crop data

**Flaws and limits**
- Worker rating comments can be reported, but the app has no screen where workers read them.
- Admin search by CNIC must match exactly, because CNIC is encrypted.
- Financial oversight is read-only by design. Only the landowner approves.

---

## Flaws that cut across modules

| Area | Flaw |
|---|---|
| Deployment | One PostgreSQL server for all three databases. The databases are separate, but there is one point of failure. |
| Jobs | All 15 background jobs run inside the API process. A crash or restart pauses them all. |
| App data | Many screens show `SampleData` until the first successful load, so a screen can look real before it is. |
| Payments | Safepay and payouts are in sandbox mode only. |
| SMS | Twilio is built but switched off. |
| Language | Landowner and manager screens are English only. There is no voice input. |
| Prices | Punjab only (AMIS.pk scrape). Other provinces use a placeholder. |
| iOS | Push is configured but has not been tested on an iPhone. |
