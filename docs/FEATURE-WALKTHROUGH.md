# Cropsify — Feature Walkthrough and Defence

This file takes every SRS module (M1 to M10) and every feature (FE) under it, plus the extras built
beyond the SRS. For each feature it explains in plain words:

- which screen the user acts on;
- what the app sends, and to which route;
- what the server checks;
- which tables, ML service or external API it touches;
- what comes back;
- a short **Defence** you can say if an examiner asks "why like this?".

Status words match `docs/SRS-COVERAGE.md`: **Done**, **Partial** or **Not built**. Features that are
missing are stated honestly, with the reason.

## How every feature travels

The app and the admin panel always send requests to one place, the Node API. Inside, every request passes
through the same five layers:

```
App screen → AppState → repository → ApiService  (adds "Authorization: Bearer <JWT>", refreshes it)
   → /api/v1/<route>
   → auth middleware   (who are you? is this session still live?)
   → authorize(role)   (is your role allowed here?)
   → validator         (is the input the right shape? if not: 422 + errors[{field, message}])
   → controller        (turns the HTTP request into a function call)
   → service           (business rules, plus "may you touch THIS parcel?" via parcel.access.js)
   → repository        (parameterised SQL) → PostgreSQL / PostGIS
   ← { success, message, data }
```

Some features add a hop to a Python service: crops go to the **agro service** and satellite analysis
goes to the **satellite service**. Some call an external API: Safepay, Open-Meteo, Photon, Firebase or
SMTP. Many features end by calling `notify()`, which writes an in-app notification and sends a push.

**The defence that covers almost everything:** the server never trusts the phone for a number that
matters. Area, timestamps, wages, budgets, task approval and payment status are all worked out or
re-checked on the server. That is the "trust deficit" the SRS says the product exists to remove.

---

## Module 1 — User management and role-based field operations

### FE-1 Registration and OTP · Done
- **Flow.** On `register_screen.dart` the user enters their details, and the app sends
  `POST /auth/register` with `{fullName, email, phone, cnic, password, role}`. The validator checks:
  - the CNIC is in `XXXXX-XXXXXXX-X` form;
  - the phone is in `03XXXXXXXXX` form;
  - the password has at least 8 characters, an uppercase letter and a digit.

  The service rejects any email, phone or CNIC already registered (409). It hashes the password with
  bcrypt and stores everything in `pending_registrations`, not `users`. It then emails a 6-digit OTP and
  replies `201`.
- Next, on `otp_screen.dart`, the app sends `POST /auth/verify-otp` with `{email, otp}`. The server
  allows 3 wrong tries and 3-minute codes. On success it:
  1. creates the `users` row, with the CNIC encrypted (AES-256-GCM);
  2. links any worker record that was made earlier for this phone;
  3. claims any manager invitations sent to this email;
  4. opens a session.

  It replies with `{accessToken, refreshToken, user}`, and the app stores the tokens in secure storage.
- **Login** is `POST /auth/login` with `{identifier, password}`. After 5 wrong passwords the account
  is locked for 15 minutes (423).
- **Defence.** No account exists until the email is proven, so fake sign-ups leave nothing behind.
  Identity, roles and lockout live next to the user table. We did not use Firebase Auth, because that
  would split the role rules across two systems.

### FE-2 Role-based dashboard · Done
- **Flow.** The role is inside the JWT and also saved on the phone. The app opens
  `landowner_shell`, `manager_shell` or `worker_shell` to match. The landowner's home calls
  `GET /dashboard?parcelId=`, and the server builds the overview from tasks, expenses, risks and
  weather.
- **Defence.** The screen choice is only convenience. Real role isolation is on the server:
  `authorize()` on routes, and `parcel.access.js` for each parcel. A worker's token cannot open a
  landowner endpoint even if someone types the request by hand.

### FE-3 Notification preferences · Done
- **Flow.** Settings call `GET`/`PUT /users/me/notifications` with
  `{push_alerts, email_digest, sms_alerts, quiet_hours_start, quiet_hours_end}`. These are stored in
  `notification_preferences`. From then on, every `notify()` call:
  1. always writes the in-app row;
  2. sends a push only if push is on and it is not quiet hours, unless the alert is urgent;
  3. leaves email to a 19:00 digest job;
  4. sends an SMS only for urgent alerts. The Twilio code is written but switched off, because every
     text costs money.
