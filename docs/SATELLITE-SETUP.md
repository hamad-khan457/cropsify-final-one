# Satellite monitoring — setup

Module 3 runs out of the box with **no account and no key**. This page is only needed to switch the
imagery source to Google Earth Engine, or to work out why a run produced nothing.

The pipeline itself is described in [SRS-COVERAGE.md](SRS-COVERAGE.md#module-3--satellite-crop-monitoring--autonomous-alert-agent);
the read-only API is in [API.md](API.md); the tables are in [DATA-MODEL.md](DATA-MODEL.md); the
service itself is [ml/satellite-service/README.md](../ml/satellite-service/README.md).

## Who does what

| | Node API (`backend/`) | Satellite microservice (`ml/satellite-service/`) |
|---|---|---|
| 1–2 | Boundary from PostGIS, trimmed 5 m inward | — |
| 3 | — | Fetch Sentinel-2, NDVI + NDMI per pixel, cloud mask |
| 4–6 | — | Remove healthy pixels, DBSCAN zones, compare with the rest of the field and the last pass |
| 7 | Risk Log entry, task for the manager, notification | — |
| | Stores everything, schedules weekly, retries after 6 h | Stateless: no database |

The weekly job (`poll_satellite`) sends the service the trimmed boundary and a date window
(`POST /api/v1/analyse`) and stores what comes back.

## Providers

The **service** chooses, from its environment. `SATELLITE_PROVIDER` = `gee` | `earth-search` | `off`.
Unset, Earth Engine is used when its project and key are both set, and Earth Search otherwise. The
Node job asks the service which one it runs (`GET /health` → `imagery_provider`) to size its run.

| | `earth-search` (default) | `gee` |
|---|---|---|
| Account needed | none | Google Cloud project registered for Earth Engine |
| Source | Element 84 STAC over the Sentinel-2 L2A COGs on AWS | `COPERNICUS/S2_SR_HARMONIZED` |
| Who does the work | the service downloads and reads the tiles (~60–80 s a pass) | Google reduces server-side |
| Per wake-up | 5 parcels, 14-day first look-back | 25 parcels, 30-day first look-back |

Same bands, same cloud mask, same per-pixel maths either way. The provider is recorded on every
`job_runs` row so a stored scene can be traced to its source.

## Switching to Earth Engine

An `AIzaSy…` **Google Cloud API key will not work.** Earth Engine's compute endpoints need an OAuth2
bearer token, which only a service account's private key can produce. A service-account JSON key is
required.

1. **Register the project for Earth Engine.** Open https://code.earthengine.google.com/ and confirm
   the project appears in the picker. If not, register at
   https://code.earthengine.google.com/register (unpaid/academic is fine). The **Earth Engine API**
   must be enabled on the project.
2. **Create a service account** in that project: Cloud Console → *IAM & Admin → Service Accounts*.
3. **Grant it two roles on the project** (*IAM & Admin → IAM → Grant access*):
   - **Service Usage Consumer** (`roles/serviceusage.serviceUsageConsumer`) — without it every
     request fails with *"Caller does not have required permission to use project …"*, even though
     the key logs in fine. This is the error seen on 2026-10-14.
   - **Earth Engine Resource Viewer** (`roles/earthengine.viewer`).
4. **Create a JSON key**: the account → *Keys → Add key → Create new key → JSON*.
5. **Register the service account with Earth Engine** at
   https://signup.earthengine.google.com/#!/service_accounts.
6. Save the key as `backend/secrets/gee-service-account.json` (gitignored). docker-compose mounts
   that folder read-only into the satellite service at `/srv/secrets`. Set in `.env`:
   ```
   SATELLITE_PROVIDER=gee
   GEE_PROJECT=<the project the key belongs to — its "project_id">
   GEE_SERVICE_ACCOUNT_KEY_FILE=/srv/secrets/gee-service-account.json
   ```
   then `docker compose up -d satellite-service`. `GEE_SERVICE_ACCOUNT_KEY` takes the same JSON
   inline instead when the service runs outside docker-compose (compose forwards only the file path).
7. Check: `curl http://127.0.0.1:8001/health` should say `"imagery_provider":"gee"` and
   `"imagery_configured":true`. Then run the dry run below on one parcel.

**If it still says "Caller does not have required permission"** after you enabled the API and the
billing or education credits: those settings belong to *your* Google login, but the key logs in as the
**service account**, a separate identity with no permissions of its own. Check two things. First,
`GEE_PROJECT` must be the project the roles were granted on (normally the key's own `project_id`).
Second, the roles in step 3 must be granted to the service account's email
(`…@<project>.iam.gserviceaccount.com`), not to you. Both were the cause on 2026-10-15; once fixed, a
full parcel ran in ~12 s.

Earth Engine is chosen only when **both** the project and a key are set; with one missing, `/health`
names what is missing and the job skips with that reason rather than failing half-way.

## Checking a run

```
cd backend && npm run satellite:run -- <parcelId|all> --days 30
```

A dry run: reads the parcel, has the service fetch and analyse real imagery, prints all seven
steps, writes nothing. `--save` stores the passes, zones, risks and tasks exactly as the scheduled
job would, and is safe to repeat (a pass already stored for that parcel and date is skipped).

## Connecting to the service

```
SATELLITE_SERVICE_URL=http://127.0.0.1:8001     # http://satellite-service:8001 inside Docker
SATELLITE_SERVICE_TOKEN=<must match the service's SATELLITE_SERVICE_TOKEN>
```

`docker-compose.yml` gives the backend and the service the same default token and publishes the
service on **loopback only**, so `npm test` and `npm run satellite:run` work from the host without
exposing it to the network. `GET http://127.0.0.1:8001/health` answers without a token.

**There is no local fallback, deliberately.** If the service cannot be reached, or its imagery
source fails, the parcel is marked `retry` and the job picks it up six hours later (otherwise
weekly) — well inside NFR-P3's 24 hours — and nothing partial is written. Analysing a field with a
second, quietly different implementation would make a zone's `model_version` a lie, so a missing
service means "not yet", never "analysed by something else".

The service's own tests — the rules, DBSCAN, the COG reader, Earth Search, Earth Engine's
orchestration, and cross-checks against PostGIS `ST_ClusterDBSCAN`, `ST_Transform` and
`ST_SquareGrid` — live in `ml/satellite-service/tests/` (`pytest -q`).

## Why a run found nothing

In rough order of likelihood:

- **`due: 0` in `job_runs`.** Every parcel with a boundary was visited within the last 7 days
  (or failed within the last 6 hours). Satellite is on every plan, so the plan is never the reason.
- **The parcel is healthy.** Step 4 keeps only pixels below NDVI 0.40. A field at 0.70 leaves
  nothing to cluster, and the run correctly ends at step 5 with zero zones.
- **Zones under 0.1 ha are dropped** (LI-8). On a 2–3 acre parcel at 10 m pixels that is 10 pixels,
  so small patches are found by DBSCAN and then discarded by design.
- **Not confirmed at step 6.** A zone that is not ≥ 0.15 NDVI below the rest of the parcel, and not
  ≥ 20% down since the previous pass, is drawn on the map but raises no task. A field that is low
  *everywhere* (bare soil, fresh sowing) is one big cluster every week; sending a manager to it each
  time would teach them to ignore satellite tasks.
- **A confirmed zone, but no new task.** The patch overlaps a satellite risk that is still open, so
  it joins that entry instead of sending the manager a second task for the same problem.
- **Cloud.** Above 60% of the parcel masked the pass is stored `cloudy`, keeps its figures, drops
  its pixels, and is never clustered (LI-1).
- **Only one pass so far.** The week-on-week comparison needs a previous usable pass; the first run
  on a parcel has nothing to compare against and says so.
- **`skipped` in `job_runs`.** The service's imagery provider cannot run (the message names what is
  missing), or the service itself was unreachable.
- **`status = 'retry'`.** `last_error` says why: the service was down, the two
  `SATELLITE_SERVICE_TOKEN` values do not match (a 502 "misconfigured"), or the imagery source failed
  (*"Imagery provider failed: …"*, e.g. a download that was cut off). Nothing partial is written, so
  the retry is a clean re-run.
