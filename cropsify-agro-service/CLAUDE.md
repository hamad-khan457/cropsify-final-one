# cropsify-agro-service/ — crop recommendation microservice

FastAPI + SQLAlchemy Core over the `agro_kb` schema. **Never exposed publicly** — no host port in
`docker-compose.yml`; the Node API is the only caller.
Root rules: [../CLAUDE.md](../CLAUDE.md). This service's own [README.md](README.md) has the pipeline in
full detail — read it before changing the maths.

## Commands

```bash
uvicorn app.main:app --reload --port 8000
pytest -q
alembic upgrade head
python scripts/seed_from_json.py --if-empty
python scripts/seed_training_data.py --if-empty
```

From the host, the database is on **5433**, not 5432 (a native Windows PostgreSQL owns 5432).
Both seed scripts refuse to overwrite existing rows; `--if-empty` turns the refusal into a no-op.

## Layout

```
app/routers/    recommend · filter · crops · zones · calendar · admin · admin_training   — thin
app/services/   zones · suitability · soil · yield_model · economics · rotation · calendar · recommend
app/tables.py   SQLAlchemy Core tables (no ORM)
app/models*.py  Pydantic contracts — models.py, models_pipeline.py, models_write.py
alembic/        migrations for agro_kb
```

## Pipeline

`zone resolution → feasibility filter → yield model → economics → ranking`

1. **Zones** — a district name wins; otherwise the boundary centroid (or lat/lon) is matched to the
   **nearest district headquarters**. Not polygon containment — see the limitation below.
2. **Feasibility** — soil texture, pH, salinity (EC), water availability, sowing window, crop rotation.
   Produces a scored shortlist **with reasons**.
3. **Yield** — expected kg/acre from the active trained model, reduced by the FAO-33 water-stress response.
4. **Economics** — `yield × price per 40 kg − input cost per acre`, scaled by `area_acres`.
5. **Ranking** — `w × suitability + (1 − w) × profit / best profit`.

## Non-negotiables

- **Every output carries its reasons.** `warnings` and per-crop reason lists are part of the contract, not
  decoration. A ranking a farmer cannot interrogate is not acceptable output for this product — it is the
  thing the SRS criticises competitors for.
- **Admin writes are versioned and audited, never destructive.** The previous row goes to a `*_history`
  table; the action goes to `kb_audit` with `admin_user_id`. That id comes from the gateway's verified
  JWT — **never trust an id in the request body.**
- **Two service tokens, kept apart.** `AGRO_RECOMMEND_TOKEN` for `/recommend`, `AGRO_ADMIN_TOKEN` for
  `/admin/*`. A leaked recommend token must not be able to write the knowledge base.
- **Pydantic models are a published contract.** The Node API reads these shapes; changing one is a
  breaking change to a consumer you can see. Grep `backend/src/modules/recommendations/` first.
- **Recommendations are snapshots.** The Node side stores `result` verbatim in `crop_recommendations`.
  Retraining a model or editing a price must never change a plan a landowner already accepted — do not
  add an endpoint that recomputes one in place.

## Known limitations — say these out loud, don't paper over them

- **District resolution is nearest-headquarters, not polygon containment.** `data/districts.json` says so
  in its own metadata ("Replace with PostGIS polygon lookup for production accuracy"), and `zones.py`
  attaches a warning to every resolution, plus an `other_districts` list when boundary corners fall
  nearer a neighbour. **PostGIS is now installed** and this role's `search_path` is `agro_kb, public`, so
  `ST_Contains` over real district polygons is unblocked whenever the polygons are sourced.
- **Market prices are placeholder figures**, admin-managed. There is no PASSCO feed (the SRS's FR2.10
  assumes an API that does not publicly exist). Any profit number is only as good as this table.
- **Yield observations are sparse.** Treat model confidence accordingly and keep surfacing it.
