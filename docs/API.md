# API reference

Base URL `/api/v1`. All traffic is HTTPS in deployment (CI-1); JSON in, JSON out (CI-2).
Source of truth: `backend/src/modules/*/*.routes.js`.

## Envelope

Every response, success or failure, uses the same shape (`backend/src/utils/response.utils.js`):

```jsonc
// success
{ "success": true, "message": "Parcels fetched", "data": { "parcels": [ … ] } }

// failure
{ "success": false, "message": "Validation failed",
  "errors": [ { "field": "coordinates", "message": "Boundary lines cross each other. Please redraw the parcel." } ] }
```

- `errors[]` is present only for field-level failures. It is produced by `validate.middleware` **and** by
  any service that throws an error carrying `err.errors` (forwarded for 4xx by `error.middleware`).
- **Language.** With `Accept-Language: ur` (the app sends it while a worker uses it in Urdu), `message` and
  each `errors[].message` come back in Urdu when `src/utils/i18n.utils.js` has a line for that exact text —
  today the worker's own paths: check-in, check-out, `/tasks/subtasks/mine` and marking a job done. Anything
  else stays English. Clients show the server's text as sent and never translate it themselves.
  The Flutter client reads exactly this via `AppException.errorFor('<field>')` — **do not invent a second
  error shape.**
- Machine-readable context (`code`, `attemptsRemaining`, `lockedUntil`, …) is merged into the body root
  via `err.details`, so clients can drive UI state without parsing prose.
- Payload keys are **snake_case** (they come straight from `pg`), while request bodies are **camelCase**.
  `parcels` returns `area_acres`; the request that created it sent `areaAcres`. This asymmetry is
  intentional and the Dart models depend on it.

## Offline writes — `Idempotency-Key`

