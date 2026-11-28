# ml/satellite-service/ — satellite ML microservice

FastAPI + Pydantic, plain Python maths. Strategy steps 3–6 of Module 3: fetch Sentinel-2, NDVI/NDMI,
drop healthy pixels, DBSCAN zones, compare. **Stateless and database-free**; published on
`127.0.0.1:8001` only, never the LAN; the Node API is the only caller.
Root rules: [../../CLAUDE.md](../../CLAUDE.md). The pipeline, API and thresholds are in
[README.md](README.md); setup and troubleshooting in [docs/SATELLITE-SETUP.md](../../docs/SATELLITE-SETUP.md).

## Commands

```bash
uvicorn app.main:app --reload --port 8001
pytest -q
```

The PostGIS parity tests use the Docker database on **5433** (`TEST_DB_*` to override) and skip when it
is unreachable. A skip is not a pass: say so when reporting.

## Layout

```
app/routers/    health · analyse · cluster                      — thin
app/pipeline/   rules · analyse · dbscan · utm                  — the maths, no I/O
app/imagery/    providers · earthsearch · cog · gee · common · http
app/schemas.py  Pydantic contract with the Node API
app/config.py   environment, read once
```

## Non-negotiables

- **No database, ever.** What the service needs arrives in the request. What it doesn't have (the last
  usable pass) Node loads and sends as `previous`. Don't add a connection to fetch it "for convenience".
- **The schemas are a published contract.** Node's `satellite.strategy.js` and `satellite.client.js`
  read these shapes, and `backend/tests/satellite*.test.js` stand in for the service with them, so a
  renamed field passes both suites while breaking the real run. Update both sides together and do one
  real `npm run satellite:run`.
- **Thresholds live in `rules.py`, quoted from the SRS.** Changing one changes which fields get a
  manager sent to them. Keep the SRS reference comment next to it.
- **`model_version` must be true.** Bump `dbscan.MODEL_VERSION` when the clustering changes. There is
  no fallback implementation anywhere else; that's deliberate, so a stored zone always names the model
  that drew it.
- **Failures are explicit.** No provider → 503 with the reason; imagery source failed → 502
  (`ProviderError`). Never return a partial result: Node retries the whole parcel.
- **Every result carries its reason.** `confirmation` and `cause_explanation` are shown to users.
- **One external package beyond FastAPI: `earthengine-api`.** The COG reader is deliberately `zlib` +
  HTTP. Ask before adding numpy, rasterio, GDAL or similar.
- **Secrets.** The Earth Engine key is mounted read-only at `/srv/secrets`. Never log it, print it or
  copy it into the image.

## Known limitations

- **Earth Search needs a decent link.** It downloads the tiles itself; at ~10–30 kB/s a 1.5 MB read
  misses its deadline and the parcel goes to `retry`. Earth Engine reduces server-side (one parcel in
  ~12 s on the same link), so it is the provider in use; Earth Search stays the no-account default.
- **10 m pixels.** Anything smaller than ~0.1 ha is dropped by design (LI-8).
- **No U-Net (ER10).** Confirmation is the two statistical checks in `rules.py`; see
  `docs/ARCHITECTURE.md` "Deliberate divergences".
