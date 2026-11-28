# AquaCrop feasibility audit

> **Stale on one point, corrected 2026-10-14.** This audit predates Module 3. Items 1 and 2 of the
> summary table below — "Google Earth Engine integration: *Does not exist*" and "PostGIS is not
> installed" — are no longer true, and section 1's grep result is from a checkout without the
> satellite module. Sentinel-2 imagery, NDVI/NDMI and DBSCAN clustering now ship in
> `backend/src/modules/satellite/`, running on Element 84 Earth Search by default and on Earth
> Engine when `GEE_PROJECT` plus a service-account key are set; PostGIS has owned
> `parcels.boundary geometry(Polygon,4326)` since migration 010. The AquaCrop verdict itself is
> unaffected — it never depended on either point. See SRS-COVERAGE.md Module 3.

**Question:** should `aquacrop-ospy` replace the trained yield model as Cropsify's yield-prediction engine?

**Verdict: no, not as the engine behind `POST /recommend`.** Not because AquaCrop is bad — it is a far better physical model than what we have — but because the recommendation endpoint asks a question AquaCrop cannot answer in the shape we need it: *"for these 15 candidate crops, none of them planted yet, what will this parcel yield next season?"* That is 15 counterfactual simulations against weather that has not happened yet, inside a request the gateway abandons after 20 seconds.

There is a real place for AquaCrop in this project, but it is **offline and precomputed**, and it is worth more as an irrigation-scheduling and water-ceiling engine than as a yield predictor.