- **Defence.** Preferences change how a message is *delivered*, never whether it is *recorded*. A
  landowner who mutes push can still find the expense in the feed.

### FE-4 Profile and account control · Done
- **Flow.**
  - Profile: `GET`/`PATCH /users/me`.
  - Password: `PUT /users/me/password` with the current password.
  - Photo: upload with `POST /attachments`, then `PUT /users/me/photo`.
  - Email change: `POST /users/me/email` sends an OTP to the new address; `/verify` confirms it.
  - Data export: `GET /users/me/export`.
  - Deactivate: `DELETE /users/me` with password confirmation, which also revokes every session.
  - "Security & devices": `GET /auth/sessions` lists each signed-in phone with its model, city and login
    time. `DELETE /auth/sessions/:id` or `POST /auth/sessions/logout-others` logs phones out at once,
    because each access token carries a session id the server checks.
- **Defence.** A stolen phone can be signed out within seconds, not after the token expires.

### FE-5 Task and subtask management · Done → see Module 5

### FE-6 Worker registration, attendance and GPS · Done
- **Flow.**
  - **Register.** The manager sends `POST /workers` with `{parcelId, fullName, phone, dailyWagePkr,
    lateDeductionPct, shiftStart}`, which needs write access to the parcel. If a worker with that phone
    signs up later, their login is linked automatically.
  - **Hire.** A manager can also hire workers who signed up themselves:
    `GET /workers/directory` (manager only).
  - **Check in.** On `worker_attendance_tab.dart` the worker sends `POST /workers/attendance/check-in`
    with `{lat, lng, occurredAt?}` and an `Idempotency-Key`. PostGIS runs `ST_DWithin` against the
    parcel boundary with 100 m tolerance and stores the point, the distance and `is_within_geofence`.
    Being outside is recorded and the managers are notified; the check-in is not refused. Lateness is
    measured against the worker's shift start.
  - **Offline.** Check-ins queued offline keep the phone's time only if it is within the last 48 hours,
    and are marked `recorded_offline`.
  - **Corrections.** The manager sends `PATCH /workers/attendance/:id` with `{status, reason}`. A reason
    is required and stored.
- **Defence.** Attendance is a GPS fix checked inside a polygon, not a manager's word. That is the
  first "proof of work" the SRS asks for. Recording mismatches instead of blocking them means a
  weak-signal day becomes evidence the manager can look into, not a lost day's pay.

### FE-7 Worker performance and feedback · Done
- **Flow.** `POST /workers/:id/ratings` with `{stars 1-5, feedback ≥ 10 chars}`, and
  `GET /workers/:id/ratings`. Attendance and task completion appear beside the ratings.
- **Defence.** The minimum feedback length stops one-tap ratings with no reason.

### FE-8 Expense recording and budget · Done → see Module 7

### FE-9 Crop monitoring and irrigation planning · Partial
- **Built:** disease scans (M6), the seasonal calendar (M2), and an irrigation **advisory** from an
  FAO-56 water balance (M8 FE-5).
- **Not built:** a dedicated irrigation-planning schedule.
- **Defence.** Irrigation advice already rests on real data: crop water use and the parcel's soil. A
  schedule is the next layer on top of it.

### FE-10 Weather alerts · Done → see Module 8

### FE-11 Wage and payment transparency · Done
- **Flow.** `GET /workers/:id/wages?month=`. A worker can always see their own wages; others need
  parcel read access. The server counts the month's attendance days and applies `WAGE_RULES`:

  | Day status | Pay |
  |---|---|
  | present | full daily wage |
  | late | wage minus the late-deduction % |
  | absent | 0 |
  | leave | 0 |

  It returns a **day-by-day** breakdown plus totals.
- **Defence.** Wages are worked out on the server from GPS attendance, so neither side can inflate
  them, and a disputed total can be traced to the exact day.

