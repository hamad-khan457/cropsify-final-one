# Cropsify — Architecture Overview

Cropsify is a set of services, and clients reach only one of them. The Flutter mobile app and the React
admin panel talk to a single Node/Express API, the gateway. Three private Python microservices sit behind
it: one recommends crops, one analyses satellite imagery, and one is the AI assistant (classifier,
knowledge base, language model). Each service owns its own database on one PostgreSQL + PostGIS server.
The disease-detection model runs on the phone.

## High-level diagram

```mermaid
flowchart LR
    subgraph Clients
        app["Flutter mobile app<br/>landowner · manager · worker<br/>+ TFLite disease model (on device)"]
        web["React admin panel<br/>Vite + Tailwind, served by nginx :3000"]
    end

    subgraph Server["Docker network"]
        api["Node.js API — Express 4 :5000<br/>/api/v1 · JWT auth · role checks<br/>rate limiting · in-process job scheduler"]
        agro["Agro service — FastAPI :8000<br/>crop recommendation pipeline<br/>(internal only)"]
        sat["Satellite service — FastAPI :8001<br/>Sentinel-2 · NDVI/NDMI · DBSCAN<br/>(stateless, no DB)"]
        assist["Assistant service — FastAPI :8002<br/>classifier · hybrid search · RAG<br/>(internal only)"]
        db[("PostgreSQL 16 + PostGIS<br/>cropsify_db → API<br/>cropsify_agro → agro service<br/>cropsify_assistant → assistant")]
        ollama["Ollama (optional)<br/>self-hosted language model"]
        files[("File storage<br/>backend/uploads or S3")]
    end

    subgraph External["External services"]
        safepay["Safepay<br/>payments"]
        imagery["Earth Search / Earth Engine<br/>Sentinel-2 imagery"]
        meteo["Open-Meteo<br/>weather"]
        fcm["Firebase Cloud Messaging<br/>push only"]
        smtp["SMTP<br/>email"]
        amis["AMIS.pk<br/>market prices"]
        openrouter["OpenRouter<br/>language model"]
    end

    app -- "REST + JWT" --> api
    web -- "REST + JWT" --> api
    api -- "service token" --> agro
    api -- "service token" --> sat
    api -- "service token, SSE" --> assist
    api --> db
    agro --> db
    assist --> db
    assist --> openrouter
    assist -.-> ollama
    api --> files
    sat --> imagery
    agro --> amis
    api --> safepay
    api --> meteo
    api --> fcm
    api --> smtp
    fcm -. push .-> app
```

## The parts

| Part | Folder | Tech | Job |
|---|---|---|---|
| Mobile app | `cropsify/` | Flutter 3.24, Provider | One app for all three field roles. Landowners manage parcels, plans, approvals and billing. Managers run tasks, workers and expenses. Workers check in by GPS and complete jobs. Works offline through an outbox that replays writes later. |
| Admin panel | `web/` | React 18, Vite, Tailwind, axios | Users and suspensions, knowledge base, training data, market prices, support tickets, audit log, platform insights. |
| Backend API | `backend/` | Node 20, Express 4, `pg` (raw SQL) | The only public entry point. Handles identity, roles, business rules, files, notifications, billing and all scheduled jobs. |
| Agro service | `cropsify-agro-service/` | FastAPI, SQLAlchemy Core, LightGBM | Crop knowledge base plus the recommendation pipeline. Owns the `cropsify_agro` database. |
| Satellite service | `ml/satellite-service/` | FastAPI, Earth Engine API | Fetches Sentinel-2 imagery, computes vegetation indices and finds stressed zones. Keeps no data of its own. |
| Assistant service | `ml/assistant-service/` | FastAPI, SQLAlchemy Core, scikit-learn, sentence-transformers, httpx | The AI assistant's NLP and RAG: intent and language classifier, hybrid search over 42 farming guides, the cited answer from the language model (OpenRouter, or Ollama), and the safety rules on it. Owns the `cropsify_assistant` database. |
| Disease model | `ml/model/` | TFLite (`cropsify_disease_b3_fp16.tflite`) | Leaf-disease classifier that is bundled into the app and runs on the phone. |
| Database | `backend/migrations/`, `postgres/init/` | PostgreSQL 16 + PostGIS 3.4 | One server, a database per service, each reached only with its own role. PostGIS measures parcel area and checks geofences. |

## Backend in more detail

Each feature is a module under `backend/src/modules/<feature>/` with the same five layers:

```
routes → validators → controller → service → repository → PostgreSQL
 (who)    (shape)      (HTTP)      (rules)     (SQL only)
```

- **Cross-cutting code:** `middleware/` (auth, role, validate, rate limit, idempotency, errors), `utils/`
  (JWT, bcrypt, OTP, PII encryption, response envelope, service clients) and `config/` (connection
  pool, migration runner).
- **Main modules:** auth, users, parcels, managers, workers, tasks, finance (ledger), plans,
  recommendations, satellite, weather, messages, notifications, billing (Safepay), support,
  attachments, admin.
- **Authorization:** roles are checked by `authorize()`. Access to a specific parcel (owner, or a manager
  with view-only, standard or full rights) is checked in one place, `parcels/parcel.access.js`.
- **Background jobs:** `backend/src/jobs/index.js` runs 15 timers inside the API process, covering
  weather polling, satellite passes, task escalation, plan task creation, digests, price import and
  billing renewals. Each run is logged in `job_runs`.
- **Responses:** every response is `{ success, message, data }`. Field errors come back as
  `errors: [{ field, message }]`.

## The ML and analysis parts

| Model / pipeline | Where it runs | Input → output |
|---|---|---|
| Crop recommendation | Agro service | Parcel soil, pH, salinity, water, location and crop history → ranked crops with reasons. The pipeline has four stages: (1) feasibility filter by agro-ecological zone, season, soil and rotation; (2) expected yield; (3) profit from market prices; (4) ranking. |
| Yield model | Agro service | Wheat uses a LightGBM model (`artifacts/wheat/`). Other crops use a district → province → national average of official yields, reduced by an FAO-33 water-stress factor. |
| Satellite stress detection | Satellite service | Field boundary → per-pixel NDVI/NDMI → DBSCAN clusters of stressed pixels → confirmed zones. The Node API then logs a risk and creates an investigation task for the manager. |
| Disease detection | Phone (TFLite) | Leaf photo → top-5 diseases with confidence and a treatment guide. The server only stores the result. |

## How a typical request flows

```
Flutter screen → AppState → repository → ApiService (adds JWT, refreshes it)
  → Express route → validator → controller → service → repository → PostgreSQL
```

A crop recommendation adds one hop. The API builds the request from the parcel row in the database,
never from client input, calls the agro service with a service token, and stores the result as a
snapshot. When the landowner accepts a crop, a seasonal plan is generated and its activities become
tasks for the parcel's manager.

## Deployment

`docker-compose.yml` runs six containers, plus one optional:

- `postgres` (one server: `cropsify_db`, `cropsify_agro`, `cropsify_assistant`)
- `backend` (on start it runs migrate → seed admin → server)
- `agro-service` (no host port)
- `satellite-service` (bound to localhost only)
- `assistant-service` (no host port; on start it migrates and loads the knowledge base)
- `web` (nginx)
- `ollama`, only with `docker compose --profile llm up` (a self-hosted language model)

The backend starts once every service reports healthy.

Configuration comes from a single `.env` file at the repo root, which is gitignored.

For the full analysis, see the detailed review in `documents/Cropsify-Architecture-and-Code-Review.pdf`
and `docs/ARCHITECTURE.md`.
