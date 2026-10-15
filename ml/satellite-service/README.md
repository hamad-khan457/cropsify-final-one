# cropsify-satellite-service

The satellite ML microservice for Module 3. Given a parcel's trimmed boundary and a date window, it
fetches every Sentinel-2 pass over the parcel, computes NDVI and NDMI per pixel, drops the healthy
pixels, clusters the rest into stressed zones with DBSCAN, and compares each zone with the rest of the
field and the previous pass. The Node API stores the answer and raises the task.

- **Stateless, no database.** Everything a request needs is in the request; the Node API stores what
  comes back. PostgreSQL appears only in the tests, as the reference the maths is checked against.
- **Private.** Docker network, plus `127.0.0.1:8001` for host-run tests. Never the LAN.
- **One caller.** The Node API, with a shared `X-Service-Token`.

Setup for Earth Engine, the provider choice and "why did a run find nothing" are in
[docs/SATELLITE-SETUP.md](../../docs/SATELLITE-SETUP.md).

## Run

```bash
pip install -r requirements-dev.txt
SATELLITE_SERVICE_TOKEN=dev_satellite_token_change_in_prod uvicorn app.main:app --reload --port 8001
pytest -q
```

In Docker it is the `satellite-service` service in `docker-compose.yml`; the backend waits for its
`HEALTHCHECK`.

## Where the strategy runs

```
Node API (backend/)                         this service
1  boundary from PostGIS
2  trim 5 m inwards              ──POST /api/v1/analyse──▶  3  fetch Sentinel-2, NDVI + NDMI, cloud mask
   (+ the last usable pass)                                  4  drop healthy pixels (NDVI ≥ 0.40)
                                                             5  DBSCAN → zones + centroids
                                 ◀────── passes + zones ──   6  compare with the rest of the field
7  Risk Log, task for the manager,                              and the previous pass
   notification; stores everything
```

Steps 1–2 need the database and step 7 is a business action, so they stay in Node
(`backend/src/modules/satellite/satellite.strategy.js`). The service cannot know the last usable pass
before this batch, so Node loads it and sends it as `previous`.

## API

All under `/api/v1` need `X-Service-Token`. A missing or empty configured token disables the API
(401); it never means "accept anything". Request and response shapes are in `app/schemas.py`.

| Method | Path | What |
|---|---|---|
| GET | `/health` | Open. `version`, `model_version`, `imagery_provider` (`gee` · `earth-search` · `off`), `imagery_configured`, and `imagery_reason` when it cannot run. Node reads the provider from here to size its run |
| POST | `/api/v1/analyse` | Steps 3–6 for one parcel. Send `parcel` (trimmed `ring`, `area_m2`, `full_area_m2`, UTM `srid`) and exactly one of `window` (`since`/`until`: the service fetches the imagery) or `passes` (imagery supplied: Node's tests use this). Optional `previous`, `pixel_size_m` |
| POST | `/api/v1/cluster` | DBSCAN alone over one pass's weak pixels. Node does not call it; it exists for inspecting the model on its own |

`/analyse` returns `model_version`, `provider` (`gee` · `earth-search` · `supplied`), the
`pixel_size_m` used, and per pass (oldest first) `step3`–`step5` figures plus its `zones`, each with
area, centroid, means, the comparison, `severity`, `likely_cause`, `cause_explanation`, `confirmed` and
the reason in `confirmation`.

Errors: **503** no imagery provider can run (the message names what is missing) · **502** the imagery
source failed (*"Imagery provider failed: …"*) · **422** request failed validation. Node marks the
parcel `retry` on any of them and stores the message as `last_error`; nothing partial is written.

## Imagery providers

`SATELLITE_PROVIDER` = `gee` | `earth-search` | `off` (`app/imagery/providers.py`). Unset, Earth Engine
is used when `GEE_PROJECT` and a key are both set, Earth Search otherwise.

| | `earth-search` | `gee` |
|---|---|---|
| Code | `app/imagery/earthsearch.py` + `cog.py` | `app/imagery/gee.py` (`earthengine-api`) |
| Source | Element 84 STAC, Sentinel-2 L2A COGs on AWS | `COPERNICUS/S2_SR_HARMONIZED` |
| Account | none | service-account JSON key; see SATELLITE-SETUP.md |
| Work | the service downloads and decodes the tiles (plain `zlib` + HTTP) | Google reduces server-side |

Same bands (red, NIR, narrow NIR, SWIR-1, SCL), the same cloud mask (SCL classes 2, 4, 5, 6, 7 kept)
and the same per-pixel maths either way. Pixels are 10 m unless the parcel would exceed 5,000 of them
(`pixel_size_for` in `app/imagery/common.py`).

## The rules

All in `app/pipeline/rules.py`; the DBSCAN in `app/pipeline/dbscan.py`, the UTM projection in
`app/pipeline/utm.py`.

| Rule | Value | Ref |
|---|---|---|
| Pass is `cloudy` (kept, never clustered) | > 60 % of the parcel masked | LI-1 |
| Healthy pixel, removed at step 4 | NDVI ≥ 0.40 | |
| DBSCAN | eps 1.5 pixels (15 m at 10 m), 4 points, in the parcel's UTM zone | FR3.2 |
| Zone dropped | < 0.1 ha | LI-8 |
| Confirmed | ≥ 0.15 NDVI below the rest of the parcel (rest ≥ 20 % of it), **or** ≥ 20 % down since the previous pass (which must have seen ≥ half the zone) | ER10 divergence |
| Severity | mean NDVI < 0.20 critical · < 0.30 high · otherwise medium | |
| Likely cause | water stress (NDVI < 0.30 and NDMI < 0) · rapid decline · low vigour | FR3.3 |

`model_version` is `dbscan-py-v1` and is stored on every zone.

## Configuration

Environment only, all in `app/config.py` (plus two Earth Search overrides).

| Variable | Default | |
|---|---|---|
| `SATELLITE_SERVICE_TOKEN` | empty (API disabled) | must match the backend's |
| `SATELLITE_PROVIDER` | auto | `gee` · `earth-search` · `off` |
| `GEE_PROJECT` | empty | the project the key belongs to |
| `GEE_SERVICE_ACCOUNT_KEY_FILE` | empty | `/srv/secrets/gee-service-account.json` in Docker |
| `GEE_SERVICE_ACCOUNT_KEY` | empty | the same JSON inline |
| `GEE_TIMEOUT_S` | 120 | |
| `SATELLITE_MAX_POINTS` | 20000 | pixels per pass or per `/cluster` request |
| `EARTH_SEARCH_URL` | Element 84 v1 | a mirror or test double |
| `EARTH_SEARCH_RETRY_DELAY_MS` | 5000 | |

## Tests

`pytest -q` covers the rules, DBSCAN, the UTM projection, the COG reader, Earth Search, Earth Engine's
orchestration (with Google stood in for), provider choice and the HTTP contract. The parity checks
compare against PostGIS (`ST_ClusterDBSCAN`, `ST_Transform`, `ST_SquareGrid`) on the Docker database at
`127.0.0.1:5433` (`TEST_DB_*` to override). They **skip, loudly,** when PostGIS is unreachable.
