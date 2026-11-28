# Cropsify Agro-Zone & Crop-Cycle Service

A standalone FastAPI microservice that answers, for any parcel in Pakistan:

- **which agro-ecological zone it sits in** — national AEZ plus the Punjab sub-zone where one applies
- **which crops are feasible there, and why** — a scored screen with the reasoning attached to every hit
- **when each crop is sown, grown and harvested** in that province — from the PMD crop calendars
- **how long each growth stage runs** — FAO-56 stage lengths, projectable onto real dates

It is the **Cropsify crop recommendation microservice**. `POST /api/v1/recommend` runs the whole pipeline in one call:

| Stage | What happens | Where |
|---|---|---|
| 1. Feasibility screen | zone (the Punjab sub-zone where there is one, else the national zone) + season and sowing window + parcel soil, pH, salinity, water, rotation → scored shortlist with reasons | `app/services/filters.py` (`/filter` on its own) |
| 2. Yield | expected kg/acre for the crop's **next harvest year**: the **wheat model** (trend × ratio, P10–P90) for wheat in a district with 5+ harvests, otherwise the **4-year average** of official yields — district, then province, then national. The trained model is only a fallback for a crop with no yields. Cut by the FAO-33 water-stress response | `app/services/district_yield.py`, `app/services/wheat_model.py` |
| 3. Economics | yield × market price per 40 kg − input cost per acre, × the parcel's area (production in 40 kg units, revenue range from P10/P90) | `app/services/recommend.py`, `app/services/economics.py` |
| 4. Ranking | `w × suitability + (1 − w) × profit / best profit` → the top crops | `app/services/recommend.py` |

Only the Node gateway calls it. The gateway lets **landowners only** ask for recommendations, and **admins only** reach the `/admin` API that edits the knowledge base, the yield **training data** and market prices, and trains / activates yield models.

---

## Quick start

```bash
pip install --index-url https://download.pytorch.org/whl/cpu torch   # CPU-only; the default wheel bundles CUDA
pip install -r requirements.txt
uvicorn app.main:app --reload --port 8000
# interactive docs: http://localhost:8000/docs
```

Docker:

```bash
docker build -t cropsify-agro-service .
docker run -p 8000:8000 cropsify-agro-service
```

Tests:

```bash
pip install -r requirements-dev.txt
pytest -q          # test_api.py: 45 read tests against DATABASE_SCHEMA
                   # test_kb.py / test_nlp.py: the assistant's search and classifier (real model if installed)
                   # test_admin.py: the admin write path, against its own schema
                   # test_pipeline.py: /recommend and the training-data admin API, same test schema
                   # test_yield_model.py: the yield model and FAO-33 factor, no database
```

A fresh database needs, in order: `alembic upgrade head`, `python scripts/seed_from_json.py`, `python scripts/seed_training_data.py`. Both seed scripts refuse to run over existing rows; `--if-empty` turns that refusal into a no-op (the Docker image runs all three on start).

`tests/test_admin.py` resets, migrates and seeds a throwaway schema (`agro_kb_test`, override with `AGRO_KB_TEST_SCHEMA`) so writes never touch the live knowledge base. Create it once as a superuser: `CREATE SCHEMA agro_kb_test AUTHORIZATION agro_kb;`

### Reaching the database on the Cropsify development machine

The knowledge base lives in schema `agro_kb` of the platform's `cropsify_db` container, through its own `agro_kb` role (credentials in the gitignored `.env`).

On this machine a **native Windows PostgreSQL 18 service owns IPv4 `localhost:5432`**. Anything on the host pointed at port 5432 — `psql`, a GUI client, this service, Alembic, the seed script — reaches that Windows instance, **not** `cropsify_db`, and fails with a misleading "password authentication failed". The root `docker-compose.yml` therefore also publishes `cropsify_db` on **host port 5433**; use it from the host:

```
DATABASE_URL=postgresql+psycopg://agro_kb:<password>@127.0.0.1:5433/cropsify_db
```

Inside the compose network the database is still `postgres:5432`.