This report checks every item in the brief against the repository as it stands. Where an assumption in the brief does not match the code, it is corrected in [Corrections](#14-corrections-to-the-assumptions-in-the-brief).

---

## Summary table

| # | Item | Status |
|---|---|---|
| 1 | Google Earth Engine integration | ~~**Does not exist**~~ → **Exists** (Module 3, see the note above) |
| 2 | Parcel geometry as PostGIS polygons | ~~**Partially**~~ → **Exists** — `parcels.boundary geometry(Polygon,4326)`, GIST-indexed, since migration 010 |
| 3 | District-year yield panel | **Does not exist** — 21 placeholder national rows, one year |
| 4 | Soil texture per parcel | **Exists** — 6 coarse classes, already mapped to USDA names |
| 5 | Irrigation capture | **Exists** — method only, no schedule |
| 6 | Crop calendar / sowing windows | **Exists** — 72 entries, all 21 crops × 4 provinces |
| 7 | Where AquaCrop would run | Needs its own service, or an async worker |
| 8 | Dependency conflicts | None hard; agro service currently has no scientific stack at all |
| 9 | Weather caching | **Does not exist** — no Redis, no weather table, no file cache |
| 10 | Node → Python call pattern | **Exists and is reusable** |

---

## Data availability

### 1. Google Earth Engine — does not exist

No Earth Engine, Sentinel, AgERA5, CHIRPS, NASA POWER, or any weather API appears anywhere in the repository. A grep across all JS, Python, Dart, SQL, JSON, YAML and Markdown returns only:

- `backend/migrations/002_create_parcels_tables.sql:24` — a column `ndvi_score DECIMAL(4,3)` with the comment *"latest weekly NDVI (set by satellite module)"*. The satellite module does not exist.
- `cropsify/lib/data/sample_data.dart` — hard-coded NDVI values, anomaly cards and "Satellite" notifications in the mobile mock data.

So the NDVI feature is currently a column and a mock. There is no credential handling, no service account, no `ee` dependency, nothing to extend. **Everything in the Sentinel-2 fCover plan is greenfield work.**

Nothing blocks adding it, but note that Earth Engine needs a registered project and service-account key, which introduces the first Google Cloud dependency in the stack.

### 2. Parcel geometry — exists, but not PostGIS

- Table `parcels`, column `coordinates JSONB`, commented `[{lat, lng}] polygon vertex array` ([002_create_parcels_tables.sql:22](../backend/migrations/002_create_parcels_tables.sql#L22)).
- **PostGIS is not installed and not used.** No `geometry`/`geography` column, no `ST_` call, no `CREATE EXTENSION postgis` in any of the nine migrations. The database image is plain `postgres:16-alpine` ([docker-compose.yml](../docker-compose.yml)).
- The polygons are populated and look real: 3 of 3 parcels have coordinates, e.g. `[{"lat": 33.65297157614917, "lng": 73.17443700946559}, …]`.
- The backend already filters and reprojects these vertices for the agro service, dropping points outside Pakistan and renaming `lng` → `lon` ([recommendation.service.js:44](../backend/src/modules/recommendations/recommendation.service.js#L44)).

**For AquaCrop this is sufficient.** A simulation needs one point (the parcel centroid) to fetch weather, not a topologically valid polygon. Sentinel-2 sampling does need the polygon, but Earth Engine accepts a GeoJSON ring built from this array. PostGIS would be nice for centroid and area, but is not a blocker.

### 3. District-year yield panel — does not exist in this repo

This is the most important gap, because the bias correction in the brief depends on it.

- File: [cropsify-agro-service/data/yield_observations.json](../cropsify-agro-service/data/yield_observations.json) — **21 rows**, its own metadata says `"status": "PLACEHOLDER - not verified statistics"`, every row is national (`province: null`, `district_name: null`), all for **year 2024**, sourced as *"Placeholder seed value (indicative order of magnitude, not a verified statistic)"*.
- Database confirms it: `agro_kb.yield_observations` holds 21 rows, **1 distinct year, 0 districts**.
- One trained model exists (`agro_kb.yield_models`, 1 row) — fitted on those 21 placeholder rows.

The table shape is right: `crop_id, province, district_name, year, yield_kg_per_acre, source` with a unique key over all of them ([0005_recommendation_pipeline.py](../cropsify-agro-service/alembic/versions/0005_recommendation_pipeline.py)), and there is an admin import endpoint that takes up to 5000 rows at a time ([admin_training.py](../cropsify-agro-service/app/routers/admin_training.py)). So the panel has a home waiting for it. **It just has no data.** If you have the PBS/MNFSR extraction, it lives outside this repository.

Note that this gap hurts both options equally: the current statistical model is also trained on those 21 placeholder rows. The difference is that AquaCrop *cannot work at all* without it (its raw output is attainable yield, well above Pakistani farm yields), whereas the statistical model degrades gracefully and already reports how thin its evidence is.

### 4. Soil texture per parcel — exists, better than the brief assumes

- `parcels.soil_type VARCHAR(50)`, populated for all 3 parcels (`clay-loam`, `sandy-loam`).
- The app offers six classes: `loamy, clay-loam, sandy-loam, silt, clay, sandy` ([parcel_model.dart:96](../cropsify/lib/data/models/parcel_model.dart#L96)).
- The backend already translates these to USDA texture names before calling the agro service ([recommendation.service.js:5](../backend/src/modules/recommendations/recommendation.service.js#L5)).
- The agro service has a full USDA texture model with a coarseness index and a synonym table ([soil.py](../cropsify-agro-service/app/services/soil.py)).
- Also available per parcel: `ph_level`, `nitrogen`, `phosphorus`, `potassium`, and `soil_ec_ds_m` (migration 009).

AquaCrop's texture classes (`'SandyLoam'`, `'ClayLoam'`, `'Loam'`, `'Silt'`, `'Clay'`, `'Sand'`) map **one-to-one** onto the six classes we collect. No SoilGrids needed for a first version. There is no soil-test *upload* flow — the farmer types the values in the app — but AquaCrop does not need N/P/K anyway.

### 5. Irrigation — method only, no schedule

- `parcels.irrigation VARCHAR(50)`, populated, with values `canal, tubewell, rainwater, drip, sprinkler` ([parcel_model.dart:106](../cropsify/lib/data/models/parcel_model.dart#L106)).
- The agro service already turns the method into a water estimate: canal is treated as assured, tubewell/drip/sprinkler as zone rainfall plus a configurable share of the crop's minimum need (`TUBEWELL_WATER_SHARE`, default 0.5, [config.py](../cropsify-agro-service/app/config.py)), rainfed as rainfall only.
- There is **no irrigation event log**: no table records when a parcel was watered or how much.

Mapping onto AquaCrop's `IrrigationManagement`: `rainwater` → rainfed (`irrigation_method=0`); `canal`, `tubewell`, `drip`, `sprinkler` → a soil-moisture threshold rule (`irrigation_method=1`) or fixed interval (`2`). That is a crude but defensible mapping. The explicit-schedule mode (`3`) is unusable until irrigation events are recorded — which is exactly the table the crop-cycle planning work would add.

### 6. Crop calendar — exists, and is good

- [crop_calendar.json](../cropsify-agro-service/data/crop_calendar.json): **72 entries**, all 21 crops, across Punjab (24), Sindh (17), KP (16), Balochistan (15), transcribed from Pakistan Meteorological Department National Agromet Centre sheets. Sowing and harvest windows are at half-month resolution with `{month, fortnight}` endpoints; 56 entries are marked high confidence, 16 medium.
- Live in `agro_kb.crop_calendar` (72 rows) with version history and admin editing.
- FAO-56 stage lengths, Kc, rooting depth, depletion fraction *p*, seasonal water requirement and Ky are on every crop in `agro_kb.crops` (21 rows).
- [calendar.project_cycle()](../cropsify-agro-service/app/services/calendar.py#L90) already projects the stages onto real dates from a sowing date.

This directly supplies AquaCrop's `planting_date` and gives a sanity check on simulated cycle length. It is the strongest existing asset for this work.

---

## Runtime and architecture

### 7. Where AquaCrop would run

Current Python layout — one service, [cropsify-agro-service/](../cropsify-agro-service/):

```
app/
  main.py                 FastAPI app, /api/v1
  data_loader.py          TTL-cached Store read from PostgreSQL
  routers/    zones.py crops.py calendar.py filter.py recommend.py admin.py admin_training.py
  services/   zones.py filters.py suitability.py soil.py calendar.py
              yield_model.py economics.py recommend.py rotation.py
  tables.py   SQLAlchemy Core definitions for schema agro_kb
```

It is a **stateless, synchronous, request-scoped** service: `docker-compose.yml` gives it no host port (`expose: 8000` only), and it is reached solely by the Node gateway.

AquaCrop does not belong inside it, for three reasons:

1. **Latency.** `POST /recommend` shortlists 15 crops by default (`shortlist_size`, [models_pipeline.py](../cropsify-agro-service/app/models_pipeline.py)) and the gateway gives the whole call 20 seconds (`AGRO_SERVICE_TIMEOUT_MS`, default 20000, [agro.client.js:12](../backend/src/utils/agro.client.js#L12)). A season's simulation is fast once warm, but 15 crops × several weather years each is not a request-time workload.
2. **Weather is a future unknown.** You cannot simulate next season with next season's weather. The honest approach is an ensemble over N historical seasons (typically 10–30) to get a yield distribution. That multiplies the simulation count by N.
3. **Memory and image size.** The service image is `python:3.12-slim` with five dependencies. Adding numpy, pandas, matplotlib and seaborn changes its footprint substantially for something that is not on the request path.

**The shape that works:** a separate worker that precomputes yield surfaces offline, keyed by (crop × zone or district × soil texture × irrigation regime × sowing fortnight), writes them into a table in `agro_kb`, and lets `/recommend` read them with a single indexed query — exactly how `economics.current_prices()` already reads prices. Parcel-level simulation then becomes an opt-in, asynchronous "detailed plan" feature, not part of the recommendation request.

### 8. Dependencies — no hard conflict, but the brief's details are stale

`aquacrop` on PyPI, latest **3.1.0 (22 June 2026)**:

| | |
|---|---|
| `requires_python` | `>=3.9` |
| dependencies | `numpy>=1.22.0`, `pandas>=2.0.0`, `tqdm>=4.65.0`, `matplotlib>=1.2.0`, `seaborn>=0.13.0` |

Against the agro service ([requirements.txt](../cropsify-agro-service/requirements.txt)): `fastapi`, `uvicorn[standard]`, `pydantic>=2.7,<3`, `sqlalchemy>=2`, `psycopg[binary]>=3.1`, `alembic>=1.13`. Image is `python:3.12-slim`.

- **No version conflict.** There is no overlap at all — the agro service has no scientific Python stack today. Python 3.12 satisfies `>=3.9`.
- **numba is not a declared dependency of 3.1.0.** The brief assumes it is. It may still be imported optionally, or the project may have moved off it. This needs a one-command check at install time (`pip download aquacrop && python -c "import numba"`), because if numba *is* used, the JIT warm-up (first call slow, then fast, per input type signature) has to be handled by warming the model at container start, or it lands on the first user's request.
- `matplotlib` and `seaborn` are plotting libraries pulled in for a headless server. Harmless, but they roughly double the image size.

### 9. Weather caching — nothing exists

- **No Redis** anywhere: not in `docker-compose.yml`, not in `backend/package.json`.
- **No weather table** in any of the 9 backend migrations or 6 Alembic migrations.
- The only caching in the project is the agro service's in-process TTL `Store`, which re-reads the knowledge base from PostgreSQL every `CACHE_TTL_SECONDS` (default 600). The pipeline deliberately bypasses it for prices and models so admin edits go live immediately ([economics.py](../cropsify-agro-service/app/services/economics.py)).

A daily weather series would need a new table (roughly: point or parcel, date, min temp, max temp, precipitation, reference ET, source) with a unique key on (point, date), plus a fetcher. For 30 years × 365 days that is ~11k rows per location — trivial for PostgreSQL. Rounding parcel centroids to a grid (say 0.1°) would let nearby parcels share series.

One further practical point the brief does not mention: **AquaCrop wants `ReferenceET`, and most free sources do not serve it directly.** You either compute FAO-56 Penman–Monteith yourself from temperature, humidity, wind and solar radiation, or find a product that publishes ET₀. That is a real, if small, piece of work, and a source of error worth documenting.

NASA POWER's point API is the pragmatic source here: no authentication, no cloud project, daily values from 1981, and one HTTP call per location. Earth Engine is only necessary for the Sentinel-2 part.

### 10. Node → Python calls — exists and is reusable

[backend/src/utils/agro.client.js](../backend/src/utils/agro.client.js) is a small `fetch` wrapper: base URL from `AGRO_SERVICE_URL`, shared-secret header `X-Service-Token`, `AbortSignal.timeout`, FastAPI `detail` errors unwrapped, 4xx passed through, 5xx and rejected tokens mapped to 502, unreachable service to 503. Two separate tokens keep the recommendation credential unable to write.

The same pattern works for a new service: add `AQUACROP_SERVICE_URL` and its own token, one more Compose service on the private network. **However**, if AquaCrop runs offline as recommended, the Node backend never calls it at all — the agro service reads its precomputed output straight from `agro_kb`.

---

## 11. Blockers, ranked

| # | Blocker | Severity | What clearing it takes |
|---|---|---|---|
| 1 | **No yield panel to bias-correct against.** AquaCrop returns water-limited attainable yield; Pakistani farm yields run well below it. Without observed yields the output is systematically optimistic, and there is no way to know by how much. | **Critical** | Import the PBS/MNFSR district-year panel into `yield_observations` (the table and the bulk import endpoint already exist). Days of data work, if the extraction exists; weeks if not. |
| 2 | **Recommendation is counterfactual and synchronous.** 15 unplanted crops × an ensemble of historical seasons, inside a 20-second budget. | **Critical** | Precompute offline into a lookup table; redesign `/recommend` stage 2 to read it. This is an architecture change, not a tuning problem. |
| 3 | **No weather pipeline.** Nothing fetches, stores or caches daily weather; `ReferenceET` needs deriving. | **High** | New table, fetcher (NASA POWER), ET₀ computation, backfill job. ~1 week for a solid version. |
| 4 | **Crop coverage.** AquaCrop ships 37 parameter sets, covering only 11 of our 21 crops: wheat, rice (PaddyRice), maize, cotton, sugarcane, barley, potato, tomato, sunflower, sorghum, soybean. **Missing: chickpea, lentil, mungbean, mustard/rapeseed, groundnut, onion, chilli, pearl millet, berseem** — and the pulses are much of the rotation logic. | **High** | Either parameterise the missing crops by hand (a research task per crop), substitute proxies (DryBean for pulses, Alfalfa for berseem) and disclose it, or run a hybrid where AquaCrop covers 11 crops and the statistical model covers the rest. A hybrid means two yield sources with different biases being ranked against each other — which is its own correctness problem. |
| 5 | **Nothing to calibrate canopy parameters against.** Sentinel-2 fCover fitting needs parcels with known crop, known sowing date and multi-season history. The database has **3 parcels, 0 crop_history rows, 0 scans**, and all 3 parcels sit around Islamabad. | **High** | Needs real users farming real seasons, or a research dataset. Cannot be shortcut. |
| 6 | **Greenfield GEE integration.** No credentials, no client, no sampling code. | **Medium** | Service account, `earthengine-api`, export/sampling pipeline: 1–2 weeks alone, and only worth it once blocker 5 is solved. |
| 7 | **Built-in parameters are FAO global defaults, not Pakistani.** Even for wheat, default `CCx`/`CGC`/`HI0` describe a generic crop, not a Punjabi variety under local management. | **Medium** | This is what blockers 1 and 5 exist to fix; until then, treat every number as indicative. |
| 8 | **Possible numba JIT warm-up.** | **Low** | Verify at install; warm the model at container start if present. |

## 12. Effort for a minimum working version

Scope: wheat, one parcel, weather from an API, default parameters, a yield number out.

| Task | Estimate |
|---|---|
| Spike: `pip install aquacrop`, run the bundled tutorial, confirm the dependency set and whether numba appears | 0.5 day |
| Weather: NASA POWER fetch for a parcel centroid, build the 5-column DataFrame, compute ET₀ if not served | 1.5 days |
| Mapping: parcel soil class → AquaCrop texture, irrigation method → `IrrigationManagement`, calendar sowing window → planting date | 0.5 day |
| Service skeleton: FastAPI app, Dockerfile, Compose entry, token auth mirroring the existing agro service | 1 day |
| Endpoint returning dry yield, yield potential and seasonal irrigation for one parcel and crop | 0.5 day |
| **Total, throwaway spike** | **~4 days** |

That produces a number on screen. It does **not** produce a number you should show a farmer — it is uncalibrated attainable yield for a generic wheat crop. Going from that to something defensible:

| Stage | Estimate |
|---|---|
| Weather table, caching, backfill, scheduled refresh | 1 week |
| Offline precompute of the yield surface + a new table + `/recommend` stage 2 rewired | 1.5 weeks |
| District bias correction against the yield panel (assuming the panel exists) | 1 week |
| Covering the 10 missing crops, or designing and justifying the hybrid | 2–3 weeks |
| Sentinel-2 fCover calibration in GEE | 3–4 weeks, and **blocked** on having real parcels with seasons behind them |
| **Total to production-grade** | **~9–12 weeks** |

Compare: the existing yield model is ~260 lines of dependency-free Python with cross-validation built in ([yield_model.py](../cropsify-agro-service/app/services/yield_model.py)), and the whole pipeline is already wired end to end through the backend, the mobile app and the admin panel.

## 13. What this breaks or complicates

1. **Stage 2 of a working pipeline gets replaced.** The brief describes the yield step as something still to build. It exists: `/recommend` already runs feasibility → yield → economics → ranking, with results persisted as a snapshot in `crop_recommendations` ([008_crop_recommendations.sql](../backend/migrations/008_crop_recommendations.sql)).
2. **The admin story regresses.** Today an admin adds yield observations, presses train, sees cross-validation metrics (MAE, RMSE, R², improvement over baseline), and activates a model — with an audit trail and one active model at a time. AquaCrop has no equivalent: its "parameters" are agronomic constants that only a crop modeller can sensibly edit. The `TrainingData` and `CropPipeline` admin pages ([web/src/pages/](../web/src/pages/)) would lose their meaning.
3. **Reproducibility weakens.** Saved recommendations are frozen JSON snapshots, so past plans never change. A simulation depending on a weather series that gets revised upstream is harder to reproduce exactly. Solvable by versioning the weather rows, but it is new work.
4. **The "no external dependencies" property is lost.** Right now the whole stack runs offline from PostgreSQL. AquaCrop introduces a hard runtime dependency on an external weather API, with the failure modes that brings.
5. **Latency and cost move from negligible to significant**, which is what forces the precompute design.
6. **It does not compose with the crop-cycle planning work.** Fertiliser scheduling and irrigation planning are knowledge-based, sourced from provincial recommendations. AquaCrop's water balance *would* genuinely improve the irrigation half of that — which is the strongest argument for adopting it, and it has nothing to do with yield prediction.

## 14. Corrections to the assumptions in the brief

| Claim | Reality in this repo |
|---|---|
| "PostgreSQL + PostGIS (Sequelize)" | No PostGIS extension, no geometry columns. No Sequelize or any ORM — the backend writes raw SQL through `pg` ([parcel.repository.js](../backend/src/modules/parcels/parcel.repository.js)). The Python service uses SQLAlchemy **Core**, not the ORM. |
| "Firebase for auth/storage/FCM" | No Firebase anywhere. Auth is JWT + bcrypt in the backend; email via Nodemailer/SMTP; token storage is `flutter_secure_storage` on the phone. No push notifications exist. |
| "Contract-first with one OpenAPI spec generating TS and Dart types" | No OpenAPI spec file and no code generation. FastAPI auto-generates docs at `/docs` for its own service only. Dart models are hand-written ([cropsify/lib/data/models/](../cropsify/lib/data/models/)); the web app uses hand-written axios clients. |
| "Stage 1 … with its reference data as JSON files in the repo" | The knowledge base moved to PostgreSQL (schema `agro_kb`) in migration 0001. The JSON files are now **seed inputs only**; live reads come from the database via `data_loader.py`. |
| "The yield step is meant to run after it" | It already runs. Stage 2 is a trained hierarchical-shrinkage model with a FAO-33 water-stress adjustment, stage 3 is economics, stage 4 is ranking — all live in `/recommend`. |
| "× market price → top 3 crops by revenue" | Ranking blends suitability and profit (`w × suitability + (1 − w) × profit/best profit`, default `w = 0.5`), and uses **profit** (revenue minus input cost), not revenue. |
| "Calibrated parameters ship for wheat, rice, maize, cotton and sugarcane" | Understated: 37 built-in parameter sets, including Barley, Potato, Tomato, Sorghum, Soybean, Sunflower, DryBean, Quinoa, SugarBeet, Cassava, Tef, Alfalfa, plus GDD variants. But they are FAO **global defaults**, not calibrations for Pakistan — and they still miss 10 of our 21 crops. |
| "aquacrop uses numba" | numba is not among 3.1.0's declared dependencies (`numpy`, `pandas`, `tqdm`, `matplotlib`, `seaborn`). Verify at install. |
| "my district-year yield panel extracted from PBS/MNFSR" | Not in this repository. What is here is 21 placeholder national rows for 2024, self-labelled as not verified. |

---

## Recommendation

**Keep the statistical model on the request path.** It is honest about its own uncertainty, it has no external dependencies, it degrades gracefully with sparse data, and it is already wired through three clients. Its real problem is not the algorithm — it is that it is trained on 21 placeholder rows. Loading a genuine district-year panel would improve it immediately, and that same panel is a hard prerequisite for AquaCrop anyway.

**Adopt AquaCrop for what it is uniquely good at**, in this order:

1. **Irrigation scheduling** for the crop-cycle planning work — how much water, at which stage, and what happens if an irrigation is missed. This needs no bias correction, because it is the water balance being used, not the yield.
2. **A water-limited yield ceiling** per zone × crop × soil × sowing window, precomputed offline and stored as a table. Shown alongside the statistical estimate as "attainable under good management", it makes the gap between potential and actual visible — which is genuinely useful to a landowner.
3. **Parcel-level simulation** as an opt-in detailed plan, asynchronous, once weather caching exists.

**Defer the Sentinel-2 calibration entirely.** With 3 parcels and no crop history, there is nothing to calibrate against. Revisit when there are real parcels with completed seasons behind them.

### If you want to prove it out cheaply

Spend the 4-day spike, but judge it on one specific question: **run wheat for a Punjab district where you know the real average yield, and see how far AquaCrop's attainable yield sits above it.** That ratio is the bias-correction factor the whole approach depends on. If it is stable across districts and years, AquaCrop is worth the 9–12 weeks. If it is erratic, the approach cannot be rescued without the very calibration data we do not have.