### FE-12 Urdu worker interface and tutorials · Partial
- **Built:** worker screens and worker FAQs are written in Urdu.
- **Not built:** a translation (i18n) layer, text-to-speech or voice guidance.
- **Defence.** Urdu was put on the screens of the least-literate role first. A proper translation layer
  is future work.

---

## Module 2 — Land portfolio and crop planning

### FE-1 GPS land registration and automatic area · Done
- **Flow.**
  1. On `add_parcel_screen.dart`, place search calls `GET /places/search?q=`. The server forwards it to
     Photon (OpenStreetMap) and caches the answer.
  2. The user taps the field's corners, and the app sends `POST /parcels` with `{name, location, soilType,
     phLevel, soilEcDsM, nitrogen, phosphorus, potassium, irrigation, coordinates:[{lat,lng}...]}`.
  3. The server checks the plan limit (Free 2 parcels, Pro 8; otherwise 402 `PLAN_LIMIT`).
  4. Inside one transaction, PostGIS builds the polygon, rejects crossed lines with `ST_IsValid` (422 on
     `coordinates`) and measures the area with `ST_Area(::geography)`. The row is stored with `boundary`
     and `area_acres`.
  5. The server replies with the parcel and its **server-measured** area. Any `areaAcres` the app sends
     is ignored.

  Redrawing later (`PATCH /parcels/:id`) re-measures the area the same way.
- **Defence.** Area drives cost, revenue and profit, so the phone must not be able to inflate it.
  PostGIS measures on the earth's curved surface (geography), not on flat degrees.

### FE-2 Cultivation history · Done
- **Flow.** `POST /parcels/:id/history` with `{cropName, season, year, yieldMds, notes}` writes to
  `crop_history`. The recommender later reads the last three crops to apply rotation rules.
- **Defence.** History is not just a record. It feeds the next decision.

### FE-3 Autonomous crop selection and seasonal planning agent · Done
- **Flow.**
  1. On `crop_plan_screen.dart` the app sends `POST /recommendations` with `{parcelId, season?}`
     (landowner only).
  2. The server builds the request **from the database row**: soil, pH, salinity, irrigation, measured
     area, boundary and previous crops. It sends this to the **agro service** `POST /recommend` with a
     service token.
  3. The agro service runs four stages:
     - **Zone and feasibility:** finds the agro-ecological zone; filters by season, soil, pH, salinity,
       water and rotation; records a reason for every exclusion.
     - **Yield:** a LightGBM model for wheat; for other crops, a district → province → national average,
       cut for water stress using FAO-33.
     - **Economics:** yield × market price − input cost, × area.
     - **Ranking:** 0.5 × suitability + 0.5 × profit share.
  4. Node stores the full answer as a **snapshot** in `crop_recommendations` and returns it.
- **Accepting a crop.** `POST /recommendations/:id/accept` with `{cropId}`:
  - `plan.generator.js` dates every activity: sowing, irrigation, fertiliser, pest control, weeding,
    harvest.
  - If the parcel has a manager, the plan is `active` and the next 14 days of activities become **tasks
    assigned to that manager**.
  - If not, the plan waits as `awaiting_manager` and starts by itself when a manager joins.
  - Before sowing, `POST /plans/:id/replan` swaps the crop.
- **Defence.** A recommendation that cannot be traced is a liability, so every crop carries its reasons
  and the snapshot never changes when prices or models change later. The agent is genuinely autonomous:
  after one "accept", tasks reach the manager with no further landowner input.

### FE-4 Autonomous crop rotation · Partial
- **Built:** `rotation_rules` filter crops during ranking, using the last three crops.
- **Not built:** an automatic "season ended, here is your next crop" trigger.
- **Defence.** Rotation is already enforced at the point of choice. The automatic trigger is a
  scheduling addition on top of an existing rule.

### FE-5 Crop calendar with weather adjustment · Done
- **Flow.**
  - `GET /plans/calendar` lists the dated activities.
  - The `reschedule_for_weather` job (every 3 hours) moves activities around forecast rain and logs why
    in `risk_log`.
  - The user can move one by hand with `PATCH /plans/activities/:id` and `{scheduledDate, reason}`, or
    turn one into a task with `POST /plans/activities/:id/task`.
  - The `assign_activities` job (every 6 hours) keeps creating tasks for the next fortnight.
- **Defence.** A calendar that ignores the forecast is a printout. Every move is stored with its
  reason, so it can be audited.

### FE-6 Cost and profit estimates · Done
- **Flow.** Part of FE-3 (economics stage). Prices: `GET /prices`, `/prices/:cropId/history` and
  `/prices/:cropId/markets`, for landowners and managers. These are forwarded to the agro service. The
  `import_market_prices` job reads AMIS.pk mandi rates every 6 hours, and the median becomes the
  province price.
- **Defence.** Profit uses real mandi prices and the server-measured area, and it shows a P10–P90 range
  instead of one falsely precise number. There is no public PASSCO API, so AMIS is the honest source.

---

## Module 3 — Satellite crop monitoring and autonomous alert agent · Done

### FR3.1–3.5 Weekly NDVI/NDMI, stressed zones, zone detail, health map, Risk Log
- **Flow (no user action needed).** The `poll_satellite` job wakes every 6 hours and picks parcels not
  analysed in 7 days. For each parcel:
  1. PostGIS takes the boundary and shrinks it 5 m inwards in the right UTM zone, so edge pixels drop
     out.
  2. Node sends the trimmed shape and a date window to the **satellite service**
     `POST /api/v1/analyse` with a service token.
  3. The service fetches Sentinel-2 imagery (Earth Search by default, Earth Engine if configured) and
     works per 10 m pixel:
     - masks clouds; a pass more than 60% cloudy is marked "cloudy";
     - computes NDVI and NDMI;
     - keeps the stressed pixels (NDVI < 0.40);
     - groups them with **DBSCAN**;
     - drops zones under 0.1 ha;
     - rates severity;
     - guesses the likely cause (water stress, rapid decline or weak growth);
     - **confirms** a zone only if it is ≥ 0.15 NDVI below the rest of the field, or ≥ 20% below the
       previous pass.
  4. Node stores `satellite_scenes` and `satellite_zones`, and updates `parcels.ndvi_score`.
  5. For each confirmed zone it writes `risk_log`, creates an **investigation task for the manager**,
     and sends `satellite_anomaly` (urgent) to the owner and the manager.
- **Reading it.** `GET /satellite/parcels/:id` (pixels and zones for `health_map_screen.dart`),
  `GET /satellite/parcels/:id/history` and `GET /satellite/zones/:id` (area, drop, cause, action, maps
  link). The Risk Log is `GET /risks`, `GET /risks/summary` and `POST /risks/:id/resolve`.
- **Defence.**
  - This is the agentic loop the SRS sells: anomaly → task → named manager, with no landowner step.
  - DBSCAN needs no training data; there is no labelled Pakistani anomaly dataset for a U-Net. That is
    why confirmation uses two stated statistical checks, and the stored `confirmation` text says which
    one fired. The divergence is declared, not hidden.
  - The service is stateless, so it can be scaled or replaced without touching data.
  - Clouds are reported as a limitation, never as a confident reading.

### FE-4 Navigate to the zone · Partial
- The task and the map carry coordinates and a Google Maps link. There is no in-app turn-by-turn
  navigation.

---

## Module 4 — Manager appointment and supervision · Done

### Search, profile, invite, accept, assign, permissions
- **Flow.**
  - **Search and profile.** `GET /managers/search?q=` (landowner) and `GET /managers/:id`.
  - **Invite.** `POST /managers/invitations` with `{parcelId, email|phone, permissionLevel, maxExpenseAmount,
    canCreateTasks, monthlySalaryPkr, budgetPkr}`. The server creates a 32-byte random token, stores only
    its hash, sets a 7-day expiry and emails a link to `/invite/<token>`. That page shows the parcel's
    boundary, area and budget.
  - **Accept.** `POST /managers/invitations/accept` with `{token}` (manager), or automatically at
    sign-up with the invited email. This creates `parcel_managers`, starts the salary record, and
    starts any plan that was waiting for a manager.
  - **Assign directly.** `POST /managers/assignments`. Change or remove with `PATCH` or `DELETE`
    `/managers/assignments/:id`.
  - **Permission levels.** `view_only` (read), `standard` (read and write), `full` (read, write and
    manage), plus a per-expense ceiling and a "can create tasks" switch. Every module checks these
    through `parcel.access.js`.
- **Defence.**
  - **One manager per parcel** is a unique index in the database, so two taps can never assign two
    people.
  - Strangers get 404, not 403, so they cannot even confirm a parcel exists.
  - The landowner keeps the decisions that matter: approvals and removal.

### Performance and ratings
- `GET /managers/:id/performance` scores the manager with fixed weights (`SCORE_WEIGHTS` in
  `manager.service.js`):

  | Part | Weight |
  |---|---|
  | task completion | 40% |
  | timeliness | 25% |
  | expense accuracy | 15% |
  | landowner rating | 20% |

  The reply says what the score is based on. `POST /managers/:id/ratings` adds a monthly star rating.
- **Defence.** A score built from four tasks says so, rather than pretending to be a judgement.

### Manager salary (beyond the SRS)
- `PUT /managers/assignments/:id/salary`, `POST .../payments`, `POST .../payments/:paymentId/void`,
  `POST .../settle`, and `GET /managers/me/pay` for the manager. The suggested salary comes from an
  admin-published scale applied to the **measured** parcel area. Earned, paid and owed are worked out
  on the server. Payments are voided, never deleted.
- **Defence.** Money owed is derived, not typed, and the history cannot be erased.

### In-app messaging
- **Flow.**
  - `GET /messages/contacts` returns only the people the server allows: landowner ↔ manager and
    manager ↔ worker, never landowner ↔ worker.
  - `POST /messages/threads` with `{parcelId, userId}` opens or reuses the thread.
  - `POST /messages/threads/:id` sends `{kind:'text', body}` or `{kind:'voice', attachmentId,
    durationMs}`, with an Idempotency-Key.
  - The thread screen polls `GET /messages/threads/:id` every 5 seconds, and
    `POST /messages/threads/:id/read` sets `read_at` (read receipts).
  - A push (`message_received`) brings the other person to the thread.
- **Defence.**
  - Every read re-checks that the caller is still on the parcel, so a removed manager loses the
    conversation at once.
  - Polling was chosen over WebSockets because it needs no extra server, which is enough at this scale.

---

## Module 5 — Task management and delegation · Done
- **Flow.**
  1. **Create.** `POST /tasks` with `{parcelId, title, instructions, successCriteria, priority, dueAt,
     assignedTo, blockedBy, recurrence}`. The landowner always can; a manager needs write access and
     the "can create tasks" switch. The assignee must have access to the parcel, and dependency loops
     are refused. Tasks also come from agents: the calendar (M2) and the satellite job (M3).
  2. **Split.** The manager adds jobs with `POST /tasks/:id/subtasks` and gives them to workers who are
     on that parcel.
  3. **Worker.** `GET /tasks/subtasks/mine`, then `PATCH /tasks/subtasks/:id` with `{isDone:true}`. A
     worker can only tick their own job, never rewrite it.
  4. **Proof.** Upload a photo with `POST /attachments` (`kind: task_proof`, optional GPS and capture
     time; the file type is checked by its bytes), then attach it with `POST /tasks/:id/attachments`.
  5. **Submit.** `POST /tasks/:id/submit`. This is **refused without at least one photo**. The status
     changes with a compare-and-set update, and a `task_events` row is written in the same transaction.
     The landowner is notified.
  6. **Review.** `POST /tasks/:id/approve`, or `POST /tasks/:id/reject` with a required `{reason}`. This
     is landowner only, and the manager is notified.
  7. **Escalate.** A job every 30 minutes escalates tasks overdue by more than 24 hours to the landowner
     (urgent).

  The states are: pending → in_progress ⇄ done → pending_review → approved, or needs_redo (back round).
  The landowner can cancel any live task.
- **Defence.**
  - Completion is a timestamped, GPS-tagged photo, not a phone call.
  - The rules are written as data (`TRANSITIONS`), so they can be read and tested.
  - The compare-and-set update means two people clicking at once cannot both win.
  - The history in `task_events` only ever grows.

---

## Module 6 — Plant disease and pest monitoring

### FE-1 Image-based detection · Done
- **Flow.**
  1. On `crop_scan_screen.dart` the user takes a photo and picks the crop.
  2. The **TFLite model runs on the phone** (67 classes, 300 px input) and returns the top 5 with
     confidence.
  3. The app sends `POST /scan/predict` with `{parcelId?, crop, disease, rawLabel, confidence, status,
     top5}`. The server only checks the caller can read the parcel and stores the row in `scans`.
  4. History is `GET /scan/history`.
- **Defence.**
  - A 2 MB photo on rural 3G is the request most likely to fail, and diagnosis is needed in the field.
    On-device inference works offline and the photo never leaves the phone.
  - The cost is a 21 MB model in the app, an accepted trade-off.
  - The screen shows the model's stated accuracy (75.1% overall, 90.3% when the crop is given) instead
    of hiding it.

### FE-2 Detailed diagnostics · Not built
- There is no disease knowledge base on the server. The screen says so rather than inventing details.

### FE-3 Treatment recommendations · Partial
- **Built:** step-by-step treatment (cultural → biological → chemical) for all 57 disease classes, from a
  table bundled in the app (`ml/knowledge/` → `assets/ml/treatments.json`). A **"Create treatment task"**
  button calls `POST /tasks` carrying the diagnosis and the steps.
- **Not built:** the task is created only when the user taps the button. No automatic risk entry or
  `disease_detected` alert exists yet.

### FE-4 Safety and IPM · Partial
- **Built:** the order of steps follows IPM (cultural first, chemical last), and the chemical step warns
  about registered products, label dose and pre-harvest interval.
- **Not built:** PPE or re-entry guidance.

### FE-5 Detection and treatment history · Partial
- **Built:** every scan is stored with its top 5.
- **Not built:** a record of what was applied and whether it worked.

### FE-6 Preventive recommendations · Not built

### FR6.6 Low-confidence handling · Done
- Below 60% confidence the result is marked uncertain, treatment is withheld, and the screen offers a
  tap-to-call to the agriculture helpline.
- **Defence.** The system defers instead of giving a confident wrong answer.

---

## Module 7 — Financial overview and expense approval · Done
- **Flow.**
  1. **Receipt.** `POST /attachments` with `kind: expense_receipt`.
  2. **Submit.** `POST /finance/expenses` with `{parcelId, category, amountPkr, description,
     receiptAttachmentId, vendorId?, season?}` and an Idempotency-Key. The server checks, in order:
     - the caller has write access;
     - the receipt is the caller's own upload;
     - the amount is within the manager's ceiling;
     - the vendor belongs to this landowner.

     It also flags a **possible duplicate** (same parcel, category and amount within a few days),
     attaches the live season budget, and stamps `submitted_at` itself (any client time is ignored).
     The landowner is notified.
  3. **Approve.** `POST /finance/expenses/:id/approve` (landowner only). If approving would cross the
     budget's alert threshold (default 80%) for the first time, the server replies **409
     `BUDGET_THRESHOLD`** with the numbers. The app asks the landowner and resends with
     `{confirm:true}`. The update only succeeds while the expense is still `pending`, so the same
     expense can never be approved twice.
  4. **Reject.** `POST /finance/expenses/:id/reject` with a required `{reason}`.
  5. **Overview.** `GET /finance/summary` returns approved, pending and rejected totals, by category,
     and remaining budget. `GET /finance/export` returns a CSV. Budgets: `GET`/`POST /finance/budgets`,
     `PATCH /finance/budgets/:id`. Vendors: `/finance/vendors`.
- **Defence.**
  - No claim exists without a receipt.
  - Totals are never stored; they are summed from approved rows every time, so they cannot drift or be
    edited.
  - The landowner alone approves, and there is no endpoint to edit or delete an expense.

---

## Module 8 — Weather intelligence and advisory · Done

### FE-1 Current weather and 7-day forecast per parcel
- **Flow.** The `poll_weather` job runs every 30 minutes. It calls **Open-Meteo** for each parcel's
  centroid and stores `weather_observations` and `weather_forecasts`. `GET /weather/parcels/:id`
  serves from that store. If the reading is older than 30 minutes, the server fetches it first. If the
  provider is down, the reply says `stale: true` with its age. `GET /weather/parcels` returns every
  parcel at once, for the switcher.
- **Defence.** Days 8–14 are not shown on purpose, because their forecast skill is poor. An old reading
  is labelled old, never shown as current.

### FE-2 Extreme-weather alerts
- **Flow.** After each poll, the forecast is checked for storm, frost, heatwave, heavy rain and high
  wind. Each alert is stored once per parcel, event and date. An urgent push is sent with a
  crop-and-stage-specific action. `GET /weather/alerts` lists them and
  `POST /weather/alerts/:id/acknowledge` records who saw them.
- **Defence.** Urgent alerts ignore quiet hours, because a frost warning is useless the next morning.

### FE-3 Two years of history and crop performance
- **Flow.** The `backfill_weather_history` job pulls two years from the Open-Meteo archive.
  `GET /weather/parcels/:id/history` compares this season with past seasons and their yields.

### FE-4 Calendar sync
- See M2 FE-5. Moved activities are listed with old → new date and the reason.

### FE-5 Crop-stage advisory
- **Flow.** `GET /weather/parcels/:id/advisory` uses `weather.advisory.js`:
  - irrigation need from an **FAO-56** water balance (ET0 × crop coefficient for the stage, against the
    soil's available water);
  - heat and cold checked against the crop's own limits;
  - disease-weather watch;
  - planned spraying or harvest checked against the forecast.

  Each item states its basis.
- **Defence.** The advice is explainable. Every line says what it rests on, and any assumption is
  named.

### FR8.10 Spray windows and FR8.11 multi-parcel
- `GET /weather/parcels/:id/spray-windows` rates hourly wind and rain chance and gives the best calm,
  dry run of hours. The parcel switcher lets the user move between parcels.

---

## Module 9 — Agentic AI assistant · Partial

### FE-2 Daily briefing · Done
- **Flow.** The `daily_briefings` job checks every 30 minutes and acts at 07:00 Pakistan time. It
  composes each landowner's morning summary (tasks, money, risks, weather), stores it in
  `daily_briefings` and sends a notification. `GET /dashboard/briefing` and
  `GET /dashboard/briefings` read it back.

### Risk agent · Done
- Satellite and weather agents write to `risk_log` and create tasks (see M3 and M2 FE-5).

### Chat assistant (NLP and retrieval) · Not built
- `ai_chat_screen.dart` still shows sample data.
- **Defence.** The assistant needs the farm data to exist first. That is why it is last in the build
  order (`docs/GOAL.md`). The `agro_kb` knowledge base is ready as its retrieval source.

---

## Module 10 — Web admin panel (React)

Every admin route is behind `authenticate` and `authorize('admin')`. The panel stores its token and sends
it like the app does.

| FE | Feature | Flow | Status |
|---|---|---|---|
| 1 | User management | `GET /admin/users?search&role&status`, `GET /admin/users/:id`, `PATCH /admin/users/:id/status` with `{isActive, reason}`. Suspending revokes all sessions, emails the reason, and writes `admin_audit_log` (which a database trigger makes append-only) | Done |
| 2 | Content moderation | — | Not built |
| 3 | System configuration | — | Not built |
| 4 | Knowledge-base management | `/api/v1/admin/agro/*` is passed to the agro service's `/admin/*` with a **separate admin token**. The admin's id is taken from the JWT, never the request body. Every edit is versioned and logged in `kb_audit`. Covers crops, calendar, zones, training yields, prices, AMIS import, and training or activating yield models | Done |
| 5 | Platform analytics and system health | `GET /admin/stats`, `GET /admin/insights/jobs` (read from `job_runs`; a job that has not run for twice its interval is flagged stale) | Done |
| 6 | Task workflow insights | `GET /admin/insights/tasks`, broken down by who raised each task (landowner, manager, calendar, satellite) | Done |
| 7 | Financial oversight | `GET /admin/insights/finance`, read-only on purpose; approval stays with the landowner | Done |
| 8 | Support and help | See "Help and support" below | Done (no announcements) |
| 9 | Data export and reports | Per-user export exists; no admin export or scheduled reports | Partial |

- **Extra.** `PUT /admin/users/:id/plan` grants or revokes Pro. `POST /admin/manager-salary-scale`
  publishes the salary scale. `GET /admin/audit` shows the audit log.
- **Defence.** Admins oversee, they do not edit farms. Every admin action is in a log that the
  database itself refuses to modify.

---

## Beyond the SRS

### Billing (Free / Pro through Safepay)
- **Flow.**
  1. `POST /billing/checkout` (landowner). The server first asks Safepay about any older unfinished
     payment, so nobody pays twice. It then creates a `payments` row with the amount from `plans.js`,
     never from the app. It opens a Safepay session (`/order/payments/v3`), gets a checkout token, and
     returns `checkoutUrl`.
  2. The app opens Safepay's page in the browser and the card is typed **there**.
  3. Safepay sends the browser back to `/billing/safepay/return/:ref`. The server **asks Safepay
     itself** about the tracker and accepts only `TRACKER_ENDED` for the exact amount in PKR.
  4. In one transaction the payment becomes `paid` and `subscriptions.paid_until` moves forward 30
     days.
  5. A signed webhook (HMAC-SHA512), the app's `POST /billing/refresh` and an hourly job all trigger
     the same check.
- **Defence.** The card never reaches our server. A return URL or webhook on its own proves nothing,
  because only Safepay's own answer grants Pro.
- **Known issue to fix:** the public cancel link can mark a payment as failed before it completes
  (review, H1).

### Help and support
- **Flow.**
  - `GET /support` returns FAQs for the user's role (Urdu for workers) and contact details.
  - `POST /support/tickets` with `{topic, subject, message, diagnostics, attachmentId?}`. At most 5 may
    be open. **Priority is set by the server** from the topic and urgent words.
  - Admins use `GET /admin/support/tickets` (the queue), `POST .../messages` (reply, which pushes and
    emails the user) and `POST .../resolve`. The user rates the answer once it is resolved.
- **Defence.** Users cannot mark their own ticket "urgent". Phone diagnostics are filtered to known
  fields.

### Offline sync
- **Flow.**
  - Reads are cached per URL on the phone.
  - Writes queue in `outbox.dart` and replay every 30 seconds, on resume or on reconnect, each with an
    `Idempotency-Key`.
  - The server stores the first successful reply per (user, key) in `idempotency_keys` and returns it
    for any retry, so nothing runs twice.
- **Defence.** Rural signal drops replies, not just requests. Retries must therefore be safe, and this
  makes them safe.

### Files and attachments
- **Flow.**
  - `POST /attachments` uses multer in memory, allows 10 MB and one file, and decides the type from the
    file's first bytes. A mismatch with the claimed type is refused.
  - The storage key is a random UUID, kept on the local disk or in S3.
  - `GET /attachments/:id/file` is allowed only if the caller may see the linked task, expense,
    thread, ticket or profile. Otherwise it returns 404.
- **Defence.** Users never control file names, so they cannot use path tricks. Each kind of file has its
  own read rule.

---

## One-paragraph answer for "explain your architecture"

> Cropsify is a layered Node/Express API in front of PostgreSQL with PostGIS. A Flutter app serves three
> field roles and a React panel serves admins. Two private FastAPI services hold the Python work: crop
> recommendation and satellite analysis. Every request goes through authentication, role checks,
> validation, a service with business rules, and a repository with parameterised SQL. The server
> derives every number that matters: parcel area from PostGIS, wages from GPS attendance, budget use from
> approved receipts, and payment status from Safepay itself. Agents then turn satellite anomalies,
> weather and accepted crop plans into tasks for a named manager, without the landowner having to step
> in.
