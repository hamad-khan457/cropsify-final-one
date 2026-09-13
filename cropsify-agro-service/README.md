# Cropsify Agro-Zone & Crop-Cycle Service

A standalone FastAPI microservice that answers, for any parcel in Pakistan:

- **which agro-ecological zone it sits in** — national AEZ plus the Punjab sub-zone where one applies
- **which crops are feasible there, and why** — a scored screen with the reasoning attached to every hit
- **when each crop is sown, grown and harvested** in that province — from the PMD crop calendars
- **how long each growth stage runs** — FAO-56 stage lengths, projectable onto real dates

This is **stage 1 of the Cropsify crop planner**: the feasibility filter that hands a short list to the yield → revenue ranking step. It holds no model and makes no predictions — it is reference data plus a transparent rule screen.

---

## Quick start

```bash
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
                   # test_admin.py: the admin write path, against its own schema
```

`tests/test_admin.py` resets, migrates and seeds a throwaway schema (`agro_kb_test`, override with `AGRO_KB_TEST_SCHEMA`) so writes never touch the live knowledge base. Create it once as a superuser: `CREATE SCHEMA agro_kb_test AUTHORIZATION agro_kb;`

### Reaching the database on the Cropsify development machine

The knowledge base lives in schema `agro_kb` of the platform's `cropsify_db` container, through its own `agro_kb` role (credentials in the gitignored `.env`; see `.env.example`).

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

1. **District → Punjab zone mapping is indicative.** CA6938EN delineates its zones on a raster and publishes no district lookup table. The lists in `zones_punjab.json` were derived from the zone names, the report's regional references (Cholistan, Thal, Potohar, Rod-e-Kohi) and Punjab's conventional cropping regions. Every record carries `district_assignment: "indicative"`. Replace with a polygon lookup when you can get the FAO shapefile — that is the single biggest accuracy win available here.

2. **lat/lon resolution is nearest-district-headquarters, not point-in-polygon.** Good enough to route a parcel; a parcel near a district boundary can land in the neighbouring zone. Every lat/lon response carries a `warning` saying so. This is the natural place to swap in your PostGIS layer — `app/services/zones.py` is the only file that would change.

3. **Punjab zone rainfall figures for zones XI–XIV run higher than PMD station normals** for the same areas. They are reproduced exactly as printed in CA6938EN Table 4 and flagged `rainfall_reported_as_published: true`. Read them as the report's own zone index, not as gauge rainfall.

4. **The PMD calendars are month/fortnight graphics**, not tabular data — coloured bands across a Jan–Dec grid. Windows read directly off the sheet are marked `confidence: "high"`; where a band straddles a month boundary, or where the crop was filled in from provincial production technology instead, the entry is marked `"medium"`. The month is reliable in both cases; the fortnight is approximate in the second.

5. **21 crops, not the full 45** from your AEZ norms table. FAO stage-length data exists cleanly for these; extending the list means accepting gaps in the FAO columns.

6. **Fruit and perennial crops are out of scope.** The PMD sheets cover mango, banana, date, guava, apple, apricot, citrus, grapes, olive, pistachio — none are in `crops.json`, because the FAO annual-crop stage model does not describe them. Add them as a separate perennial schema when the planner needs orchards.

7. **`zone_crops.zone_id` and `zone_districts.zone_id` have no foreign key.** The id points into `national_zones` *or* `punjab_zones`, selected by `zone_layer`, and PostgreSQL cannot declare a foreign key to one of two tables. `CHECK (zone_layer IN ('national','punjab'))` constrains the layer only. The id itself is checked by the loader, which refuses to serve a knowledge base whose link rows name a zone that does not exist in that layer — and the admin write endpoints reject an id that is not a zone of the stated layer before inserting. A row written any other way is only caught on the next load.

---

## Wiring it into Cropsify

The Node/Express backend calls this over HTTP; nothing here touches your database.

```
Flutter app → Node/Express → POST /api/v1/filter → shortlist of 3-15 crops
                                   ↓
                          yield model → × market price → top 3 by revenue
```

The soil fields (`soil_texture`, `soil_ph`, `soil_ec_ds_m`) map straight onto the lab-report values the farmer types in or photographs, so the filter gets sharper exactly as the farmer gives you more.

Point `CROPSIFY_DATA_DIR` at a different folder to swap the datasets without touching code. `CROPSIFY_CORS_ORIGINS` takes a comma-separated allowlist (defaults to `*` — tighten it before anything public).

The whole service is read-only and loads into memory at startup, so it scales horizontally with no coordination.
