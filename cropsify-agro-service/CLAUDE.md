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
python scripts/load_knowledge_base.py      # data/knowledge_base -> kb_documents/kb_chunks; idempotent
python scripts/load_knowledge_base.py --export-embeddings   # after rebuilding the corpus
python scripts/train_intent.py            # after editing data/nlp/intents.csv
python scripts/eval_retrieval.py          # recall@5 / MRR, text vs vector vs hybrid
```

From the host, the database is on **5433**, not 5432 (a native Windows PostgreSQL owns 5432).
Both seed scripts refuse to overwrite existing rows; `--if-empty` turns the refusal into a no-op.

## Layout

```
app/routers/    recommend · filter · crops · zones · calendar · prices · kb · nlp · admin · admin_training — thin
app/services/   zones · suitability · soil · yield_model · economics · rotation · calendar · recommend
                amis (AMIS.pk fetch + parse) · prices (import + reads)
                kb_search · kb_embed · kb_crops (assistant's hybrid search) · nlp (intent + language classifier)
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
3. **Yield** — expected kg/acre for the crop's next harvest year (`district_yield.py`): the wheat model
   (`wheat_model.py`, trend × LightGBM ratio, `trend_only` with a bias-corrected trend while
   `pk_weather_decision.json` says the weather model loses to the trend) for wheat with
   5+ district harvests, else the 4-year district → province → national average of the official yields
   (`scripts/import_district_yields.py`). The trained model is only a fallback for a crop with no yields.
   Reduced by the FAO-33 water-stress response.
4. **Economics** — `yield × price per 40 kg − input cost per acre`, scaled by `area_acres`, with a P10–P90
   revenue range.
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
- **Market prices: live for Punjab, placeholder elsewhere.** There is no PASSCO feed (FR2.10 assumes an
  API that does not publicly exist). `POST /admin/training/prices/import-amis` (run every 6 h by the Node
  job `import_market_prices`) scrapes AMIS.pk and writes a Punjab price per crop: the **median FQP across
  mandis**, input cost carried from the latest admin row. Sindh/KP/Balochistan parcels still get the
  national seed placeholder, and sugarcane, berseem and soybean are not on AMIS (`amis.NOT_QUOTED`).
  It is **today's spot price**, used as the harvest price — no forecasting. Some crops rest on one mandi;
  `GET /prices` reports the quote count. Mapping AMIS commodities to crops is `amis.CROP_COMMODITIES` —
  each commodity must be on the same product basis as the crop's yield row (paddy, phutti, dry chilli).
- **Yield observations are sparse.** Treat model confidence accordingly and keep surfacing it.
- **The wheat weather model is off for Pakistan.** `artifacts/wheat/pk_weather_decision.json` (from
  the AgERA5 backtest, regenerated yearly) has `enable_model: false`, so it runs `trend_only` (ratio
  1.0) with a bias-corrected trend: P10/P50/P90 = trend × the file's factors, tested one year ahead on
  Punjab only. Never hard-code those factors. Without the file it falls back to the global residual
  range. Say which wherever the figure is shown.
- **District rows follow the knowledge base's province.** When an admin corrects a district's province,
  the next import moves its yield rows with it (`_follow_district_provinces`). Province and national
  fallbacks are computed from the source's own provinces. Six border districts that `build_districts.py`
  used to file under Punjab are now overridden there.