The app queues field work while there is no signal and sends it when the connection returns. On a weak
connection a request often reaches the server while the reply never reaches the phone, so the phone sends it
again. These routes accept an **`Idempotency-Key: <uuid>`** header (the queue item's id):

`POST /workers/attendance/check-in` · `/check-out`, `PATCH /tasks/subtasks/:id`, `POST /tasks/:id/attachments`,
`POST /tasks/:id/submit`, `POST /attachments`, `POST /finance/expenses`, `POST /messages/threads/:id`.

- First request with a key: runs; a **2xx** reply is stored (`idempotency_keys`, kept 7 days).
- Same key again (same user): the stored reply is returned with `Idempotent-Replay: true`; nothing runs twice.
- A request that failed (non-2xx) is forgotten, so its retry runs normally.
- Same key still running → **409**; same key for a different method/path → **422** on `Idempotency-Key`;
  a key that is not a UUID → **422**. Keys are per user. No header → unchanged behaviour.

## Status codes

| Code | Used for |
|---|---|
| 200 / 201 | success |
| 400 | malformed request that is not field-level |
| 401 | missing, invalid or expired token |
| 402 | `code: PLAN_LIMIT` — the owner's plan does not allow it (a 3rd parcel on Free, a 9th on Pro); also `limit`, `plan`, `max`. Nothing was written |
| 403 | authenticated but wrong role |
| 404 | not found, **or owned by someone else** — never reveal existence |
| 409 | unique violation (`pg` 23505) |
| 422 | validation failure — the only code that carries `errors[]` |
| 429 | rate limited |
| 500 | unexpected; message is replaced with "Internal server error" unless `err.expose` |

## Auth

JWT bearer. Access token 15 m, refresh 7 d (`JWT_ACCESS_EXPIRES_IN` / `JWT_REFRESH_EXPIRES_IN`).
Payload: `{ sub: userId, role, email, sid }` — `req.user.sub` is the user id everywhere downstream; `sid` is the
session (one sign-in on one phone). `auth.middleware` refuses a token whose session was logged out with
**401 `code: SESSION_ENDED`** at once (15 s cache, cleared on logout); tokens without `sid` (issued before
sessions) are accepted until they expire.

Rate limits: `/auth/*` 300 req/15 min in dev, 40 in production (`AUTH_RATE_LIMIT_MAX`);
everything under `/api/v1` 200 req/15 min.

| Method | Path | Auth | Notes |
|---|---|---|---|
| POST | `/auth/register` | — | Creates a `pending_registrations` row and sends an OTP; no `users` row yet |
| POST | `/auth/verify-otp` | — | Promotes the pending row to a user and returns a token pair |
| POST | `/auth/resend-otp` | — | Capped by `OTP_MAX_RESEND_ATTEMPTS` + cooldown |
| POST | `/auth/login` | — | Locks the account for 15 min after 5 failures (NFR-S2). An email or phone with no account (and no pending sign-up) is 404 `code: ACCOUNT_NOT_FOUND`, so the app can offer "Create account"; a wrong password stays 401 `INVALID_CREDENTIALS` with `attemptsRemaining`. Optional `deviceName` ("Samsung Galaxy A51 · Android 13") starts a named session; optional `deviceId` (the app's random install id, 16–64 of `[A-Za-z0-9_-]`) makes it replace this account's earlier sessions on the same phone — same id, or same specific model name — so a phone is listed once. `verify-otp` takes both |
| POST | `/auth/refresh` | refresh token | Rotates; the old hash is revoked |
| POST | `/auth/logout` | access | Ends this phone's session (its `refreshToken`) — or every session with `logoutAll`; the phones logged out lose their push registrations |
| GET | `/auth/sessions` | access | Security & devices: `[{ id, deviceName, location, startedAt, lastActiveAt, current }]`, live sessions only, this phone first |
| POST | `/auth/sessions/logout-others` | access | Log out every phone except this one → `{ count }` |
| DELETE | `/auth/sessions/:id` | access | Log out one phone (404 if not the caller's) |
| PUT | `/auth/sessions/current/location` | access | `{ location }` — the phone's GPS-named city; replaces the IP-based guess (ip-api.com, public IPs only, background) |
| POST | `/auth/forgot-password` · `/auth/reset-password` | — | Emailed link. An email with no account is 404 `code: ACCOUNT_NOT_FOUND` (a deactivated one 403 `ACCOUNT_DEACTIVATED`) and nothing is sent; the same check applies to `/auth/forgot-password-otp` |
| POST | `/auth/forgot-password/me` | access | The same emailed link, sent to the signed-in account's own address ("Forgot password?" on Change password). Returns `email`. When that link is used, this session stays signed in and every other device is signed out; a link from `/auth/forgot-password` still signs out all of them |
| POST | `/auth/forgot-password-otp` · `/auth/reset-password-otp` | — | OTP variant for the mobile app |

## Users — `/users` (all authenticated, self-scoped)

| Method | Path | Notes |
|---|---|---|
| GET / PATCH | `/users/me` | Profile. PATCH takes `fullName`, `phone`, `qualification` (≤120 chars; send `""` to clear, omit to keep) and `lang` (`en`\|`ur`, else 422 `field: lang`) and returns `user` with `qualification`, `photo_id` and `lang`. `lang` is `null` until chosen — the app then uses the role default (Urdu for a worker); it is also returned on `/auth/login` so it follows the user to a new phone |
| PUT | `/users/me/password` | `currentPassword`, `newPassword`. Wrong current → 400 `field: currentPassword`; same as current → 422 `field: newPassword` |
| PUT / DELETE | `/users/me/photo` | PUT `{ attachmentId }` — a `profile_photo` attachment this user uploaded (anything else is 404 `field: attachmentId`). The replaced or removed picture is deleted, file and row. Returns `user` |
| POST | `/users/me/email` | `{ newEmail, password }` → mails a 6-digit code to `newEmail`; the account keeps its email until it is confirmed. Wrong password 400 `field: password`; address in use 409 `field: newEmail`; mail failure 503 with nothing left pending. Rate-limited like auth |
| POST | `/users/me/email/verify` | `{ otp }` → moves the account and returns `user`; the old address gets a notice. Wrong code 400 `field: otp`; `OTP_MAX_ATTEMPTS` wrong codes 429 `OTP_ATTEMPTS_EXCEEDED`; expired 400 `OTP_EXPIRED`. Either ends the request |
| GET / PUT | `/users/me/notifications` | `preferences` (`push_alerts`, `email_digest`, `sms_alerts`, quiet hours) and, on GET, `channels: { push, email, sms, phone }` — what this server can deliver on. PUT changes only the fields sent; an explicit `null` clears quiet hours. Each switch is acted on: push (FCM, respects quiet hours unless urgent), email (the 19:00 PKT daily summary, `jobs/digest.jobs.js`, only on days with news, once a day via `email_digests`), SMS (urgent types only, Twilio — **written but off** until `TWILIO_*` are set; logs what it would send) |
| GET | `/users/me/export` | User's own data (FR1.4) |
| DELETE | `/users/me` | Deactivate |

## Parcels — `/parcels` (authenticated, owner-scoped)

| Method | Path | Notes |
|---|---|---|
| GET | `/parcels` | Active parcels for the caller |
| POST | `/parcels` | Create. A parcel with a boundary gets its first satellite scan (NDVI / NDMI) started by the server right after the response; from then on the weekly `poll_satellite` schedule takes over |
| GET | `/parcels/:id` | Includes `crop_history` |
| PATCH | `/parcels/:id` | Partial, owner only. `location`, `phLevel`, `soilEcDsM` and N/P/K accept `null` to clear a value entered by mistake. New `coordinates` re-measure the area |
| DELETE | `/parcels/:id` | Soft delete |
| POST | `/parcels/:id/history` | Add a past season |

**Geometry contract** — the rules here are load-bearing, see `parcel.geometry.js`:

- `coordinates` is `[{lat, lng}]`, open or closed; the server closes the ring. Minimum 3 distinct points,
  maximum 1000.
- The server builds a `geometry(Polygon,4326)`, validates it with `ST_IsValid`, and measures it with
  `ST_Area(boundary::geography) / 4046.8564224`.
- **`areaAcres` in the request is accepted and ignored.** Old clients still send it; the value never
  reaches the database. Area feeds the recommender's profit maths, so it cannot be client-controlled.
- Invalid geometry returns **422** with `errors[0].field === "coordinates"` — self-intersection gets the
  message "Boundary lines cross each other. Please redraw the parcel."
- PATCH **with** `coordinates` re-validates and recomputes both boundary and area; PATCH **without** it
  leaves shape and area untouched.
- `boundary` is **never** returned to a client. Responses carry `coordinates` and `area_acres`.

## Places — `/places` (authenticated)

The parcel map's search box. Backed by **Photon** (OpenStreetMap data, no key; `PLACES_API_BASE`
overrides it), asked in English and inside Pakistan's bounding box.

| Method | Path | Notes |
|---|---|---|
| GET | `/places/search?q=&lat=&lon=&limit=` | Search-as-you-type. `lat`/`lon` (the map's centre) rank nearby places first. Fewer than 2 characters → `[]` without asking the provider |
| GET | `/places/reverse?lat=&lon=` | The named place nearest a point, or `place: null` |

Each place is `{ name, subtitle, kind, area, district, state, lat, lon, bbox }`:
- `kind` is `city`, `village`, `region`, `road` or `landmark`, for the icon and how far to zoom.
- `subtitle` is where it is, most specific first ("Kot Addu District, Punjab").
- `district` has no "District" suffix, and Islamabad stands in for the ICT. `area` + `district` pre-fill
  the parcel's `location`, which crop plans read district candidates from.
- `bbox` is `{south, west, north, east}` when the place has an extent.

Answers are cached in memory for 24 h (500 queries), keyed by the query and the bias point rounded to
~10 km. A provider failure returns **502** "Place search is unavailable right now".

## Recommendations — `/recommendations` (landowner)

| Method | Path | Notes |
|---|---|---|
| POST | `/recommendations` | Runs the pipeline for a parcel and stores the result |
| GET | `/recommendations` | List, newest first. Rows carry `trigger` (`landowner` / `season_end`) and `source_plan_id` |
| GET | `/recommendations/:id` | One stored recommendation, with `trigger` and `sourcePlanId` |
| POST | `/recommendations/:id/accept` | Records `accepted_crop_id` + `accepted_at` and lays out the season: adds `plan`, `planActivities`, `planStatus` (`active` / `awaiting_manager`), `needsManager`, `tasksCreated`, `planConflict` |

**Next-crop suggestions (FR2.14, M2 FE-4).** When a season ends — the landowner completes it
(`POST /plans/:id/complete`), or the `close_finished_seasons` job finds its harvest activity done or the
planned harvest date more than 14 days past — the crop is written to `crop_history`, `active_crop` is
cleared, and the same pipeline runs unasked (`trigger: 'season_end'`). The crop just harvested is now the
newest `previous_crops` entry, so the agro service's rotation rules rank the next crop from it; profit
uses that day's prices. The landowner gets a `crop_suggestion` notification whose `entity_id` is the
recommendation. Nothing is accepted: accepting is the ordinary `/accept`. At most one suggestion per
season (unique `source_plan_id`); a suggestion that failed (agro service down) is retried by the job for
30 days, until the parcel has a new season.

The request sent to the agro service is built from the **parcel row**, not from client input — soil,
pH, EC, irrigation, boundary and `area_acres` all come from the database (`recommendation.service.js`).
Accepting generates the seasonal plan (FR2.12 / ER12). With a manager on the parcel it starts at once
and every activity due in the next 14 days becomes a task assigned to them; without one it is saved as
`awaiting_manager`, `needsManager: true` tells the app to ask for a manager, and the plan starts by
itself when one is assigned (`POST /managers/assignments` then returns `planStarted`), accepts an
invitation, or registers with an invited email. Each `yield_estimate` carries `method`
(`wheat_model`, `district_avg_4yr`, `province_avg_4yr`, `national_avg_4yr`, `default_estimate` — no
official district data, never labelled as model output),
`p10_kg_per_acre` / `p90_kg_per_acre` and `harvest_year`; `economics.parcel` adds `production_40kg` and
`gross_revenue_range_pkr`. `gross_revenue_*` is **revenue before costs** (`economics.labels` says so);
`profit_*` = revenue before costs − input cost, and is what the ranking uses.
`economics.input_cost_is_placeholder` flags the starter data's indicative input costs, and
`economics.price_status` (`live`, `stale`, `manual`, `placeholder`) says how far to trust the price.
Each comma-separated part of the parcel's location is tried as the district name; placement by the
boundary's coordinates is kept only when none of them is a known district.

## Scan — `/scan` (authenticated)

| Method | Path | Notes |
|---|---|---|
| POST | `/scan/predict` | **Records** a result the phone computed. No inference happens server-side. `parcelId` is optional but access-checked — a parcel the caller cannot reach is a 404 |
| GET | `/scan/history[?parcelId=]` | The caller's own scans, newest first. A scan is a person's observation, so the feed is user-scoped; with `parcelId` it is that parcel's record — every scan anyone filed there (needs read access, 404 otherwise). Each scan carries `treatments[]` (oldest first, each with `followups[]` oldest first and `rescan_task_id`) |
| GET | `/scan/:id` | One scan with its treatment chain: the caller's own, or one on a parcel they can read |
| POST | `/scan/:id/treatments` | Record what was applied. Body `{ method: cultural\|biological\|chemical, product? (required for chemical), doseText?, notes?, taskId? }`. **Write** access to the scan's parcel; a scan the caller cannot reach is 404, a view_only manager 403, a scan with no parcel 422. `parcel_id` comes from the scan and `applied_at` from the server; a client copy is ignored. `taskId` must be the task raised from this scan (`field: taskId`). 201 `{ treatment }` |
| POST | `/scan/treatments/:id/follow-up` | Rate a treatment. Body `{ effectiveness: 1–5, followUpScanId?, photoId?, notes? }`. **Read** access is enough (a rating is an observation, like a scan). The follow-up scan must be a different scan on the same parcel (`field: followUpScanId`); `photoId` must be the caller's own `treatment_photo` upload (`field: photoId`). 201 `{ followUp }` |
| GET | `/scan/insights[?parcelId=]` | Recurrence by disease × parcel × season kind: `{ insights: [{ parcel_id, parcel_name, raw_label, disease, crop, season_type: Rabi\|Kharif, seen_in, of_last, seasons[], scan_count, last_seen_at, recurring, summary }] }`. Season is derived server-side (Karachi time; Rabi Oct–Mar, "Rabi 2025-26"; Kharif Apr–Sep). `of_last` counts the last ≤4 seasons of that kind **in which the parcel was scanned at all**; healthy and <60% scans mark a season as looked at but are not sightings |
| GET | `/scan/prevention[?parcelId=]` | `{ items: [{ parcel_id, parcel_name, raw_label, disease, recurring, kind: prevention\|rotation, text, basis, source }], limitations: [] }`. `prevention` items come from the disease table's `prevention` column for every disease confidently seen on the parcel; a `rotation` item from the agro service's same-crop rotation rule when the disease recurred (≥2 seasons). `basis` is the history fact behind the item. **No history → no items**; there is no generic list. If the agro service is unreachable, `limitations` says so |

There is no edit or delete route for treatments or follow-ups, and none may be added: both tables refuse
`UPDATE`/`DELETE` at the database (migration 049).

A task created with `POST /tasks { …, scanId }` becomes `source: 'disease'` with `scan_id` set; the scan
must be one the caller can see, filed on the same parcel (`field: scanId`). The daily job
`rescan_after_treatment` raises a "Re-scan: <disease>" disease task for any treatment 7–30 days old with no
follow-up, due 10 days after the treatment.

`POST /scan/predict` answers **flat**, not in the `{ success, message, data }` envelope — it predates the
envelope and `ScanRepository` reads `id` straight off the body. `backend/tests/wire-shape.test.js` pins
that, because wrapping it would leave every scan without a server id and nothing else would notice.

Body: `{ disease, rawLabel, confidence (0–100), status: healthy|warning|danger, crop?, parcelId?, top5[],
taskId?, cropMismatch? }`, where each `top5` entry is `{ disease, raw_label, confidence, status }` —
camelCase at the top level, snake_case inside the candidates. The asymmetry is real; see `scan.validators.js`.

- `taskId` — the task this scan answers (a satellite task's "Scan this zone"). Needs `parcelId`
  (`field: parcelId`) and must be a task on that parcel (`field: taskId`); stored as `scans.task_id`.
- `cropMismatch: true` — the phone's crop-conditioning warning (`ScanResultModel.openTopCrop`). The disease
  agent raises nothing on its own off such a result.

The response carries **`agent`** — what the disease response agent (ER27) did — or `null`:
`{ action: treatment_task|already_open|noted, risk_id, task_id, message }`. It acts only on a scan filed on a
parcel, `status: danger`, at or above the `scan_low_confidence_pct` setting, with no `cropMismatch`, and with
`disease_agent_enabled` on: it files a `risk_log` entry (`source: disease`, `risk_type` = the raw label, one
open entry per disease per parcel), gives the parcel's manager a high-priority `Treat <disease>` task with
`scan_id` set (due in a day), and sends the landowner an urgent `disease_detected` notification (not the person
who scanned). A second scan of a disease already open answers `already_open` with the existing `task_id`.
For a satellite task, every scan result is also written on that task's history as a `zone_scanned` event
(`noted` when no disease was confirmed). The app hides "Create treatment task" when `task_id` is set.

## Notifications — `/notifications` (authenticated, self-scoped)

| Method | Path | Notes |
|---|---|---|
| GET | `/notifications` | `unreadOnly`, `limit` (≤100), `offset`. Newest first; `unreadCount` is the true total, not the page |
| GET | `/notifications/unread-count` | Badge |
| PATCH | `/notifications/:id/read` | 404 for someone else's row |
| POST | `/notifications/read-all` | Returns how many changed; a no-op the second time |
| POST | `/notifications/devices` | `{ token, platform: 'android'\|'ios' }` — this phone's FCM token. Upserts on the token, so a phone moves to whoever signs in on it |
| DELETE | `/notifications/devices` | `{ token }` in the body (not the path — it is the phone's credential). Sign-out; only the owner's own token |

**Push** (`push.provider.js`, Firebase Cloud Messaging — the transport only, auth stays ours): when
`resolveChannels` allows push and `FIREBASE_SERVICE_ACCOUNT` is set, `notify()` sends to every registered
phone of the user **in the background** (never awaited by the action that caused it). Payload:
`notification {title, body}` for the tray; `data {notificationId, type, entityType, entityId}` (strings)
for the app to open the right screen; Android channel `urgent` (high priority) for urgent types, else
`general`; iOS badge = unread count. Tokens FCM reports as unregistered are deleted; a successful send sets
`notifications.delivered_push`. Without credentials push is off and nothing else changes. Setup:
[PUSH-SETUP.md](PUSH-SETUP.md).

**Nothing writes this table directly.** Modules call `notification.service.notify(userId, type, {...})`,
which is also where the delivery rules live: channel toggles and quiet hours from
`notification_preferences`, with urgent types (`weather_alert`, `budget_threshold`, `satellite_anomaly`,
`task_escalated`, …) allowed through quiet hours. The in-app row is **always** written — preferences
govern *delivery channels*, not whether the event is recorded. Adding a type means adding it to `TYPES`
in that service; an unknown type throws rather than silently writing a row nobody will read.

## Attachments — `/attachments` (authenticated)

| Method | Path | Notes |
|---|---|---|
| POST | `/attachments` | `multipart/form-data`: `file`, `kind`, optional `lat`, `lng`, `capturedAt` |
| GET | `/attachments/:id` | Metadata |
| GET | `/attachments/:id/file` | Streams the bytes, `Content-Disposition: inline` |
| DELETE | `/attachments/:id` | Uploader only |

`kind` ∈ `task_proof` · `expense_receipt` · `parcel_document` · `profile_photo`. A `profile_photo` must be
JPEG or PNG, and is used through `PUT /users/me/photo`. While it is someone's current picture any
signed-in user may fetch it — it is shown wherever its owner is (the hiring list, a parcel's manager); a
replaced or unused upload stays its uploader's alone. `GET /managers/search`, `GET /managers/:id` and
`GET /managers/assignments` carry each manager's `photo_id` and `qualification`.

- **The file type is decided from its leading bytes**, not from `Content-Type` or the extension, and a
  mismatch between the two is refused rather than quietly re-labelled. JPEG, PNG and PDF only.
- 10 MB limit (FR6.1). Oversize returns **422** with `errors[0].field === "file"`, not a 500.
- **The stored path is generated** — `kind/YYYY/MM/<uuid>.<ext>`. Nothing the client sent contributes to
  it, and `original_name` is reduced to a bare filename for display.
- `client_lat` / `client_lng` / `client_captured_at` are **what the device claimed**; `created_at` is when
  the server received the bytes. They are kept apart on purpose — a phone's clock and GPS are both
  settable by hand, so only `created_at` is evidence. `client_point` (PostGIS) is stored for verifying a
  photo against a parcel boundary later; it is never returned to a client.
- Access is currently uploader-only. Phase 2/3 widens it to anyone with access to the linked task or
  expense — that rule belongs in `attachment.service.getForUser`, not in those modules.

## Managers — `/managers`

| Method | Path | Notes |
|---|---|---|
| GET | `/managers/search` | Landowner only. `q` matches name, location, speciality, or an **exact** email/phone |
| GET | `/managers/:id` | Full profile, including `email` and `phone` (search omits email) |
| GET/POST | `/managers/assignments` | `?parcelId=` to read; POST assigns (landowner). Optional `budgetPkr` → `data.budget`. **One manager per parcel:** a parcel that has one → 409 `code: PARCEL_HAS_MANAGER` with `currentManager {id, name, assignmentId}`, unless `replace: true`, which closes the current assignment in the same transaction (`data.replaced`) |
| PATCH/DELETE | `/managers/assignments/:id` | Change limits · soft revoke. DELETE while salary is owed → 409 `code: UNPAID_SALARY`, `owedPkr` (use `/settle`) |
| GET/POST | `/managers/invitations` | Token returned **once**; only its SHA-256 is stored. Optional `phone`, `budgetPkr` → `data.budget`. A parcel that already has a manager → 409 `PARCEL_HAS_MANAGER` (remove them first) |
| DELETE | `/managers/invitations/:id` | Withdraw an invitation |
| POST | `/managers/invitations/accept` | Single-use, transactional. 409 `PARCEL_HAS_MANAGER` if the parcel was given to someone else meanwhile (the invitation is not consumed). Assigning or accepting closes the parcel's other open invitations |
| GET | `/managers/assignments/:id/pay` | Landowner of the parcel, or that manager (others 404). `{ assignment, salary, suggested, earnedPkr, paidPkr, owedPkr, months[], rates[], payments[] }` — all computed server-side |
| PUT | `/managers/assignments/:id/salary` | Landowner. **Proposes** a change: `{ monthlySalaryPkr, reason }` (reason required), or `{ followScale: true }` to return to the admin scale. `202 { proposal }`; nothing changes until the manager accepts. Replaces a pending proposal; 422 if it equals the salary in force. Notifies the manager (`salary_change_proposed`). The pay view carries `salaryProposal` (pending) and `lastSalaryProposal` |
| DELETE | `/managers/assignments/:id/salary-proposal` | Landowner withdraws the pending proposal (404 if none). Notifies the manager (`salary_change_withdrawn`) |
| POST | `/managers/assignments/:id/salary-proposal/accept` | Manager. Writes the rate, in force from today. `{ proposal, rate }`. Notifies the landowner (`salary_change_accepted`) |
| POST | `/managers/assignments/:id/salary-proposal/decline` | Manager. `{ note? }` (the landowner sees it). Salary unchanged. Notifies the landowner (`salary_change_declined`) |
| POST | `/managers/assignments/:id/payments` | Landowner. `{ amountPkr, method: cash\|bank\|mobile_wallet\|other, paidOn?, note?, receiptAttachmentId? }`. More than owed → 422 `amountPkr` (no advances); future `paidOn` → 422. Notifies `salary_paid` |
| POST | `/managers/assignments/:id/payments/:paymentId/void` | Landowner, `{ reason }`. Voided, never deleted |
| POST | `/managers/assignments/:id/settle` | Landowner. Records a final payment of exactly what is owed (`is_settlement`) and removes the manager, in one transaction |
| GET | `/managers/me/pay` | Manager: every assignment's pay view plus `totals` (`owedPkr`, `reimbursementOwedPkr`, `totalOwedPkr`) and `payoutAccount` |
| GET | `/managers/salary-suggestion?parcelId=` | Landowner: the scale's salary for the parcel's measured area, or `reason` why there is none |
| PUT | `/managers/me/profile` | The manager's own location, experience, specialities, bio, availability |
| GET | `/managers/me/parcels` | The manager's own view, including each parcel's `coordinates` (the boundary their satellite map draws) |
| GET | `/managers/:id/performance` | See the caveat below |
| GET/POST | `/managers/:id/ratings` | One per manager, per parcel, per month |

`budgetPkr` (assign and invite) sets the **parcel's** budget, not a per-manager one: the parcel's live
budget is changed to that amount, or one is opened for the current season, named by the server
(`Rabi 2026-27` for October–March, `Kharif 2027` for April–September, Karachi time). It runs only after
every check passes — a refused assignment, or an invitation whose email could not be sent, leaves the
budget as it was. The public `GET /invite/:token` page (outside `/api/v1`) is what the email links to.

**Manager salary.** A monthly salary per assignment. Assign and invite take an optional `monthlySalaryPkr`;
without it the salary is the admin scale's band for the parcel's **measured** area (none if there is no
scale or no area — the screen then offers "Set salary"). Earned is computed on every read: each **completed**
Pakistani day earns the salary in force that day ÷ days in its month, so the day of assignment or removal
itself earns nothing and a whole month earns exactly the salary. `owed = earned − paid` (non-voided). A
manager owed money cannot be removed (DELETE) or replaced (`replace: true` → 409 `UNPAID_SALARY`).
"Owed" includes approved expenses the manager paid from their own pocket (`paidBySubmitter: true` on
`POST /finance/expenses`, managers only). The pay view adds `reimbursements { owedPkr, items[] }`,
`totalOwedPkr`, `transfers[]` (payments through Cropsify), `payoutAccount` (masked) and `inAppPayments`.
`/settle` repays the expenses too (same `method`). A payment made through Cropsify cannot be voided (409).
The offline paths (`/payments`, `/settle`, DELETE) first ask Safepay about any checkout still open on the
assignment and close it (`SUPERSEDED`), so one sum is never paid twice.

### Paying a manager through Cropsify (`/payouts`)

The marketplace model, all sandbox: the landowner pays **Cropsify** on Safepay's hosted checkout; Cropsify
pays the manager out to their payout account (`payout.provider.js`, `PAYOUT_PROVIDER=sandbox`). The server
sets every amount (salary owed + own-pocket expenses) and only Safepay's answer, asked by the server, marks
a payment collected. Each payment (`transfer`) has one readable `status`: `awaiting_payment`,
`payment_failed`, `sending`, `needs_account`, `on_hold`, `needs_attention`, `sent`, `received`, `disputed`.

| Method | Path | Notes |
|---|---|---|
| GET | `/payouts/account` | Manager. `{ account \| null, methods }` — `account` shows `masked`/`last4` only |
| PUT | `/payouts/account` | Manager. `{ method: easypaisa\|jazzcash\|raast\|bank, accountTitle, accountNumber, bankName?, password? }`. Wallet/Raast: `03XXXXXXXXX` (+92 accepted); bank: IBAN with valid mod-97 check digits (else 422 `accountNumber`). Stored encrypted. A change needs `password` (422/400 `password`), notifies the manager and their landowners (`payout_account_changed`, urgent) and waits out the `payout_account_hold_hours` setting (default 24). Re-queues the manager's payouts that were waiting for an account |
| POST | `/payouts/assignments/:id/checkout` | Landowner. `{ kind?: payment\|settlement }` → 201 `{ transfer, checkoutUrl, removed }`. 503 until Safepay is configured; 422 `amountPkr` when nothing is owed; `settlement` with nothing owed removes the manager at once (`removed: true`). An earlier unfinished checkout is asked about first, then replaced |
| GET | `/payouts/transfers/:id` | Its landowner or manager (else 404): `{ transfer, events[] }` — the timeline |
| POST | `/payouts/transfers/:id/refresh` | Asks Safepay (open checkout), then the payout network (payout in flight) |
| POST | `/payouts/transfers/:id/cancel` | Landowner, open checkout only. Safepay is asked first |
| POST | `/payouts/transfers/:id/received` | Manager, once sent: confirms it arrived (closes a `not_received` issue) |
| POST | `/payouts/transfers/:id/not-received` | Manager, `{ note? }`: opens a `not_received` issue for the admin |
| GET | `/payouts/safepay/return/:ref` · `/cancel/:ref` | Public HTML return pages; each only prompts the server to ask Safepay. Webhooks arrive at `/billing/safepay/webhook`, which hands on trackers that are not Pro payments |

When Safepay confirms: the salary part is recorded in `manager_payments` (`method: cropsify`,
`transfer_id`), the expenses are marked repaid, a `settlement` removes the manager, and the payout is
queued. The `process_payouts` job (every minute) settles checkouts nobody came back from and moves payouts
on: a payout is tried **once**; if the rail fails, the engine waits `PAYOUT_RETRY_MINUTES` (default 30), asks
the rail by our reference whether that try arrived after all (`status_checked` event), and only if it did not,
tries once more. An account the rail rejects, or a second failed try, opens a `payout_failed` issue; no account opens `no_account` (cleared automatically when
the manager adds one). Sandbox magic numbers: account ending `0000` is rejected, `1111` times out; anything
else is sent after `PAYOUT_SANDBOX_SECONDS` (default 5).

`performance` returns `scoreBasis: { weights, measuredComponents, coverage }`. Components with no source
report `available: false` and the score is **re-normalised over what is measurable** — scoring them zero
would report a diligent manager as failing because a feature does not exist. An unrated manager returns
`score: null`, which is *unscored*, not *failing*. Clients must read `coverage` before presenting the
number.

## Tasks — `/tasks`

| Method | Path | Notes |
|---|---|---|
| GET/POST | `/tasks` | `?parcelId=&status=&assignedTo=&overdue=` |
| GET/PATCH | `/tasks/:id` | Detail carries subtasks (with `assigned_worker_name`), events and attachments. PATCH by the landowner notifies the manager (`task_updated`) |
| DELETE | `/tasks/:id` | Landowner only, a task they created (`source = landowner`) with **no work recorded** (no photo, ticked job or submission). **409** otherwise — cancel it with `PATCH /status {status:'cancelled'}`, which keeps the history and notifies the manager |
| PATCH | `/tasks/:id/status` | Only `pending`/`in_progress`/`done` are settable this way |
| POST | `/tasks/:id/submit` | **422 without photo proof attached.** A `pending` or `needs_redo` task is started first (logged as `status_changed → in_progress`, "Started on submission"), so the app needs no separate start step |
| POST | `/tasks/:id/approve` · `/reject` | Landowner only; reject needs a `reason` |
| POST | `/tasks/:id/subtasks` · `/attachments` | `assignedWorkerId` must be an active worker **of the task's parcel** (by login) — 422 on `assignedWorkerId` otherwise |
| DELETE | `/tasks/:id/attachments/:attachmentId` | Remove one of **your own** proof photos (file deleted too). 422 once the task is under review, approved or cancelled |
| PATCH/DELETE | `/tasks/subtasks/:id` | A worker may only set `isDone` on their own. **A worker's `isDone: true` is 422 until every step is ticked and the photo is on the job** (`errors` on `steps` and/or `proof`, FR5.21); on success the task's manager (else the landowner) gets `job_completed` — worker name, time (PKT), parcel, `entity_id` = task, and a note if the photo was taken off the parcel. A manager may still tick a job for a worker. Setting `assignedWorkerId` (same parcel rule) notifies that worker |
| GET | `/tasks/subtasks/mine` | The caller's own jobs (subtasks assigned to their login) with `task_title`, `task_status`, `priority`, `due_at`, `parcel_name`, `navigate_url` (the parent task's Google Maps link, else null), and the completion state: `steps[]` (the job's details split into lines/sentences by the server, or the title alone), `step_count`, `steps_done`, `has_proof`, `proof_within_parcel` (true/false/null), `ready_to_complete`. Needs no parcel access — how a worker sees their work |
| POST | `/tasks/subtasks/:id/steps` | FR5.18. `{ step }` (1-based). The assigned worker only (else 404). Only the next step: out of order is **409** `{ code: 'STEP_LOCKED', nextStep }`; a step already ticked is answered 200 (safe to retry); past the last step is 422 `step`. 409 once the job is done or the task is with the landowner. Logged as `subtask_step_done`. Returns the job as in `/mine`. Idempotency-Key supported |
| POST | `/tasks/subtasks/:id/proof` | FR5.20. `{ attachmentId }` — a `task_proof` upload by this worker **with GPS** (`lat`/`lng` on the upload), else 422 `attachmentId`. Only after every step (409 `STEPS_NOT_DONE`). Checked against the parcel boundary with the attendance tolerance (100 m) → `proof_within_parcel`. Linked to the task as proof (the landowner and manager can open it; the manager cannot remove it) and logged as `proof_added`, in one transaction. A retake replaces the job's photo; the earlier one stays on the task |
| GET/POST | `/tasks/:id/comments` | M5 FE-3: the task's comment thread, oldest first; `{body}` 1–1000 chars. Anyone who can read the task; the other party is notified (`task_comment`); word-list screened and reportable like a message (`entityType: task_comment`); a hidden comment returns `body: null` |
| GET/POST | `/tasks/templates` | M5 FE-6: the caller's own task templates, newest first. POST `{title, instructions?, successCriteria?, priority?}` (default `medium`) → 201 `{template}` |
| DELETE | `/tasks/templates/:id` | Delete one of your own templates; anyone else's is 404 |
| GET | `/tasks/reports` | Completion rate, turnaround, overdue, escalated, `inReview` (finished by the manager, awaiting the landowner); `mostDelayed` (recurring titles that run late, as in the admin insights) and `bySource` (who raised the work); `?parcelId=&from=&to=` |

The lifecycle is enforced server-side: `pending ⇄ in_progress ⇄ done → pending_review → approved`,
or `→ needs_redo → in_progress`. An illegal transition is 422. A manager cannot approve their own work.
`task_events` has **no mutating route** (FR5.10).

## Finance — `/finance`

| Method | Path | Notes |
|---|---|---|
| GET/POST | `/finance/expenses` | POST requires `receiptAttachmentId` and a ≥20-char description |
| POST | `/finance/expenses/:id/approve` · `/reject` | Landowner only; reject needs a `reason` |
| GET/POST | `/finance/budgets` · PATCH `/:id` | Allocation is the landowner's |
| GET/POST/DELETE | `/finance/vendors` | |
| GET | `/finance/vendors/:id/expenses` | FR7.5 pricing history: approved `purchases` on parcels the caller can reach, plus `byCategory` (`count`, `totalPkr`, `avgPkr`, `minPkr`, `maxPkr`, `spreadRatio`), and M7 FE-5 `performance` (`expenses`, `deliveryAnswered`, `onTimePct`, `rejectedPct`, `duplicatePct`). `POST /finance/expenses` takes an optional `deliveredOnTime`, kept only with a vendor. Another landowner's vendor is 404 |
| GET | `/finance/crop-cycles` | M7 FE-4: per seasonal plan, `cost_pkr` (approved expenses from 30 days before sowing to 15 after harvest, `cost_window`, `cost_by_category`), `revenue` `{basis: actual \| projected \| none, amountPkr}` (recorded sales, else the plan's snapshot projection), `profit_pkr`, `profit_per_acre_pkr`, `sales`; plus `comparison` (cost per acre per parcel, last 12 months). `?parcelId=` |
| POST / DELETE | `/finance/crop-cycles/:id/sales` · `/finance/sales/:id` | `{quantity40kg, pricePkrPer40kg, soldOn, buyer?}`; the amount is computed by the server; a future date is 422; needs write access to the parcel |
| GET | `/finance/summary` · `/finance/export` | Summary is camelCase; rows are snake_case. Both take `parcelId`, `season`, `from`, `to` and filter identically. Export takes `format=csv` (default) or `pdf`; both are built from the same rows |
| POST | `/finance/export/email` | FR7.5. Same query filters and `format`; mails the CSV or PDF plus signed receipt links to the caller's **verified** email. Owner-only: a manager gets 403, an unverified address 422, a mail failure 502 |
| GET | `/finance/receipts/:token` | **No Bearer token** — the signed link from that email (30 days). Re-checks attachment access on open; anything else is 404 |

**Approving past the budget threshold returns 409** with `code: BUDGET_THRESHOLD` and the figures
(`afterPct`, `thresholdPct`, `season`, `amountPkr`, `spentPkr`). It proceeds only on `confirm: true`.
This is a server rule, not a client dialog, so a client that forgets to warn cannot skip it — and it
fires on the *crossing*, not on every approval after.

Duplicate claims are **flagged, never blocked** (`is_possible_duplicate`): a real second delivery is not
fraud.

## Workers — `/workers`

| Method | Path | Notes |
|---|---|---|
| GET/POST | `/workers` · PATCH/DELETE `/:id` | Manager registers. With no `userId`, a `phone` matching an active **worker** login links it. With `userId` (hiring from the directory) `fullName` is optional and the name and phone are taken from the account; 409 if that worker is unavailable or already on the parcel. A worker calling GET gets only their own record(s). DELETE (soft) while the worker has present/late days in the last 120 after the last day a paid (or landowner-sent) wage request covers → 409 `code: UNPAID_WAGES`, `days`, `firstDay`, `lastDay` — pay them first with Pay & remove (`POST /wages/workers/:id/pay` `settle: true`); a removed worker drops out of the crew a wage request is built from |
| GET | `/workers/directory?q=&limit=&offset=` | Manager role only. Without `q`: available worker logins whose `worker_profiles.location` names a place in the manager's region. With `q` (≥2 chars): everyone, by name, area, skill or full phone. `data: { region: [place names], workers: [{ id (user id), full_name, location, skills, years_experience, is_available, avg_rating, rating_count, active_farms, hired_parcels, in_region }] }` |
| GET/PUT | `/workers/me/profile` | Worker role only. `{ location, skills[], yearsExperience, isAvailable }`; a field left out is kept, an empty `location` clears it |
| POST | `/workers/attendance/check-in` · `/check-out` | Worker role only. Optional `occurredAt` (ISO) for work queued offline: accepted only within the last **48 h** and not in the future (2 min clock skew) — else 422 on `occurredAt`. It becomes `check_in_at`/`check_out_at`, decides the work date and late/present, sets `recorded_offline`, and the server's own time is kept in `check_in_received_at`/`check_out_received_at`. Without it the server stamps the time (FR1.39) |
| GET/PATCH | `/workers/attendance` · `/attendance/:id` | Override needs a `reason` |
| GET/POST | `/workers/:id/attendance` | Month calendar (a worker may read their own) · record a day by hand |
| GET | `/workers/:id/wages` | Computed from attendance, with the breakdown |
| GET | `/wages/workers/:workerId/owed` | Manager only. What the worker is owed now: present/late days since the last day a paid or landowner-sent wage request covers, to today, × `daily_wage_pkr` (late days less `late_deduction_pct`). `data.owed: { owedPkr, days, periodStart, periodEnd, lastPaidThrough, canCropsify, account, flags, inAppPayments, openRequest }` |
| POST | `/wages/workers/:workerId/pay` | Manager only — the manager pays the worker directly, as a landowner pays a manager. `{ method: cropsify\|cash, settle }`; the amount is the server's. `cropsify` → a wage request with `paidBy: manager` and a Safepay `checkoutUrl` (re-checked with `/wages/requests/:id/refresh`); `cash` → recorded as paid at once. `settle: true` is **Pay & remove**: the worker is deactivated once the payment is confirmed, or at once when nothing is owed (`removed: true`). 409 `NOTHING_OWED` (without `settle`), 409 `WAGE_REQUEST_OPEN` (`requestId`) while another request for the worker is open, 422 on `method` when the worker has no payout account |
| GET/POST | `/workers/:id/ratings` | Feedback ≥10 characters; optional `trainingTopics` (pesticide_safety, irrigation, harvesting, machinery, crop_care, record_keeping) and `trainingNote` (≤300) |
| GET | `/workers/:id/performance` | M1 FE-7: `?months=1–12` (default 6), one row per month oldest first (`avg_stars`, `ratings`, `days_present`, `days_late`, `days_absent`, `jobs_done`), empty months included, plus `latest_training` |

`lat`/`lng` are **optional** on check-in and there is no timestamp field — the server stamps it (FR1.39).
Outside the geofence the check-in is **recorded and flagged**, never refused (ER20): a rejected check-in
leaves no evidence, a flagged one leaves the manager something to review. `is_within_geofence` is
three-state; see [DATA-MODEL.md](DATA-MODEL.md).

## Messages — `/messages`

| Method | Path | Notes |
|---|---|---|
| GET | `/messages/contacts` | Who the caller may start a conversation with, one row per person and parcel: `{ user_id, full_name, role, parcel_id, parcel_name }` |
| GET/POST | `/messages/threads` | POST `{ parcelId, userId }` (`managerId` still accepted). A manager naming nobody opens the landowner thread |
| GET/POST | `/messages/threads/:id` | GET also marks the other side's messages read. POST text `{ body }` or voice `{ kind: 'voice', attachmentId, durationMs }` |
| POST | `/messages/threads/:id/read` · GET `/messages/unread-count` | |

**Who talks to whom** — the chain of responsibility on the parcel, enforced by the service:
landowner ↔ manager (thread `kind` `landowner_manager`) and manager ↔ worker (`manager_worker`, worker
must have an account linked to their worker record). A landowner and a worker never share a thread, and
a landowner does not see a manager's worker conversations.

**Voice messages** — record `.m4a` (AAC), upload it to `POST /attachments` with `kind=voice_message`
(the bytes must be audio; audio is refused for any other kind), then send `{ kind: 'voice',
attachmentId, durationMs }` (≤ 5 min; the recording must be the sender's own). The other participant
plays it through `GET /attachments/:id/file`, which allows a `voice_message` to anyone who can see its
thread. The notification reads "Voice message (0:12)".

Paginated by **cursor** (`before`), not offset — a conversation grows while it is read. Each participant
sees a thread while *they* are still on its parcel (owner, actively assigned manager, active worker), so a
revoked manager or removed worker loses the thread while the other side keeps the record.

**Live delivery — WebSocket `/api/v1/realtime`** (`src/realtime/`, same port as the API). Receive only:
sending still goes through `POST /messages/threads/:id`, so validation, idempotency and the offline
outbox are unchanged. The upgrade request carries `Authorization: Bearer <access token>`; a missing,
forged or logged-out token is refused with HTTP 401 and any other path with 404. The server closes the
socket with code **4001** when the token expires (reconnect with a fresh one), **4401** if its session was
logged out, and drops a socket that misses a 30 s ping. At most 5 sockets per user; the oldest goes.
Frames are `{ event, data }`; today there is one:

| Event | Sent to | `data` |
|---|---|---|
| `message.new` | the other participant only (not the sender), while they can still see the thread | `{ threadId, message }` — `message` is the same row as in `GET /messages/threads/:id`, with `sender_name` |

Best effort: the message is saved first, so an app that was offline reads it on its next load. The app
(`data/api/realtime_service.dart`) keeps the socket open while it is in the foreground, reconnects with
backoff (1 s → 30 s), re-reads threads whenever it reconnects, and only falls back to re-reading an open
conversation every 5 s while the socket is down.

## Weather — `/weather` (read-only)

| Method | Path | Notes |
|---|---|---|
| GET | `/weather/parcels` | Every visible parcel: latest `temp_c`, `condition`, `open_alerts` — the app's parcel switcher. Cache only |
| GET | `/weather/parcels/:id` | Current + forecast + alerts + `hasData` |
| GET | `/weather/parcels/:id/spray-windows` | Next 5 days rated `safe`/`caution`/`unsafe`, each with `reasons` and `bestWindow: {from, to}` — the best run of ≥ 2 calm, dry daylight hours (null when rated on daily figures) |
| GET | `/weather/parcels/:id/advisory` | FR8.4/8.9: `{ crop, stage, kc, general, advisories[3–5], waterBalance, calendarChanges, hasData }` — see below |
| GET | `/weather/parcels/:id/irrigation` | M1 FE-9: `{ irrigation: { status, message, crop, stage, rainfed, method, efficiency, balance, basis, days[7], next, calendar[], satellite, limitations[] } }` — see below |
| POST | `/weather/parcels/:id/irrigation/schedule` | `{ date? }` — a day the plan marks `irrigate` (default: the first). Puts that watering on the season's calendar as a task for the parcel's manager: `{ activity, taskId, created, movedFrom }`. 201 when added, 200 when the calendar's own watering within 7 days was moved instead (its task's due date moves too). 422 on `date` for a day the plan did not choose, on `parcelId` when there is no plan. Needs write access |
| GET | `/weather/parcels/:id/history?from&to` | FR8.6/FE-3: `{ from, to, earliest, days, months, totals, seasons, thisSeason }`. `from` is clamped to two years back; `to` before `from` → 422 on `to` |
| GET/POST | `/weather/alerts` · `/alerts/:id/acknowledge` | |

The provider is **Open-Meteo** (no API key; `WEATHER_API_BASE` overrides the endpoint), asked for the
centroid of the parcel's PostGIS boundary, with daily figures in Pakistan time. The poller stores every
parcel's reading every 30 minutes. `GET /weather/parcels/:id` serves that cache, but first fetches the
one parcel afresh when its reading is over 30 minutes old (at most once per 5 minutes per parcel); if
the provider is down it serves the cache. `current.stale` and `ageMinutes` are returned so a client can
label an old reading instead of presenting it as now, and `hasData: false` says a parcel has no weather
(no boundary drawn) rather than returning an empty forecast. Only the poller raises alerts.

The one forecast request also returns the **last 7 days** (`past_days`), the FAO reference
evapotranspiration (`et0_fao_evapotranspiration`) and **hourly** wind / rain chance for 06:00–18:00. A
spray day is rated by its best run of hours, not its gustiest one, and a window with rain due within
2 hours after it is downgraded to `caution` ("use a rainfast product").

**Advisory** (`weather.advisory.js`, pure). Crop and stage come from the parcel's active plan (its stored
FAO-56 `stageBoundaries`); the crop's `kc`, `temperature_c`, `rooting_depth_m` and `depletion_fraction_p`
come from the agro service (`GET /crops/:id`, cached 6 h; unreachable → advice without them). Each item
is `{ id, kind, severity: high|medium|info, title, detail, basis }` — `basis` states the figures used.
- *Irrigation*: crop water use = ET0 × Kc since the last watering on the calendar (else sowing, else an
  assumed 14 days — named in the basis); rain below 5 mm is ignored, above it 80 % counts. Compared with
  p × soil water (FAO-56 Table 19, by `parcels.soil_type`) × rooting depth → `irrigate` / `soon` /
  `delay` (enough rain due in 3 days) / `ok`.
- *Heat / cold*: forecast against the crop's own `absolute_max` / `absolute_min` (wheat: 35 °C, below
  the 42 °C ER29 alert), with stage-specific action.
- *Disease watch*: 2 of the next 3 days humid and inside the crop's disease band (wheat → rust, rice →
  blast, potato/tomato → late blight, …) — a watch, never a diagnosis.
- *Spray, sowing, fertiliser, harvest*: activities due in the next 5 days checked against the forecast.
- Without an active plan the advice is `general: true` and says so. `calendarChanges` lists activities
  the reschedule job moved (`original_date` → `scheduled_date`, `reschedule_reason`).

**Irrigation plan** (`weather.irrigation.js`, pure). The advisory's water balance carried day by day
through the 7-day forecast: each day the root zone loses ET0 × Kc and gains effective rain, and on the day
it reaches the readily available water the action is `irrigate`, with the amount that refills it —
`netMm`, `grossMm` (net ÷ application efficiency: surface/flood 0.6 for canal, tubewell and other,
sprinkler 0.75, drip 0.9), `grossInches` and `volumeM3` (from the boundary-measured `area_acres`). Other
actions: `watch` (over 70 % used), `hold_for_rain` (≥ 10 mm effective rain that day and the next, and at
least half the shortfall), `short` (rainfed parcel — no irrigation to recommend), `none` (also within 14
days of harvest). `calendar` sets each live calendar watering against `next`: `keep`, `move`
(`suggestedDate`), `later`, or `confirm` for a past one still pending, which the balance counts as done.
`satellite` reads the latest clear pass's NDMI (dry < 0, moist ≥ 0.2; not read under NDVI 0.2 or after
10 days) and sets `agrees: false` when it contradicts the balance. A watering marked done today — the
activity, or its task finished — starts the balance from a full root zone. Every assumption (soil type,
water source, last watering date, canal turns) is listed in `limitations`.

Alerts raised for a parcel with an active plan get a crop- and stage-specific first recommendation
(FE-2), which is also the push notification's body.

**History.** Days come from `weather_forecasts` rows dated before today — the archive backfill
(`source: 'archive'`, Open-Meteo ERA5, no key, `WEATHER_ARCHIVE_BASE` overrides) or the forecast API's
report of a past day (`'forecast'`); a day with neither falls back to our own readings (`'observed'`).
`seasons` puts each `crop_history` row beside its window's rain and mean temperature (windows by harvest
year: rabi Nov(y−1)–Apr(y), kharif May–Oct, zaid Mar–Jun; `complete: false` under 80 % coverage).
`thisSeason` compares the season so far with the same dates in the two seasons before
(`rainDiffPct`, `tempDiffC`; null when nothing fair to compare). `npm run weather:backfill -- [ids|all]`
fills history immediately; the `backfill_weather_history` job (every 6 h) keeps it current.

Tests run against the dev database, so every `pollWeather` call in a test passes `parcelIds` — an
unscoped poll with a stub provider once wrote 23 °C onto every real farm.

## Market prices — `/prices` (landowner, manager; read-only)

| Method | Path | Notes |
|---|---|---|
| GET | `/prices?province` | FR2.10: one row per active crop — `price_pkr_per_40kg`, `input_cost_pkr_per_acre`, `effective_from`, `age_days`, `source`, `notes`, `status`, `latest_market {price_date, quotes, markets, median/low/high_pkr_per_40kg}`, `amis_coverage`. Without `province`, national figures only |
| GET | `/prices/:cropId/history?province&days` | `daily` (Punjab mandi median / low / high per day) and `prices` (the `market_prices` rows that took effect). `days` 1–730, default 90 |
| GET | `/prices/:cropId/markets?on` | Each mandi's quote for one day (default: the latest), per 40 kg and as quoted per 100 kg |

`status` says how far to trust a figure: `live` (from AMIS within 7 days), `stale` (from AMIS, older),
`manual` (an admin's figure), `placeholder` (the unverified seed value), `missing`. The data is the agro
service's (`GET /api/v1/prices…`, proxied); nothing here writes a price. A worker gets 403. `province`
must be one of the agro service's provinces, `cropId` a crop id — anything else is 422 before the call.

**Where the numbers come from.** The `import_market_prices` job (every 6 h) asks the agro service to
import from [AMIS.pk](http://www.amis.pk), the Punjab Agriculture Marketing Information Service: every
mandi's daily auction quote is stored, and each crop's Punjab price becomes the **median fair-quality price
(FQP)** across mandis that day, converted from Rs/100 kg to Rs/40 kg, with the input cost carried from the
latest admin-entered price. An admin's price for the same crop and day is never overwritten. Sugarcane,
berseem and soybean are not quoted by AMIS and stay admin-managed (`amis_coverage` says why).

## Satellite — `/satellite` (read-only)

| Method | Path | Notes |
|---|---|---|
| GET | `/satellite/parcels/:id` | Latest usable pass, its zones, `limitations`. `?pixels=false` drops the pixel array |
| GET | `/satellite/parcels/:id/history` | Every pass, newest first, cloudy ones marked. `?limit=1..104` (default 26) |
| GET | `/satellite/zones/:id` | One zone with its drop, likely cause and the action taken |

Parcel access as everywhere else (owner or assigned manager; a stranger gets **404**). **Nothing here
fetches imagery** — the `poll_satellite` job does, every six hours, visiting each parcel weekly (CON-8: the
agent exposes no controls; a "refresh" button would let one user spend the whole imagery budget). The one
exception is server-driven: registering a parcel with a boundary runs that same job for it once, at once
(`scanNewParcel`), so the first map does not wait for the next wake-up. It obeys `satellite_job_enabled`.
The job's analysis runs in the internal satellite microservice, which no client can reach; its API
(`/health`, `POST /api/v1/analyse`) is in [ml/satellite-service/README.md](../ml/satellite-service/README.md).

`scene.pixels` is `[[lon, lat, ndvi, ndmi], …]` — positional, `ndmi` may be `null`. `acquired_on` is a
plain `YYYY-MM-DD` (the satellite's date, not the fetch time). `limitations` is always non-empty and is
meant to be shown verbatim: map age, a newer pass lost to cloud, a failed run, the 10 m pixel limit.
A zone's `investigation_task` is `true` only when a task really exists.

## Plans & calendar — `/plans`

| Method | Path | Notes |
|---|---|---|
| GET | `/plans` · `/plans/:id` · `/plans/calendar` | `?status=` takes `active`, `awaiting_manager`, `completed`, `abandoned`. Plan rows carry `season_started` |
| PATCH | `/plans/activities/:id` · `/:id/status` | Rescheduling needs a `reason` |
| POST | `/plans/activities/:id/task` | FR5.5 one-tap confirm |
| POST | `/plans/:id/complete` · `/abandon` | Landowner only. Completing records the crop in `crop_history`, clears `active_crop` and suggests the next crop (see Recommendations) |
| POST | `/plans/:id/replan` | Landowner only. Withdraws a live plan **before sowing** so another crop can be accepted: `{ plan, cancelledTasks }`. 409 on `plan` once `season_started` |

`season_started` is true once a sowing or irrigation activity is `done`, or the task made from one has
been picked up (`in_progress` or later) — finishing a task does not mark its activity done, so the
activity alone is not enough. A replan closes the plan as `abandoned` with a `close_reason`, cancels its
open tasks (history kept, assignees notified) and clears the parcel's `active_crop`; the rule is
re-checked inside the update, with the plan's tasks locked, so it holds against a manager starting the
sowing at the same moment.

There is **no create route** — a plan comes from accepting a recommendation, which is the only way it
can be traced back to the figures that justified it. `original_date` never changes.

## Risks — `/risks` (read + close only)

| Method | Path | Notes |
|---|---|---|
| GET | `/risks` · `/risks/summary` · `/risks/:id` | |
| POST | `/risks/:id/resolve` | A `note` is mandatory |

**No create route** (agents file through `risk.service`) and **no delete route** — FR3.5 makes the log
permanent. Do not add either.

### The farm agents (migration 064) — no routes of their own

They act through the services above and file to the Risk Log; each has an admin switch in system settings
(group *Agents*). What each writes:

| Agent | Trigger | Writes |
|---|---|---|
| Disease response | `POST /scan/predict` (event) | `risk_log` `disease` / `<raw_label>`, task `source: disease` with `scan_id`, `disease_detected` to the landowner; `zone_scanned` task event on a satellite task |
| Irrigation | job `irrigation_agent`, daily | when the irrigation plan's next "irrigate" day is ≤ 2 days out: the same scheduling as `POST /weather/parcels/:id/irrigation/schedule` (task `source: calendar`; a moved watering → `calendar_rescheduled`). Rainfed → nothing. A wet satellite canopy on an "irrigate" day → `risk_log` `agent` / `irrigation_check` (once per date) and `calendar_activity_due` to the manager, no task |
| Disease early warning | job `disease_watch`, daily | when 2 of the next 3 days favour the crop's disease (weather advisory rule): `risk_log` `weather` / `disease_watch` and a `Scout for <disease>` task (`source: weather`), at most one per parcel, crop and week, none while one is open |
| Satellite recovery check | job `verify_satellite_recoveries`, 6-hourly | for a satellite risk resolved, or whose task was approved, in the last 60 days: one `satellite_verifications` row from the first clear pass after. `recovered` → an open risk is closed by the system (`resolved_by` NULL) and `satellite_verified` is sent; `not_recovered` → `risk_log` `agent` / `not_recovered` plus a `Re-check the stressed patch` task (`source: satellite`) unless the satellite job already re-opened the patch, and `satellite_anomaly`; `unreadable` (fewer than 4 clear pixels, or no crop on the calendar) → nothing else |

## AI farm agent — `/agents` (migration 068)

One language-model agent on top of the rule agents ([AGENT-PLAN.md](AGENT-PLAN.md)). Triggers queue a run
per parcel; the job `process_agent_runs` runs it through the assistant service's `/agent/step`; every write
it proposes passes `agents.policy.js`: done alone, sent to the landowner, or refused. Off until an admin
switches on `ai_agent_enabled`; until `ai_agent_live` is also on, it runs in **shadow** (verdicts recorded,
nothing carried out).

| Method | Path | Who | Notes |
|---|---|---|---|
| POST | `/agents/run` | landowner, manager with write access | `{ parcelId }` → **202** `{ runId, live }`: queues a `manual` run. **409** `AGENT_OFF`; **429** `AGENT_RECENTLY_RUN` (`errors[parcelId]`) once per parcel per 10 min |
| GET | `/agents/inbox` | landowner, manager | `?parcelId=` (else every parcel the caller can read) → `{ pending, recent }`. Each action: `id, parcelId, parcelName, kind` (`create_task\|update_task\|cancel_task\|notify`), `category, summary, reason, message` (the text for the manager, in the reader's language), `taskId, taskTitle, dueDate, verdict` (`auto\|approval`), `why` (the policy's reason), `status` (`done\|shadow\|awaiting_approval\|approved\|rejected\|expired\|failed`), `mode, simulated, triggers, createdAt, expiresAt, canDecide` (true only for the landowner). Refused proposals are not listed |
| POST | `/agents/actions/:id/approve` | landowner (owner of the parcel) | **`Idempotency-Key` required.** Carries the action out as the landowner → `{ action }`. **409** `ACTION_DECIDED`, `ACTION_EXPIRED` (24 h, or the end of the task's date), `ACTION_STALE` (the task changed since the proposal); 404 for another landowner's action |
| POST | `/agents/actions/:id/reject` | landowner | `{ note? }` (≤ 500) → `{ action }` |

Notifications: `agent_approval` to the landowner for every proposal waiting (entity = the parcel),
`agent_action` for what the agent did; a task the agent makes has `source: ai_agent`. Admin side:
[AI farm agent (admin)](#ai-farm-agent-admin--adminagents).

## Dashboard — `/dashboard`

`GET /dashboard` · `/dashboard/briefing` · `/dashboard/briefings`.
`finance.utilisationPct` is **null when no budget is set** — "no budget" and "nothing spent" are
different answers and a progress bar cannot show both. The briefing opens with satellite health from
each parcel's latest NDVI badge (healthy ≥ 0.6, moderate 0.4–0.59, stressed < 0.4): the weakest parcel by
name, and the reading's age when it is over a week old; with nothing measured it says nothing about crop
health. `/dashboard/briefing` also returns that summary as `satellite`.

## AI assistant — `/assistant` (landowner, manager, worker)

SRS Module 9. `POST /assistant/sessions` `{parcelId?, cropId?, title?}` → 201, a conversation ·
`GET /assistant/sessions` (yours, newest first, with `last_message`) · `GET /assistant/sessions/:id/messages`
`?limit=&before=` (oldest first) · `DELETE /assistant/sessions/:id` (archived) ·
`POST /assistant/sessions/:id/messages` `{text, scanId?}`. Another user's conversation is **404**.

Each question is classified by the assistant microservice (`ml/assistant-service`, `/nlp/classify`:
intent and `ur` / `roman_ur` / `en`) and routed: greetings and off-topic questions get a canned reply in
the user's language; farm status, finance and market prices are answered from the farm's own figures,
read here and phrased by the service (`/answer/figures`; workers are not given finances or prices), and an
answer stating a number that is not in those figures is replaced by the figures; knowledge questions go to
the service's `/answer/knowledge`, which rewrites them into English and Urdu, searches its knowledge base
(hybrid) and answers only from the passages, cited `[n]`, streamed back as it is written; symptoms start a guided diagnosis (one multiple-choice question per turn, then the
cause's treatment from the knowledge base, or a referral to a scan and the helpline when no cause clearly
leads). Doses from non-Pakistani passages are removed before the model sees them; any answer about
spraying ends with the protective-equipment line and the helpline 0800-17000. The service's own endpoints
are in [ml/assistant-service/README.md](../ml/assistant-service/README.md). When the service is
unreachable the answer is 503 "The assistant is unavailable"; when it has no language model configured,
503 with `code: ASSISTANT_NOT_CONFIGURED`. Every response carries `X-Request-ID` (the caller's, if it sent
a well-formed one), and the same id is sent on every call to a microservice.

With `Accept: text/event-stream` the answer streams: `event: meta` `{intent, lang, route, confidence}`,
`event: token` `{text}`…, then `event: done` with the usual envelope, or `event: error` `{success:false,
message}`. Without it, the envelope arrives once the answer is complete (201). `data`: `user_message`,
`message` (the stored answer), `intent`, `lang`, `route` (`knowledge`, `figures`, `diagnosis`, `greeting`,
`out_of_scope`), `citations` `[{n, chunkId, document, title, publisher, country, edition, pageStart,
pageEnd, section, lang}]`, `warnings`, `rewrites`, `diagnosis` (`{id, text, options:[{n, label}]}` while a
question is pending, else null), `diagnosed` (`{crop, cause, name}` when concluded).

Refusals arrive as a normal JSON error even in streaming mode: **429** `code: ASSISTANT_DAILY_LIMIT`
(per user per Pakistan day, `ASSISTANT_DAILY_LIMIT`), 429 per minute (`ASSISTANT_RATE_PER_MINUTE`),
**503** `code: ASSISTANT_DISABLED` (admin flag `assistant_enabled`) or `ASSISTANT_NOT_CONFIGURED`
(no `OPENROUTER_API_KEY`).

## Billing & plan — `/billing` (landowner)

Free (2 parcels) or Pro (PKR 4,500 / month: 8 parcels). Every feature — managers, satellite and the
rest — is on both; the plans differ only in parcel count. Paid through **Safepay's hosted checkout**
(Payments 2.0), one prepaid 30-day period at a time — nothing renews by itself. Limits and the price live
in `billing/plans.js`; the plan is never taken from the app — only Safepay's own answer about the
payment, asked by the server, makes anyone Pro.

| Method | Path | Notes |
|---|---|---|
| GET | `/billing` | `plan`, `planName`, `source` (`paid`/`admin`/`default`/null), `paidUntil`, `pendingPayment {txnRefNo, amountPkr, createdAt}` or null, `canPay`, `limits`, `usage {parcels,managers}`, `pro {pricePkr, interval, periodDays, limits}`, `free`, `paymentsEnabled` |
| POST | `/billing/checkout` | 201 `{ txnRefNo, amountPkr, checkoutUrl, billing }`. The server makes the order id, takes the amount from `plans.js` (anything in the body is ignored), opens a Safepay payment session and returns the hosted checkout link for the app to open in the browser. 409 admin-given Pro or a full period already paid ahead; 503 Safepay keys missing; 502 Safepay not answering (the attempt is recorded as failed) |
| POST | `/billing/refresh` | Asks Safepay about the newest pending payment (`GET /reporter/api/v1/payments/:tracker`) and settles it. `{ payment: { txnRefNo, amountPkr, status: paid\|pending\|failed, message } or null, billing }` |

**Safepay's side — `/billing/safepay`, no login** (mounted before the JSON parser; rate-limited):

| Method | Path | Notes |
|---|---|---|
| GET | `/billing/safepay/return/:ref` | Where Safepay sends the browser after paying (`?tracker=`). HTML page. The visit proves nothing: a tracker that is not this payment's is ignored, otherwise the server asks Safepay and settles |
| GET | `/billing/safepay/cancel/:ref` | "Cancel" on the checkout page. Safepay is asked first; the payment is closed as failed only if it was not paid |
| POST | `/billing/safepay/webhook` | Optional (needs a public URL). `X-SFPY-SIGNATURE` must be the HMAC-SHA512 of the body with `SAFEPAY_WEBHOOK_SECRET` (400 otherwise); the tracker is then looked up and Safepay asked, as everywhere |

Paid means Safepay reports the tracker `TRACKER_ENDED` **for the amount we asked** (in paisa);
`TRACKER_CANCELLED`/`EXPIRED` is failed; anything else stays pending. A payment leaves `pending` once, so
settling it twice (return page, refresh, webhook, job) extends Pro once. The hourly `billing_renewals`
job settles checkouts nobody came back from, sends a reminder 3 days before `paidUntil`
(`billing_expiring`) and a notice when it has passed (`billing_expired`).

Limits are checked where things are added: `POST /parcels` counts against the plan's parcel limit. The
manager and satellite checks (`POST /managers/*`, `GET /satellite/parcels/:id[/history]`) still read
`plans.js`, but both plans allow them, so they never refuse today. A lapsed plan never deletes
anything — only new parcels are refused.

## Help & support — `/support` (landowner, manager, worker)

Self-service first, then a person. Every request is the caller's own; anyone else's is 404.

| Method | Path | Notes |
|---|---|---|
| GET | `/support` | `{ contact {email,phone,hours}, faqs[], activeTickets }`. FAQs filtered to the caller's role; `question_ur`/`answer_ur` for the worker app. Contact comes from `SUPPORT_EMAIL` / `SUPPORT_PHONE` / `SUPPORT_HOURS` |
| GET | `/support/tickets` | The caller's requests, latest activity first, resolved last, with `last_message` / `last_from_staff` |
| POST | `/support/tickets` | `{ topic, subject, message, diagnostics?, attachmentId? }` → 201 with the conversation. **Server sets** `priority` (from the topic, raised by urgent words), `status`, `ref` and times; `diagnostics` is whitelisted to known keys plus the caller's role. 5 open requests max → 429 `code: TOO_MANY_REQUESTS`. The photo must be the caller's own `support_photo` upload |
| GET | `/support/tickets/:id` | The request and its `messages[]` |
| POST | `/support/tickets/:id/messages` | `{ body, attachmentId? }` — moves it back to `open`; on a resolved one, reopens it and clears the rating |
| POST | `/support/tickets/:id/rating` | `{ rating 1–5, note? }` — 409 until resolved |

Status: `open` (waiting on the team) → `answered` (waiting on the user) → `resolved`.

## Help & support admin — `/admin/support` (role `admin`)

| Method | Path | Notes |
|---|---|---|
| GET | `/admin/support/tickets` | `?status=active\|open\|answered\|resolved&priority=&q=&limit=&offset=` (`q` matches subject, name, email or `#ref`). Open first, urgent first, longest waiting first. Plus `summary {open, answered, urgentOpen, avgRating, rated}` |
| GET | `/admin/support/tickets/:id` | With the user's name, email, phone, role and the phone's diagnostics |
| POST | `/admin/support/tickets/:id/messages` | `{ body }` → `answered`; `support_reply` notification plus an email copy |
| POST | `/admin/support/tickets/:id/resolve` | `{ note? }` → `resolved`; `support_resolved` notification asks the user to rate. 409 if already resolved |
| GET / POST | `/admin/support/faqs` | Every FAQ incl. hidden. POST `{ category, roles[], question, answer, questionUr?, answerUr?, sortOrder?, isPublished?, slug? }` |
| PUT | `/admin/support/faqs/:id` | Partial update. FAQs are hidden (`isPublished: false`), never deleted |

Support photos (`/attachments/:id/file`) are readable by the sender and by admins.

## Admin — `/admin` (role `admin`)

| Method | Path | Notes |
|---|---|---|
| GET | `/admin/stats` | Dashboard counters |
| GET | `/admin/insights/tasks` | FR10.6 — completion, turnaround, bottlenecks, what raised the work |
| GET | `/admin/insights/finance` | FR10.7 — spend, budget pressure, flagged claims |
| GET | `/admin/insights/activity` | FR10.5 — what exists on the platform |
| GET | `/admin/insights/jobs` | FR10.2 — the scheduler's real last run per job |
| GET | `/admin/users`, `/admin/users/:id` | Search, filter, paginate |
| POST | `/admin/users/bulk-status` | M10 FE-1: `{userIds: 1–100, isActive, reason}`; each account goes through the single-user change (own audit row, email, sessions revoked); `results` per id, `changed`, `failed` |
| POST | `/admin/users/:id/recovery` | M10 FE-1: `{method: reset_link \| reset_code, reason}` sends the reset to the account's own email; audit action `user.recovery`; 409 for a suspended account |
| PATCH | `/admin/users/:id/status` | FR10.7. `{ isActive: boolean, reason }`; `reason` is required both ways (5–500 chars, else 422). The change and its audit entry commit together; deactivating revokes every session. The user is emailed the reason afterwards, and a mail failure never undoes the change. 400 on the admin's own account. `/admin/users/:id` returns `status_reason`, `status_changed_at`, `status_changed_by` |
| PUT | `/admin/users/:id/plan` | `{ pro: boolean }` — Pro without payment (landowners only, else 422). Audited as `plan.grant` / `plan.revoke`; a refused grant leaves no entry. The user list and detail carry `plan` and `pro_granted` |
| GET | `/admin/audit` | NFR-S5. `?action=&targetId=&page=&limit=` (limit ≤ 100). Newest first: `{ entries[{ id, admin_id, admin_email, action, target_type, target_id, target_name, target_email, reason, detail, created_at }], pagination }`. Actions: `user.deactivate`, `user.activate`, `plan.grant`, `plan.revoke`, `salary_scale.publish`, `moderation.dismiss\|warn\|hide\|uphold\|overturn`, `setting.update`, `announcement.publish\|end`, `export.download`, `report_schedule.create\|disable`, `payout.retry\|manual\|resolve\|email` |
| GET | `/admin/export` | FE-9, FR10.5. `?dataset=users\|finance\|tasks\|kpis&from=YYYY-MM-DD&to=YYYY-MM-DD&format=csv\|pdf` — the file itself, not the envelope (`Content-Disposition: attachment`, `X-Row-Count`). Dates are Pakistan days, applied in SQL; default the last 30 days, at most 366 (else 422 `from`). CNIC is masked (`*****-*******-9`) in every format; CSV cells that start with `= + - @` are defused. Every download is an `export.download` audit row with dataset, window and row count. Non-admin → 403 |
| GET / POST | `/admin/report-schedules` | POST `{ dataset, frequency: weekly\|monthly, recipients[1–10 emails], format? }` → 201. Weekly ones go out Monday 08:00 PKT (the previous 7 days), monthly on the 1st (the previous month), by the `send_scheduled_reports` job. Audited |
| POST | `/admin/report-schedules/:id/disable` | `{ reason }` (≥ 5 chars). Switched off, never deleted. 409 if already off |

The `insights/*` routes span **every** account and exist only here. The
landowner-facing reports scope to `accessibleParcelIds`, which is empty for an
admin, so these are a separate query rather than the same one unscoped — and the
role gate is the only thing between a manager and every landowner's finances.
All read-only: the panel oversees, it never approves or rejects on a landowner's
behalf.

### Manager payouts (admin)

| Method | Path | Notes |
|---|---|---|
| GET | `/admin/payouts` | `?view=attention\|in_progress\|completed\|awaiting\|failed\|all&search=&page=&limit=` → `{ items[transfer], total, page, limit, counts { attention, inProgress, completed, awaiting, failed, all, collectedPkr, paidOutPkr, heldPkr } }`. Open issues sort first |
| GET | `/admin/payouts/:id` | `{ transfer, events[], accountUsed, currentAccount, owner, manager, actions { retry, manual, resolve } }` — the account number **whole**, to pay by hand |
| POST | `/admin/payouts/:id/retry` | `{ note? }`. Failed or on-hold payouts: back through the rail, to the manager's current account. Audited `payout.retry` |
| POST | `/admin/payouts/:id/manual` | `{ reference, note?, slipAttachmentId? }` (slip: an `attachments` upload of kind `payout_slip` by this admin). Marks it paid by hand and closes the issue; not while the rail is still `processing` (409). Audited `payout.manual` |
| POST | `/admin/payouts/:id/resolve` | `{ note }` (required, shown to the manager). Closes an open issue without paying again. Audited `payout.resolve` |
| POST | `/admin/payouts/:id/email` | `{ to?: manager\|landowner, message }` (10–2000 chars; default `manager`). Emails them from Cropsify support in the admin's words; the payout does not change. A timeline event `emailed` and audit `payout.email` are written only after the mail server accepts it — else 502. 422 `to` when that person has no email. The panel offers only this and retry; `manual` / `resolve` remain in the API |

### Manager salary scale (admin)

| Method | Path | Notes |
|---|---|---|
| GET | `/admin/manager-salary-scale` | `{ current, history }` — every published version, newest first |
| POST | `/admin/manager-salary-scale` | `{ bands: [{min_acres, max_acres\|null, monthly_salary_pkr}], note }`. Bands start at 0, follow on without gaps, last is open-ended (else 422 `bands`). Inserts a new version and moves live assignments still on the scale to their new band from today; hand-set salaries are untouched. Returns `reratedAssignments` |

### Content moderation (admin) — `/admin/moderation` (FE-2)

| Method | Path | Notes |
|---|---|---|
| GET | `/admin/moderation/reports` | `?status=queue\|open\|appealed\|closed\|all&source=user\|word_list&entityType=&page=&limit=`. Appeals first, then most-reported, then oldest. Each report has `flagged_by` ("flagged by word list" / "reported by a user"), `matched_terms`, the author, and `content` as written (hidden or not). Plus `summary {open, appealed, open_word_list}` |
| POST | `/admin/moderation/reports/:id/resolve` | `{ action: dismiss\|warn\|hide, reason }` (≥ 5 chars). Only an `open` report (else 409). `hide` sets `hidden_at` on the content — nothing is deleted. Warn/hide notify the author (`moderation_warning` / `moderation_hidden`). Audited as `moderation.<action>` in the same transaction |
| POST | `/admin/moderation/reports/:id/appeal-decision` | `{ decision: uphold\|overturn, reason }`. Only an `appealed` report. Overturning a hide clears `hidden_at`. Author notified (`moderation_appeal_decided`); audited |

Reported profile photos and voice messages are readable by admins through `/attachments/:id/file`
while a report about them exists, hidden or not.

### System settings (admin) — `/admin/settings` (FE-3)

| Method | Path | Notes |
|---|---|---|
| GET | `/admin/settings` | Every setting with `kind` (flag/int), `value`, `default`, `isDefault`, `min/max/unit`, `updatedAt/By`. Defaults live in `settings.service.js`; a missing or invalid row reads as the default |
| PUT | `/admin/settings/:key` | `{ value, reason }`. 404 for a key not declared in code (there is no way to store an API key), 422 `value` outside the setting's rule. Kept in append-only `system_settings_history` and audited as `setting.update` with `{ key, from, to }`. Takes effect within 30 s (cache) |
| GET | `/admin/settings/history` | `?key=` — newest first |
| GET | `/admin/settings/integrations` | FCM, Open-Meteo, Earth Search (via the satellite service), S3, SMTP: `{ key, label, envVars[names only], configured, status: ok\|failed\|missing\|not_used, detail, ms }`. A live check per integration (8 s limit). **Never a key's value** — only the error code reaches the panel |

Settings: `sms_alerts_enabled`, `satellite_job_enabled`, `weather_polling_enabled`, `email_digest_enabled`
(flags — a switched-off job still records a skipped run, and `/admin/insights/jobs` reports `switchedOff`);
`budget_alert_default_pct` (80), `overdue_escalation_hours` (24), `auto_checkout_hour_pkt` (18),
`scan_low_confidence_pct` (60 — also used by `/scan/insights`).

Agent settings (group *Agents*): `ai_agent_enabled`, `ai_agent_live` (flags, both off),
`ai_agent_rain_mm` (10), `ai_agent_review_hour_pkt` (6), `ai_agent_max_actions` (3 per run),
`ai_agent_max_notifications` (3 per parcel per day).

### AI farm agent (admin) — `/admin/agents`

| Method | Path | Notes |
|---|---|---|
| GET | `/admin/agents/runs` | `?parcelId=&status=&limit=&offset=` → `{ runs, enabled, live }`. A run: `id, parcelId, parcelName, triggers [{type, reason, values, at}], mode, simulated, status` (`queued\|running\|done\|failed\|skipped`), `attempts, summary, error, rounds, model, promptVersion, promptTokens, completionTokens, latencyMs, createdAt, startedAt, finishedAt, actions {auto, approval, refused}` |
| GET | `/admin/agents/runs/:id` | `{ run }`: the run plus `steps [{seq, kind: model\|tool, tool, arguments, result, ok, error, latencyMs}]` and `actions [{…, verdict, why, textEn, textUr, status}]` |
| POST | `/admin/agents/simulate` | `{ parcelId, trigger, values?, reason? }` → **202** `{ runId, live }`. Queues a run marked `simulated` that starts at once; the reason is written from `values` when not given (`heavy_rain` `{rain_mm: 18}` → "rain 18 mm recorded yesterday…"). 409 `AGENT_OFF` |

### Announcements (admin) — `/admin/announcements` (FR10.14)

| Method | Path | Notes |
|---|---|---|
| GET | `/admin/announcements` | Newest first, with `status` (scheduled/active/ended), `notified`, `dismissed` |
| POST | `/admin/announcements` | `{ title, body, bodyUr?, targetRoles[landowner\|manager\|worker], startsAt?, endsAt? }` → 201. Live now: `notify('announcement')` to every active account in those roles at once (`data.notified`); later: the `push_announcements` job pushes it once when the window opens. Audited |
| POST | `/admin/announcements/:id/end` | `{ reason }`. Ends it now (never deleted); 409 if already ended. Audited |

## Moderation, announcements, app settings — the app's side (authenticated)

| Method | Path | Notes |
|---|---|---|
| POST | `/moderation/reports` | `{ entityType: message\|profile_photo\|manager_rating\|worker_rating, entityId, reason }`. Only content the caller was shown (the other person in the thread, a profile photo in use, the person a rating is about) — else 404. Own content → 422 `entityId`. 201, or 200 `{ alreadyReported: true }` — a second report from the same person is not counted. Evidence (task proof, receipts, task history, risks) cannot be reported or hidden |
| GET | `/moderation/mine` | Warnings and hides on the caller's own content: `{ notices[{ id, entityLabel, action, status, reason, appealText, appealNote, canAppeal, content }] }` |
| POST | `/moderation/reports/:id/appeal` | `{ text }` (≥ 5 chars). The author only (else 404), once (409 the second time). Back into the queue as `appealed` |
| GET | `/announcements/active` | Live, for the caller's role, not dismissed: `{ announcements[{ id, title, body, lang, startsAt, endsAt }] }`. `body` is Urdu (`lang: 'ur'`) for anyone who reads Urdu (a worker unless they chose English) when the admin wrote one |
| POST | `/announcements/:id/dismiss` | 404 for one not addressed to the caller's role |
| GET | `/settings/client` | `{ scanLowConfidencePct }` — the admin-set threshold the app's scan screen uses |

Hidden content in the existing reads: a hidden message keeps its place with `body: ''`, `attachment_id: null`
and `hidden_at` set (thread previews blank it too, and the voice file returns 404); a hidden rating comment
returns `feedback`/`note: null` with `hidden_at` (the stars still count); a hidden profile photo returns 404
to everyone but its owner and a reviewing admin; a hidden support message has `body: ''`.

## Agro admin proxy — `/admin/agro` (role `admin`)

A thin authenticated gateway to the private agro service. The service trusts only `X-Service-Token`, and
`admin_user_id` in its audit log is always taken from the **verified JWT**, never the request body.

| Pattern | Goes to |
|---|---|
| `GET /admin/agro/kb/<path>` | agro `/api/v1/<path>` — read-only, roots limited to `crops`, `zones`, `calendar`, `sources`, `health` |
| `ANY /admin/agro/<path>` | agro `/api/v1/admin/<path>` — crops, calendar, zones/:id/crops, districts/:name, rotation-rules, training/{yields,prices,models,summary}, `training/prices/import-amis` (POST, runs the AMIS import now; up to 10 min), reload, audit, `audit/:id/restore` (M10 FE-4: puts back the crop, calendar entry or rotation rule an update or delete replaced, as a new audited version) |

Path segments are re-encoded and dot segments rejected, so a path cannot climb out of the prefix.

## Adding an endpoint

1. Migration first if it needs a table — idempotent (see [DATA-MODEL.md](DATA-MODEL.md#migrations)).
2. `routes → validators → controller → service → repository` in `backend/src/modules/<feature>/`.
   SQL only in the repository. Mount in `src/app.js`.
3. Scope every query by the caller (`req.user.sub`) and return **404, not 403**, for another user's row.
4. Derive server-side anything a client could inflate in its own favour.
5. Test the rule, not the implementation — a test that would fail if the rule broke.
6. Update this file, `DATA-MODEL.md` and `SRS-COVERAGE.md` in the same commit.