---

## The main call

```bash
curl -X POST localhost:8000/api/v1/filter \
  -H 'content-type: application/json' \
  -d '{
        "district": "Okara",
        "season": "rabi",
        "sowing_month": 11,
        "soil_texture": "loam",
        "soil_ph": 7.8,
        "soil_ec_ds_m": 2.1,
        "available_water_mm": 500,
        "limit": 10
      }'
```

Every field is optional except a location — supply `district`, or `lat`+`lon`, or an explicit `zone_id`.

Response shape:

```jsonc
{
  "resolution": {
    "district": "Okara",
    "province": "Punjab",
    "national_zones": [ { "id": "AEZ-IV", "name": "Northern Irrigated Plain", ... } ],
    "punjab_zones":  [ { "id": "PB-VIII", "name": "Maize-wheat mix cropping", ... } ],
    "method": "district name",
    "warning": null
  },
  "applied_filters": { "district": "Okara", "season": "rabi", ... },
  "count": 4,
  "results": [
    {
      "crop_id": "wheat",
      "crop_name": "Wheat",
      "name_ur": "گندم",
      "season": "rabi",
      "zone_id": "PB-VIII",
      "zone_layer": "punjab",
      "score": 1.0,
      "rating": "primary",
      "total_growing_period_days": 150,
      "water_requirement_mm": { "min": 450, "max": 650 },
      "calendar": {
        "sowing":  { "start": {"month": 10, "fortnight": 2}, "end": {"month": 12, "fortnight": 1},
                     "label": "Mid-October to early December" },
        "growth":  { "start_month": 12, "end_month": 3 },
        "harvest": { "start": {"month": 4, "fortnight": 1}, "end": {"month": 5, "fortnight": 1},
                     "label": "April to mid-May" },
        "source": "PMD NAMC - Punjab",
        "confidence": "high"
      },
      "reasons":  ["listed as a dominant crop of the zone", "zone soil (loam) is a preferred texture"],
      "penalties": []
    }
  ]
}
```

`reasons` come from the zone screen, `penalties` from what the farmer told you about the parcel. Both are plain sentences — safe to render straight into the app so the farmer sees *why* a crop was suggested or demoted.

---

## The recommendation pipeline

```bash
curl -X POST localhost:8000/api/v1/recommend \
  -H 'content-type: application/json' -H "X-Service-Token: $RECOMMEND_SERVICE_TOKEN" \
  -d '{"district": "Okara", "season": "rabi", "soil_texture": "loam", "soil_ph": 7.8,
       "area_acres": 12, "limit": 3}'
```

Takes every `/filter` field plus `area_acres`, `limit` (default 3), `shortlist_size` (15), `suitability_weight` (0.5) and `target_year`. A `district` the knowledge base does not know falls back to `lat`/`lon` when both are given. Each recommendation carries `rank`, `match_percent`, `suitability` (score, rating, reasons, penalties), `calendar`, `yield_estimate` (kg and maunds per acre, the level it drew on, observation counts, water-stress factor), `economics` (price, cost, revenue, profit per acre and for the parcel) and `missing` — what the pipeline lacked to cost a crop (no training data, no current price). Uncosted crops rank after every costed one. `pipeline` names the model version and price date, so the caller can store exactly what produced the plan.

### Stage 1: from parcel to shortlist

