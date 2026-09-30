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
  The Flutter client reads exactly this via `AppException.errorFor('<field>')` — **do not invent a second
  error shape.**
- Machine-readable context (`code`, `attemptsRemaining`, `lockedUntil`, …) is merged into the body root
  via `err.details`, so clients can drive UI state without parsing prose.
- Payload keys are **snake_case** (they come straight from `pg`), while request bodies are **camelCase**.
  `parcels` returns `area_acres`; the request that created it sent `areaAcres`. This asymmetry is
  intentional and the Dart models depend on it.

## Status codes

| Code | Used for |
|---|---|
| 200 / 201 | success |
| 400 | malformed request that is not field-level |
| 401 | missing, invalid or expired token |
| 403 | authenticated but wrong role |
| 404 | not found, **or owned by someone else** — never reveal existence |
| 409 | unique violation (`pg` 23505) |
| 422 | validation failure — the only code that carries `errors[]` |
| 429 | rate limited |
| 500 | unexpected; message is replaced with "Internal server error" unless `err.expose` |

## Auth

JWT bearer. Access token 15 m, refresh 7 d (`JWT_ACCESS_EXPIRES_IN` / `JWT_REFRESH_EXPIRES_IN`).
Payload: `{ sub: userId, role, email }` — `req.user.sub` is the user id everywhere downstream.

Rate limits: `/auth/*` 300 req/15 min in dev, 40 in production (`AUTH_RATE_LIMIT_MAX`);
everything under `/api/v1` 200 req/15 min.

| Method | Path | Auth | Notes |
|---|---|---|---|
| POST | `/auth/register` | — | Creates a `pending_registrations` row and sends an OTP; no `users` row yet |
| POST | `/auth/verify-otp` | — | Promotes the pending row to a user and returns a token pair |
| POST | `/auth/resend-otp` | — | Capped by `OTP_MAX_RESEND_ATTEMPTS` + cooldown |
| POST | `/auth/login` | — | Locks the account for 15 min after 5 failures (NFR-S2) |
| POST | `/auth/refresh` | refresh token | Rotates; the old hash is revoked |
| POST | `/auth/logout` | access | `allDevices` revokes every refresh token |
| POST | `/auth/forgot-password` · `/auth/reset-password` | — | Emailed link |
| POST | `/auth/forgot-password-otp` · `/auth/reset-password-otp` | — | OTP variant for the mobile app |

## Users — `/users` (all authenticated, self-scoped)

| Method | Path | Notes |
|---|---|---|
| GET / PATCH | `/users/me` | Profile |
| PUT | `/users/me/password` | Requires the current password |
| GET / PUT | `/users/me/notifications` | Preferences are **stored, not yet acted on** |
| GET | `/users/me/export` | User's own data (FR1.4) |
| DELETE | `/users/me` | Deactivate |

## Parcels — `/parcels` (authenticated, owner-scoped)

| Method | Path | Notes |
|---|---|---|
| GET | `/parcels` | Active parcels for the caller |
| POST | `/parcels` | Create |
| GET | `/parcels/:id` | Includes `crop_history` |
| PATCH | `/parcels/:id` | Partial |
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

## Recommendations — `/recommendations` (landowner)

| Method | Path | Notes |
|---|---|---|
| POST | `/recommendations` | Runs the pipeline for a parcel and stores the result |
| GET | `/recommendations` | List, newest first |
| GET | `/recommendations/:id` | One stored recommendation |
| POST | `/recommendations/:id/accept` | Records `accepted_crop_id` + `accepted_at` |