- **One zone is scored.** The parcel is placed in a district — by name, else by the centroid of its `boundary` polygon or by `lat`/`lon` (nearest district headquarters). The national AEZ is found first, then the Punjab sub-zones: if the district has a sub-zone, **the sub-zone is scored** (it is the finer layer); otherwise its AEZ is. A district listed in several zones of that layer is scored in the zone whose centroid (the mean of its districts' centroids) is nearest the parcel — never simply the one that scores highest — and `zone_selection.alternatives` names the others. Boundary corners nearer another district appear in `resolution.other_districts`.
- **Nothing disappears silently.** Season, cycle length (`max_duration_days`), `sowing_within_days`, a rotation rule that blocks the crop, and `min_score` each move a crop into `excluded` with its reason.
- **Sowing month is a penalty, not a filter.** Inside the calendar window: nothing. Up to a month outside: −0.10. Further: −0.25. Only a crop with no sowing window in the requested season is excluded.
- **Sowing soon.** `sowing_within_days` keeps crops whose sowing window is open at some point in the next N days (from `reference_date`, default today). The gateway sends 60 whenever the landowner names no season, instead of guessing one.
- **Water is estimated when it is not measured.** `available_water_mm` wins. Otherwise `irrigation`: `canal` is treated as assured; `tubewell`, `drip` and `sprinkler` get zone annual rainfall + `TUBEWELL_WATER_SHARE` (default 50%) of each crop's minimum need; `rainfed` gets zone rainfall alone. The usual shortfall penalty applies, worded as an estimate, and `water_basis` says which basis was used. Zone rainfall is an annual figure, so for one season it is an upper bound. (The yield stage's FAO-33 factor still uses only a measured `available_water_mm`.)
- **Rotation.** `previous_crops` — most recent first, crop ids or names ("Gram" finds chickpea, "Rice" both rice crops) — is checked against `rotation_rules`: `blocked` removes the crop when it follows last season's crop, `discouraged` costs 0.15, `beneficial` adds 0.05, and rules against older seasons weigh half. The table ships with a **starter set of 47 rules not yet checked against PARC guidance** (`data/rotation_rules.json`); admins edit it at `/admin/rotation-rules`, served after a reload. The gateway sends the parcel's current crop and its recorded crop history.
- **NPK is deliberately not a feasibility input.** A nutrient deficit is a reason to budget fertiliser, not to reject a crop; the parcel's N, P and K are kept for the costing stage.
- **Zone crop lists are load-bearing.** A crop missing from a zone's list is never considered there. `GET /admin/zones/coverage` lists, per zone, the active crops it leaves out.

### Stage 2: where the yield comes from

`yield_observations` holds the official **district crop yields** — MNFSR *Crops Area & Production
(District Wise)* 2021-22 to 2024-25 for every province, plus the Punjab Crop Reporting Service's wheat
estimates back to 2016-17 — loaded by `scripts/import_district_yields.py` from
`data/district_yields/` (see the README there for sources and quality checks). The importer stores the
**harvest year** (2016-17 → 2017), converts t/ha to kg/acre on the product basis AMIS prices are quoted
on (milled rice → paddy ×1.5, lint → seed cotton ×3; `data/district_yields/crop_map.json`), and writes
province and national rows as **total production / total area**, including districts the knowledge base
lacks. It only ever adds, so the container runs it on every start; its first run marks the placeholder
seed rows inactive. Rows are read on every request, so an admin's correction is live at once.

For each shortlisted crop, `district_yield.estimate` picks:

- **Wheat with ≥ 5 district harvests** (every Punjab district) → **the wheat model**
  (`app/services/wheat_model.py`, artifacts in `artifacts/wheat/`). *Trend* = a straight line through
  the district's last ≤ 10 harvests, projected to the harvest year and held to 0.8 × min … 1.2 × max.
  *Ratio* = a LightGBM regressor (CY-Bench, 27 countries, 2001–2024) predicting yield ÷ trend from the
  60 days of weather before sowing, soil, latitude and — run once per past season — the in-season
  weather. **`artifacts/wheat/pk_weather_decision.json` keeps it in `trend_only`**: a backtest with
  AgERA5 weather on 111 Punjab district-years found the weather model no better than the trend, so
  the file says `"enable_model": false` and the ratio is 1.0. The same backtest found the trend
  reading low every year, so its `trend_calibration` sets P10/P50/P90 = trend × `p10_factor` /
  `p50_factor` / `p90_factor` (read from the file, never from code — it is regenerated every year).
  The response carries the calibration's `years_used`, `forward_only_error` and
  `forward_only_coverage`. The correction was tested one year ahead; a note says so when the harvest
  is further than that past the last official one. Faisalabad, 2027 harvest (data to 2025): trend
  39.5, P10/P50/P90 37.7 / 42.4 / 48.5 × 40 kg/acre. Without the file (logged as a warning at
  start-up) the old behaviour returns: P50 = trend, P10/P90 = trend × (1 + the model's 10th/90th
  residual percentile). `GET /health` reports the model version, `enable_model` and whether the
  calibration loaded.