The request sent to the agro service is built from the **parcel row**, not from client input — soil,
pH, EC, irrigation, boundary and `area_acres` all come from the database (`recommendation.service.js`).
Accepting a plan currently only records the choice; it does **not** yet generate a seasonal calendar
(SRS FR2.12 / ER12 — see [SRS-COVERAGE.md](SRS-COVERAGE.md#module-2--land-portfolio--crop-planning)).

## Scan — `/scan` (authenticated)

| Method | Path | Notes |
|---|---|---|
| POST | `/scan/predict` | **Records** a result the phone computed. No inference happens server-side |
| GET | `/scan/history` | The caller's scans |
| GET | `/scan/:id` | One scan |

## Notifications — `/notifications` (authenticated, self-scoped)

| Method | Path | Notes |
|---|---|---|
| GET | `/notifications` | `unreadOnly`, `limit` (≤100), `offset`. Newest first; `unreadCount` is the true total, not the page |
| GET | `/notifications/unread-count` | Badge |
| PATCH | `/notifications/:id/read` | 404 for someone else's row |
| POST | `/notifications/read-all` | Returns how many changed; a no-op the second time |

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

`kind` ∈ `task_proof` · `expense_receipt` · `parcel_document` · `profile_photo`.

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
| GET | `/managers/search` | Landowner only. Filter by name, location, crop, rating |
| GET/POST | `/managers/assignments` | `?parcelId=` to read; POST assigns (landowner) |
| PATCH/DELETE | `/managers/assignments/:id` | Change limits · soft revoke |
| GET/POST | `/managers/invitations` | Token returned **once**; only its SHA-256 is stored |
| POST | `/managers/invitations/accept` | Single-use, transactional |
| GET | `/managers/me/parcels` | The manager's own view |
| GET | `/managers/:id/performance` | See the caveat below |
| GET/POST | `/managers/:id/ratings` | One per manager, per parcel, per month |

`performance` returns `scoreBasis: { weights, measuredComponents, coverage }`. Components with no source
report `available: false` and the score is **re-normalised over what is measurable** — scoring them zero
would report a diligent manager as failing because a feature does not exist. An unrated manager returns
`score: null`, which is *unscored*, not *failing*. Clients must read `coverage` before presenting the
number.

## Tasks — `/tasks`

| Method | Path | Notes |
|---|---|---|
| GET/POST | `/tasks` | `?parcelId=&status=&assignedTo=&overdue=` |
| GET/PATCH | `/tasks/:id` | Detail carries subtasks, events and attachments |
| PATCH | `/tasks/:id/status` | Only `pending`/`in_progress`/`done` are settable this way |
| POST | `/tasks/:id/submit` | **422 without photo proof attached** |
| POST | `/tasks/:id/approve` · `/reject` | Landowner only; reject needs a `reason` |
| POST | `/tasks/:id/subtasks` · `/attachments` | |
| PATCH/DELETE | `/tasks/subtasks/:id` | A worker may only set `isDone` on their own |
| GET | `/tasks/reports` | Completion rate, turnaround, overdue |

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
| GET | `/finance/summary` · `/finance/export` | Summary is camelCase; rows are snake_case |

**Approving past the budget threshold returns 409** with `code: BUDGET_THRESHOLD` and the figures
(`afterPct`, `thresholdPct`, `season`, `amountPkr`, `spentPkr`). It proceeds only on `confirm: true`.
This is a server rule, not a client dialog, so a client that forgets to warn cannot skip it — and it
fires on the *crossing*, not on every approval after.

Duplicate claims are **flagged, never blocked** (`is_possible_duplicate`): a real second delivery is not
fraud.

## Workers — `/workers`

| Method | Path | Notes |
|---|---|---|
| GET/POST | `/workers` · PATCH/DELETE `/:id` | Manager registers |
| POST | `/workers/attendance/check-in` · `/check-out` | Worker role only |
| GET/PATCH | `/workers/attendance` · `/attendance/:id` | Override needs a `reason` |
| GET/POST | `/workers/:id/attendance` | Month calendar · record a day by hand |
| GET | `/workers/:id/wages` | Computed from attendance, with the breakdown |
| GET/POST | `/workers/:id/ratings` | Feedback ≥10 characters |

`lat`/`lng` are **optional** on check-in and there is no timestamp field — the server stamps it (FR1.39).
Outside the geofence the check-in is **recorded and flagged**, never refused (ER20): a rejected check-in
leaves no evidence, a flagged one leaves the manager something to review. `is_within_geofence` is
three-state; see [DATA-MODEL.md](DATA-MODEL.md).

## Messages — `/messages`

| Method | Path | Notes |
|---|---|---|
| GET/POST | `/messages/threads` | A manager need not name anybody |
| GET/POST | `/messages/threads/:id` | GET also marks the other side's messages read |
| POST | `/messages/threads/:id/read` · GET `/messages/unread-count` | |

Paginated by **cursor** (`before`), not offset — a conversation grows while it is read. Access needs
*both* participation and current parcel access, so a revoked manager loses the thread.

## Weather — `/weather` (read-only)

| Method | Path | Notes |
|---|---|---|
| GET | `/weather/parcels/:id` | Current + forecast + alerts + `hasData` |
| GET | `/weather/parcels/:id/spray-windows` · `/history` | |
| GET/POST | `/weather/alerts` · `/alerts/:id/acknowledge` | |

Served from the cache the poller fills — **nothing here calls the provider**. `current.stale` and
`ageMinutes` are returned so a client can label an old reading instead of presenting it as now, and
`hasData: false` says a parcel has never been polled rather than returning an empty forecast.

## Plans & calendar — `/plans`

| Method | Path | Notes |
|---|---|---|
| GET | `/plans` · `/plans/:id` · `/plans/calendar` | |
| PATCH | `/plans/activities/:id` · `/:id/status` | Rescheduling needs a `reason` |
| POST | `/plans/activities/:id/task` | FR5.5 one-tap confirm |
| POST | `/plans/:id/complete` · `/abandon` | Landowner only |

There is **no create route** — a plan comes from accepting a recommendation, which is the only way it
can be traced back to the figures that justified it. `original_date` never changes.

## Risks — `/risks` (read + close only)

| Method | Path | Notes |
|---|---|---|
| GET | `/risks` · `/risks/summary` · `/risks/:id` | |
| POST | `/risks/:id/resolve` | A `note` is mandatory |

**No create route** (agents file through `risk.service`) and **no delete route** — FR3.5 makes the log
permanent. Do not add either.

## Dashboard — `/dashboard`

`GET /dashboard` · `/dashboard/briefing` · `/dashboard/briefings`.
`finance.utilisationPct` is **null when no budget is set** — "no budget" and "nothing spent" are
different answers and a progress bar cannot show both. The briefing claims nothing about crop health,
because nothing measures it yet.

## Admin — `/admin` (role `admin`)

| Method | Path | Notes |
|---|---|---|
| GET | `/admin/stats` | Dashboard counters |
| GET | `/admin/insights/tasks` | FR10.6 — completion, turnaround, bottlenecks, what raised the work |
| GET | `/admin/insights/finance` | FR10.7 — spend, budget pressure, flagged claims |
| GET | `/admin/insights/activity` | FR10.5 — what exists on the platform |
| GET | `/admin/insights/jobs` | FR10.2 — the scheduler's real last run per job |
| GET | `/admin/users`, `/admin/users/:id` | Search, filter, paginate |
| PATCH | `/admin/users/:id/status` | Suspend / reactivate |

The `insights/*` routes span **every** account and exist only here. The
landowner-facing reports scope to `accessibleParcelIds`, which is empty for an
admin, so these are a separate query rather than the same one unscoped — and the
role gate is the only thing between a manager and every landowner's finances.
All read-only: the panel oversees, it never approves or rejects on a landowner's
behalf.

## Agro admin proxy — `/admin/agro` (role `admin`)

A thin authenticated gateway to the private agro service. The service trusts only `X-Service-Token`, and
`admin_user_id` in its audit log is always taken from the **verified JWT**, never the request body.

| Pattern | Goes to |
|---|---|
| `GET /admin/agro/kb/<path>` | agro `/api/v1/<path>` — read-only, roots limited to `crops`, `zones`, `calendar`, `sources`, `health` |
| `ANY /admin/agro/<path>` | agro `/api/v1/admin/<path>` — crops, calendar, zones/:id/crops, districts/:name, rotation-rules, training/{yields,prices,models,summary}, reload, audit |

Path segments are re-encoded and dot segments rejected, so a path cannot climb out of the prefix.

## Adding an endpoint

1. Migration first if it needs a table — idempotent (see [DATA-MODEL.md](DATA-MODEL.md#migrations)).
2. `routes → validators → controller → service → repository` in `backend/src/modules/<feature>/`.
   SQL only in the repository. Mount in `src/app.js`.
3. Scope every query by the caller (`req.user.sub`) and return **404, not 403**, for another user's row.
4. Derive server-side anything a client could inflate in its own favour.
5. Test the rule, not the implementation — a test that would fail if the rule broke.
6. Update this file, `DATA-MODEL.md` and `SRS-COVERAGE.md` in the same commit.