- **Anything else** → the average of the latest 4 harvests at the finest level that has them: the
  district (≥ 2 harvests), then the province, then Pakistan. The range is the lowest and highest of
  those harvests.
- **No official district data at all** (berseem: the source only publishes "Fodder") → a
  **default estimate**, `method: default_estimate`, read from the trained fallback model's parameters,
  which for such a crop hold only the starter data's indicative figure. It is never labelled as model
  output, and the response warns.

In `trend_only` mode the wheat figure is labelled *district trend, bias-corrected (weather model
tested: trend more accurate for Pakistan)* — or plain *district trend* without the decision file —
not model output, because the LightGBM ratio is not applied. Money fields carry `labels`: `gross_revenue_*` is **revenue before
costs**, `profit_*` is revenue before costs − input cost, and the ranking uses profit (blended with
suitability by `suitability_weight`). `input_cost_is_placeholder` is true while the input cost is still
the starter data's figure — today, for every crop — and the response warns.

Every estimate says which (`method`, `basis`, `years_used`, `sources`, `notes`).

### The trained fallback model

`yield_observations` is also its training data: reported yields (kg/acre) per crop and year, nationally, for a province or for a district. The model is **partial pooling over national → province → district plus a per-crop linear trend**: a district with many observations is trusted near its own average, one with a single observation is pulled back towards its province, and a province towards the nation (weight `n / (n + k)`). Training picks `k` by cross-validation (leave-one-out up to 300 rows, 10-fold above) and stores the fitted parameters with MAE, RMSE, MAPE, R² and the improvement over a crop-mean baseline in `yield_models`. A trained model is a JSONB row, so replicas share it with no model files. Exactly one model is active; switching back to an older one is a rollback.

Then the parcel's water: when `available_water_mm` is below the crop's minimum need, yield is scaled by FAO-33, `Ya/Ym = 1 − Ky (1 − ETa/ETm)`, using each crop's `yield_response_factor_ky`.

### The starter data is a placeholder

`data/yield_observations.json` and `data/market_prices.json` hold **one indicative national figure per crop** so the pipeline runs end to end on a fresh install; the district-yield import retires the yield rows on its first run. They are **not verified statistics** — every row says so in its `source`. Replace them in the admin panel with district and province yields (Crop Reporting Service Punjab, Pakistan Bureau of Statistics) and current prices and costs (AMIS, market committees), then train. With one row per crop the model cannot cross-validate and every estimate carries a low-evidence note.

### Admin API for the pipeline

All under `/api/v1/admin/training`, same `X-Service-Token` and `admin_user_id` contract as the knowledge-base admin API, every write audited in `kb_audit` (new actions `import`, `train`, `activate`).

| Method | Path | What it does |
|---|---|---|
| `GET` | `/summary` | Observations and price coverage per crop, the active model, whether the data changed since it was trained |
| `GET` / `POST` | `/yields` | List (`?crop_id=&province=national\|<province>&district=&year=&active=`) / add an observation |
| `POST` | `/yields/import` | Add up to 5000 observations, all or nothing |
| `PUT` / `DELETE` | `/yields/{id}` | Edit (`active: false` keeps a row out of training) / delete |
| `GET` / `POST` | `/prices` | List / add a price (`province` null = national; latest `effective_from` ≤ today wins, a provincial price beats the national one) |
| `PUT` / `DELETE` | `/prices/{id}` | Edit / delete a price |
| `POST` | `/prices/import-amis` | Fetch today's Punjab mandi quotes from AMIS.pk into `mandi_prices` and derive a Punjab `market_prices` row per crop (median FQP, Rs/40 kg). Never overwrites an admin's price for the same day; one `kb_audit` `import` row. 502 if AMIS could not be read at all |
| `GET` | `/models`, `/models/{id}` | Model versions with metrics; one with its parameters |
| `POST` | `/models` | Train on the active observations (`activate`, default true) |
| `POST` | `/models/{id}/activate` | Serve recommendations with that model |

Also `GET /api/v1/admin/calendar` (current calendar rows, flat, with ids), `GET /api/v1/admin/audit` (the audit log, newest first), `GET /api/v1/admin/zones/coverage` (active crops each zone's list leaves out) and `GET`/`POST /api/v1/admin/rotation-rules`, `PUT`/`DELETE /api/v1/admin/rotation-rules/{id}`. Training data, prices and models are read per request — a write is live at once; knowledge-base edits still need `POST /admin/reload` or the cache TTL.

---

## Endpoints

| Method | Path | What it does |
|---|---|---|
| `GET`  | `/api/v1/health` | Liveness plus row counts per dataset |
| `GET`  | `/api/v1/sources` | Provenance block for every dataset |
| `POST` | `/api/v1/filter` | **The filter.** Parcel in, ranked crop shortlist out |
| `GET`  | `/api/v1/filter` | Same thing in query-string form |
| `GET`  | `/api/v1/zones` | Both zone layers; `?layer=`, `?province=` |
| `GET`  | `/api/v1/zones/resolve` | Parcel → zones; `?district=` or `?lat=&lon=` |
| `GET`  | `/api/v1/zones/districts` | 124 districts with province, zones, centroid |
| `GET`  | `/api/v1/zones/{zone_id}` | One zone; national zones also list their Punjab sub-zones |
| `GET`  | `/api/v1/zones/{zone_id}/crops` | The scored crop screen for that zone |
| `GET`  | `/api/v1/crops` | Crop reference data; `?season=`, `?category=`, `?max_duration_days=` |
| `GET`  | `/api/v1/crops/{crop_id}` | One crop — FAO stages, Kc, rooting depth, water need, tolerances |
| `GET`  | `/api/v1/crops/{crop_id}/cycle?sowing_date=` | FAO stages projected onto real dates |
| `GET`  | `/api/v1/calendar` | Calendar entries; `?province=`, `?crop_id=`, `?season=` |
| `GET`  | `/api/v1/calendar/month/{month}` | What to sow (or harvest) this month; `?province=`, `?phase=` |
| `POST` | `/api/v1/recommend` | **The pipeline.** Parcel in, ranked and costed crops out (`RECOMMEND_SERVICE_TOKEN`) |
| `GET`  | `/api/v1/prices` | The price in force per crop with `status` (live / stale / manual / placeholder / missing), source and latest mandi summary; `?province=` |
| `GET`  | `/api/v1/prices/{crop_id}/history` | Daily AMIS mandi median / low / high, and price changes; `?province=`, `?days=` |
| `GET`  | `/api/v1/prices/{crop_id}/markets` | Each Punjab mandi's quote on one day; `?on=` (default the latest) |
| `POST` | `/api/v1/kb/search` | The assistant's knowledge base: `{query, rewrites?, crops?, lang?, doc_types?, countries=["PK","ZZ"], mode="hybrid", limit=6}` (ZZ = international FAO/WHO guides) → passages with citation (document, page, section), `match` (how each was found), `crops_named`, the `mode` actually used, and `warnings` (no match, foreign guidance, international-guide note, unread sources on the topic) |
| `GET`  | `/api/v1/kb/documents` | Every source with pages read, `pages_missing` by reason and `skip_reason` |
| `GET`  | `/api/v1/kb/chunks/{id}` | One passage, for a citation |
| `POST` | `/api/v1/nlp/classify` | `{text}` → `intent` (kb_question, farm_status, finance, market_price, diagnosis, greeting, out_of_scope), `confidence`, `low_confidence` (< 0.5), `lang` (ur / roman_ur / en), `features`, `alternatives` |

---

## The assistant's search and classifier (SRS M9 FE-1, FE-4)

**Search** (`app/services/kb_search.py`, `kb_embed.py`, `kb_crops.py`) has three modes.
`text` is PostgreSQL full text (English stemmed, Urdu as written). `vector` compares the question's
`intfloat/multilingual-e5-small` embedding with every passage's: 384 floats in `kb_chunks.embedding`
(`real[]`; the database image has no pgvector, and at ~4,500 passages the service holds them in memory
and compares them by brute force). `hybrid`, the default, fuses the rankings by **Reciprocal Rank
Fusion** (k = 60), plus a ranking within the crops the question names in English, Urdu or Roman Urdu.
That ranking is a boost, not a filter. At most two passages come from one document while others remain.
The gateway sends its LLM's English and Urdu rewrite of the question as `rewrites`, and each phrasing's
rankings join the fusion. If the model is missing, search runs as `text` and says so in `mode`.

The vectors ship with the build (`data/knowledge_base/embeddings.npz`, float16). The loader takes a
passage's vector from that file when its content hash matches and embeds only the rest, so a container
start does not spend a quarter of an hour on a CPU. After rebuilding the corpus, run
`python scripts/load_knowledge_base.py --export-embeddings`; `test_kb.py` fails until you do.

Measured by `scripts/eval_retrieval.py` on `data/eval/questions.jsonl`: 86 questions (47 English,
24 Urdu, 15 Roman Urdu, 5 off-topic), each labelled with the documents that answer it. Recall@5 is the
share of answerable questions with such a passage in the top 5:

| | text | vector | hybrid |
|---|---|---|---|
| question only | 0.63 | 0.74 | **0.77** (MRR@10 0.68) |
| plus English + Urdu rewrite | 0.83 | 0.85 | **0.89** (MRR@10 0.78) |

The rewrites in that second row are hand-written (`data/eval/rewrites_oracle.jsonl`), so the row is an
upper bound on the gateway's LLM rewriting, not a measurement of it. By language, hybrid without
rewrites: Urdu 0.87, Roman Urdu 0.86 (text alone: 0.21), English 0.68. English is weakest because most
Pakistani crop guidance here is in Urdu, and e5-small links English to Urdu only weakly. Rejecting
off-topic questions is the classifier's job: full text matches some word of almost any question.
Full results: `artifacts/eval/`.

**Classifier** (`app/services/nlp.py`). Urdu script is detected by rule (share of Arabic-script letters).
Roman Urdu vs English, and the intent, are logistic regressions trained on `data/nlp/intents.csv`:
446 hand-written messages, 7 intents × 3 languages. The intent model uses character n-grams, word
n-grams and the e5 sentence embedding ×4. `python scripts/train_intent.py` retrains it and writes
`artifacts/nlp/intent.joblib` and `metrics.json`. Stratified 5-fold cross-validation:

| | accuracy | macro F1 |
|---|---|---|
| intent, n-grams + embedding (served) | 0.93 | 0.93 (en 0.98, ur 0.93, roman_ur 0.86) |
| intent, n-grams only (fallback without the model) | 0.78 | 0.76 |
| language (ur / roman_ur / en) | 0.99 | |

The weakest class is `out_of_scope` (F1 0.85). It fails safe: a misread off-topic question goes to
knowledge-base search, which answers "not covered". If the installed scikit-learn differs from the
one that saved the artifact, the model is retrained from the CSV in memory at first use.

---

## The layered zone model

Two layers, as you asked for:

**Layer 1 — 10 national agro-ecological zones** (`AEZ-I` … `AEZ-X`), the PARC classification carried in FAO GAEZ. Covers the whole country: Indus Delta, Southern Irrigated Plain, Sandy Desert, Northern Irrigated Plain, Barani Lands, Wet Mountains, Northern Dry Mountains, Western Dry Mountains, Dry Western Plateau, Sulaiman Piedmont.

**Layer 2 — 14 Punjab agro-ecological zones** (`PB-I` … `PB-XIV`) from FAO's 2019 *Agro-ecological zones of Punjab* — the same set you already chose for the stage-1 crop norms. Each carries `parent_national_zone`, so a Punjab parcel resolves to both layers and the filter automatically prefers the finer one.

A Chakwal parcel resolves to `AEZ-V` (Barani Lands) **and** `PB-XIII` (Groundnut – medium rainfall); groundnut comes back tagged `zone_layer: "punjab"` because the sub-zone is the better answer.

---

## Data provenance

| File | Rows | Source |
|---|---|---|
| `crops.json` | 21 crops | FAO-56 Tables 11 (stage lengths), 12 (Kc, plant height), 22 (rooting depth, depletion fraction); FAO Irrigation Water Management Manual 3 Ch.3; FAO Land & Water crop sheets |
| `zones_national.json` | 10 zones | PARC *Agro-ecological Regions of Pakistan*; FAO GAEZ v4 Pakistan layer |
| `zones_punjab.json` | 14 zones | FAO *Agro-ecological zones of Punjab – Pakistan* (CA6938EN, 2019), Table 4 |
| `districts.json` | 124 districts | Generated from the two zone layers by `scripts/build_districts.py` |
| `crop_calendar.json` | 72 entries | PMD National Agromet Centre *Seasonal Crop Calendar* sheets for Punjab, Sindh, KP and Balochistan, cross-checked against provincial production technology |
| `zone_crop_suitability.json` | 185 rows | Generated by `scripts/build_suitability.py` from the zone layers + `crops.json` |

The PMD sheets are joint products with the provincial departments — CRS Agriculture Department Punjab, Agriculture Extension Service Sindh, Bureau of Agriculture Information KP, Directorate of Agriculture Information Balochistan.

Regenerate the derived files after editing any source file:

```bash
python scripts/build_districts.py
python scripts/build_suitability.py
```

---

## How the screen scores

Deliberately simple and inspectable — it is a feasibility filter, not a model. Full rules live in the docstring of `scripts/build_suitability.py`.

**Zone score** (baked into `zone_crop_suitability.json`):

- 1.00 if the crop is a dominant crop of the zone, else 0.70
- ±soil: +0.10 exact texture-class match; −0.05 / −0.15 / −0.25 by distance on the USDA coarseness index
- −0.20 / −0.10 if water requirement exceeds zone rainfall and the zone has no / only partial assured irrigation
- −0.15 if the zone's summer max exceeds the crop's tolerance (kharif crops only)
- −0.15 if the zone's winter min falls below it (rabi crops only)

**Parcel adjustments** (applied per request, in `app/services/filters.py`):

- soil texture mismatch — same USDA coarseness logic, shared code in `app/services/soil.py`
- pH outside the crop's range — −0.10 near, −0.20 far
- salinity above the crop's threshold — −0.15, or −0.30 if more than 1 dS/m over
- available water below the crop's minimum — −0.15, or −0.35 if short by more than 30%

Buckets: `primary` ≥ 0.85, `suitable` ≥ 0.60, `marginal` ≥ 0.40, else `not_recommended`.

Salinity is worth a look — ask for Bhakkar at EC 7 dS/m and barley (threshold 8.0) survives clean while onion (threshold 1.2) is pushed down with the reason attached.

---

## Known limits — read before the demo

1. **District → Punjab zone mapping is indicative.** CA6938EN delineates its zones on a raster and publishes no district lookup table. The lists in `zones_punjab.json` were derived from the zone names, the report's regional references (Cholistan, Thal, Potohar, Rod-e-Kohi) and Punjab's conventional cropping regions. Every record carries `district_assignment: "indicative"`. Replace with a polygon lookup when you can get the FAO shapefile — that is the single biggest accuracy win available here. Twelve districts are still listed in two or three sub-zones (`KNOWN_PUNJAB_OVERLAPS` in `tests/test_zone_integrity.py` — shrink-only, and a test fails on any new overlap); the screen scores the nearest. Migration 0006 corrected PB-XIV, which had parent AEZ-VI (no shared district) and duplicated PB-XIII's Rawalpindi and Attock: PB-XIV is now Murree + Islamabad under AEZ-V.

2. **lat/lon resolution is nearest-district-headquarters, not point-in-polygon.** Good enough to route a parcel; a parcel near a district boundary can land in the neighbouring zone. Every lat/lon response carries a `warning` saying so. This is the natural place to swap in your PostGIS layer — `app/services/zones.py` is the only file that would change.

3. **Punjab zone rainfall figures for zones XI–XIV run higher than PMD station normals** for the same areas. They are reproduced exactly as printed in CA6938EN Table 4 and flagged `rainfall_reported_as_published: true`. Read them as the report's own zone index, not as gauge rainfall.

4. **The PMD calendars are month/fortnight graphics**, not tabular data — coloured bands across a Jan–Dec grid. Windows read directly off the sheet are marked `confidence: "high"`; where a band straddles a month boundary, or where the crop was filled in from provincial production technology instead, the entry is marked `"medium"`. The month is reliable in both cases; the fortnight is approximate in the second.

5. **21 crops, not the full 45** from your AEZ norms table. FAO stage-length data exists cleanly for these; extending the list means accepting gaps in the FAO columns.

6. **Fruit and perennial crops are out of scope.** The PMD sheets cover mango, banana, date, guava, apple, apricot, citrus, grapes, olive, pistachio — none are in `crops.json`, because the FAO annual-crop stage model does not describe them. Add them as a separate perennial schema when the planner needs orchards.

7. **`zone_crops.zone_id` and `zone_districts.zone_id` have no foreign key.** The id points into `national_zones` *or* `punjab_zones`, selected by `zone_layer`, and PostgreSQL cannot declare a foreign key to one of two tables. `CHECK (zone_layer IN ('national','punjab'))` constrains the layer only. The id itself is checked by the loader, which refuses to serve a knowledge base whose link rows name a zone that does not exist in that layer — and the admin write endpoints reject an id that is not a zone of the stated layer before inserting. A row written any other way is only caught on the next load.

---

## Wiring it into Cropsify

The Node/Express backend is the only caller. It owns user authentication and roles and holds two service tokens: `AGRO_RECOMMEND_TOKEN` for `/recommend` (landowners) and `AGRO_ADMIN_TOKEN` for `/admin/*` (admins). In `docker-compose.yml` this service has no host port.

- `POST /api/v1/recommendations` (landowner) — loads the landowner's parcel, maps its soil type, pH, area, district (from `location`) and boundary centroid onto a `/recommend` request, and stores the full result in `crop_recommendations` so later edits never rewrite an issued plan. `POST /api/v1/recommendations/:id/accept` makes the chosen crop the parcel's active crop.
- `/api/v1/admin/agro/*` (admin) — forwards to this service's `/admin/*`, stamping `admin_user_id` from the verified JWT; `/api/v1/admin/agro/kb/*` forwards knowledge-base reads. The React admin panel's Pipeline & models, Training data, Market prices and Knowledge base pages use it.

```
Flutter app (landowner) → Node gateway (JWT + role) → POST /api/v1/recommend
                                   ↓
                          feasibility screen → yield model → × market price → ranked top crops
```

The soil fields (`soil_texture`, `soil_ph`, `soil_ec_ds_m`) map straight onto the lab-report values the farmer types in or photographs, so the filter gets sharper exactly as the farmer gives you more.

Environment: `DATABASE_URL`, `DATABASE_SCHEMA` (default `agro_kb`), `CACHE_TTL_SECONDS` (knowledge-base cache, default 600), `RECOMMEND_SERVICE_TOKEN` and `ADMIN_SERVICE_TOKEN` (an empty token disables its endpoints), `CROPSIFY_CORS_ORIGINS` (empty by default — server-to-server calls need no CORS).

The knowledge base is cached per process (TTL); training data, prices and models are read per request, and a trained model is a database row — so the service scales horizontally, with the one caveat that a knowledge-base reload reaches only the replica that received it (the others catch up within the TTL).
