# Cropsify

**Intelligent farm management for Pakistani landowners, farm managers and workers.**

Cropsify helps a landowner map their land parcels, get crop recommendations based on the agro-ecological zone, soil and water of each parcel, diagnose crop diseases from a photo, and run day-to-day farm work with their managers and workers. Admins manage users, the crop knowledge base, yield training data and market prices from a web panel.

---

## Contents

- [Features](#features)
- [Architecture](#architecture)
- [Repository layout](#repository-layout)
- [Tech stack](#tech-stack)
- [Getting started](#getting-started)
- [Running the mobile app on a phone](#running-the-mobile-app-on-a-phone)
- [Configuration](#configuration)
- [Project status](#project-status)

---

## Features

| Area | What it does |
|---|---|
| **Accounts** | Registration with email OTP, login with JWT access/refresh tokens, password reset, account lockout after repeated failed logins. Roles: landowner, manager, worker, admin. |
| **Land portfolio** | Parcels drawn on a map with area, soil type, pH, NPK, salinity (EC) and irrigation, plus crop history per parcel. |
| **Crop recommendation** | For a parcel: agro-ecological zone lookup, feasibility screen (soil, pH, salinity, water, sowing calendar, crop rotation), expected yield, profit per acre, and a ranked shortlist with the reasons behind every crop. |
| **Disease detection** | An on-device TFLite image model identifies the crop disease from a leaf photo; the result is saved to the user's scan history. |
| **Admin panel** | User management, and editing of the crop knowledge base, yield training data and market prices, with an audit log. Yield models are trained and activated from the panel. |

## Architecture

```mermaid
flowchart LR
    phone["Flutter app<br/>(landowner / manager / worker)"]
    web["React admin panel"]
    api["Node.js API (gateway)<br/>Express · port 5000"]
    agro["Agro service<br/>FastAPI · 8000 (internal)"]
    sat["Satellite service<br/>FastAPI · 8001 (loopback)"]
    assist["Assistant service<br/>FastAPI · 8002 (internal)"]
    llm["Language model<br/>OpenRouter or Ollama"]
    db[("cropsify_db")]
    dbagro[("cropsify_agro")]
    dbassist[("cropsify_assistant")]
    tflite["TFLite disease model<br/>(runs on the phone)"]

    phone -- "REST + JWT" --> api
    web -- "REST + JWT" --> api
    api -- "service token" --> agro
    api -- "service token" --> sat
    api -- "service token, SSE" --> assist
    assist --> llm
    api --> db
    agro --> dbagro
    assist --> dbassist
    phone -.-> tflite
```

- **Node.js API** ([backend/](backend/)) is the only entry point for clients: the API gateway. Each feature has its own `routes → validators → controller → service → repository` layers, with plain SQL through `pg`. It calls the three AI microservices over internal REST, each through a circuit breaker and with the request's `X-Request-ID`.
- **Agro service** ([cropsify-agro-service/](cropsify-agro-service/)) holds the crop knowledge base and runs the recommendation pipeline. See its [README](cropsify-agro-service/README.md).
- **Satellite service** ([ml/satellite-service/](ml/satellite-service/)) fetches Sentinel-2 imagery and finds stressed zones (NDVI/NDMI, DBSCAN). Stateless.
- **Assistant service** ([ml/assistant-service/](ml/assistant-service/)) is the AI assistant's NLP and RAG: the intent and language classifier, hybrid search over 42 farming guides, and the cited answer from the language model (OpenRouter by default, or a self-hosted Ollama), with the safety rules enforced in code. See its [README](ml/assistant-service/README.md).
- **A database per service** on one PostgreSQL server: `cropsify_db` (the API), `cropsify_agro` and `cropsify_assistant`, each reached only with its own role. Created by [postgres/init/10-service-databases.sh](postgres/init/10-service-databases.sh).
- **Disease detection** runs on the phone, so images never leave the device; the API only stores the result.

Details: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

### Recommendation pipeline

| Stage | What happens |
|---|---|
| 1. Feasibility screen | zone + parcel soil, pH, salinity, water and sowing calendar → scored shortlist with reasons |
| 2. Yield model | expected kg/acre from the active trained model, reduced by the FAO-33 water-stress response |
| 3. Economics | yield × market price per 40 kg − input cost per acre |
| 4. Ranking | `w × suitability + (1 − w) × profit / best profit` → top crops |

## Repository layout

```
.
├── backend/                  Node.js + Express REST API
│   ├── migrations/           SQL migrations, applied in order on start
│   └── src/modules/          one folder per feature
├── cropsify/                 Flutter mobile app
│   └── lib/
│       ├── data/             API client, models, repositories
│       ├── screens/          UI for landowner, manager and worker roles
│       └── state/            app-wide state (Provider)
├── cropsify-agro-service/    FastAPI microservice: crop recommendation
│   ├── alembic/              database migrations for its own database
│   ├── app/                  routers, services, table definitions
│   ├── artifacts/            the trained wheat yield model
│   ├── data/                 seed data
│   └── tests/
├── web/                      React admin panel (Vite + Tailwind)
├── ml/
│   ├── model/                disease detection model (TFLite) and its labels
│   ├── flutter/              Flutter integration code for the model
│   ├── satellite-service/    FastAPI satellite microservice (Sentinel-2, NDVI/NDMI, DBSCAN zones)
│   ├── assistant-service/    FastAPI AI assistant microservice: classifier, knowledge base, RAG + LLM
│   ├── knowledge/            builds the knowledge base and the treatment table from source documents
│   ├── datasets/             official district crop yields (CSV)
│   └── notebooks/            training notebooks (disease model, wheat and soybean yield)
├── postgres/init/            a database and role per service, run on first start
├── .github/workflows/        CI: one workflow per component, run when its folder changes
├── docs/                     architecture, API, data model, SRS coverage, setup guides
│   └── design/               Figma UI design file
├── tools/repo-index/         repository navigation index tooling
└── docker-compose.yml        PostgreSQL, API, the three AI services, admin panel (and optional Ollama)
```

Not in the repository, kept on the developer's machine: `.env` (secrets; copy `.env.example`),
`backups/` (database dumps), `documents/` (reports and drafts) and `ml/agentic Ai/` (the source PDFs the
knowledge base was built from - the built passages are in `ml/assistant-service/data/knowledge_base/`).

## Tech stack

| Part | Technologies |
|---|---|
| Mobile | Flutter 3.24, Dart 3.5, Provider, flutter_map, geolocator, flutter_secure_storage |
| API | Node.js 18+, Express 4, pg, JSON Web Tokens, bcrypt, Nodemailer, Helmet, express-rate-limit |
| Agro service | Python, FastAPI, SQLAlchemy Core, Alembic, pytest |
| Admin panel | React 18, Vite 5, Tailwind CSS, React Router, Axios, Recharts |
| Database | PostgreSQL 16 |
| ML | TensorFlow Lite (fp16), on-device inference |
| Infrastructure | Docker, Docker Compose |

## Getting started

### Prerequisites

- [Docker Desktop](https://www.docker.com/products/docker-desktop/)
- [Flutter SDK](https://docs.flutter.dev/get-started/install) 3.24 (for the mobile app)
- Android Studio or the Android SDK platform tools (`adb`), for running on a phone or emulator

### 1. Clone

```bash
git clone https://github.com/hamad-khan457/cropsify-final-one.git
cd cropsify-final-one
```

### 2. Create the environment file

Create a `.env` file in the repository root (it is gitignored). The defaults in `docker-compose.yml` work for local development; at minimum set the email settings so OTP emails can be sent:

```env
# Email (Gmail needs an App Password, not the account password)
SMTP_USER=you@gmail.com
SMTP_PASS=your-app-password

# Change these outside local development
JWT_ACCESS_SECRET=
JWT_REFRESH_SECRET=
DB_PASSWORD=
AGRO_DB_PASSWORD=
AGRO_RECOMMEND_TOKEN=
AGRO_ADMIN_TOKEN=
```

### 3. Start the stack

```bash
docker compose up -d --build
```

| Service | URL |
|---|---|
| API | http://localhost:5000/api/v1 (health check: http://localhost:5000/health) |
| Admin panel | http://localhost:3000 |
| PostgreSQL | `localhost:5432` (also published on `5433`) |
| Agro service, assistant service | internal only, reached through the API |
| Satellite service | `127.0.0.1:8001` (loopback, for host-run tests) |

On start the API applies its migrations and creates the admin account; the agro service runs its migrations and seeds the knowledge base; the assistant service runs its migrations and loads the farming guides.

On a database volume created before the services had their own databases, run once (it is idempotent and drops nothing): `docker compose exec -T postgres sh /docker-entrypoint-initdb.d/10-service-databases.sh`.

For a self-hosted language model instead of OpenRouter: `docker compose --profile llm up`, set `LLM_PROVIDER=ollama`, and pull the model once with `docker compose exec ollama ollama pull qwen2.5:7b`.

**Admin login (development default):** `admin@cropsify.com` / `Admin@1234`. Override with `ADMIN_EMAIL` and `ADMIN_PASSWORD` in `.env` for any shared or deployed environment.

### 4. Run the mobile app

```bash
cd cropsify
flutter pub get
flutter run
```

On an Android emulator this works as is. For a physical phone, see the next section.

## Running the mobile app on a phone

The app reaches the API at `10.0.2.2` by default, which only works from an Android emulator. On a real phone, pass the backend host at build time.

**Over USB (recommended):** forward the phone's port 5000 to your computer, then point the app at `127.0.0.1`.

```bash
adb reverse tcp:5000 tcp:5000
flutter run --dart-define=BACKEND_HOST=127.0.0.1
```

The forward is lost when the phone is unplugged or reconnects, so run `adb reverse` again before each session.

**Over Wi-Fi:** put the phone on the same network as your computer and use the computer's local IP address.

```bash
flutter run --dart-define=BACKEND_HOST=192.168.1.20
```

In VS Code, the launch configurations in [.vscode/launch.json](.vscode/launch.json) do this for you: pick **Cropsify - phone (USB)**, **Cropsify - phone (Wi-Fi)** or **Cropsify - emulator** in the Run and Debug panel.

## Configuration

| Variable | Used by | Purpose |
|---|---|---|
| `DB_NAME`, `DB_USER`, `DB_PASSWORD` | postgres, API | main database credentials |
| `AGRO_DB_PASSWORD` | postgres, agro service | password of the `agro_kb` role (database `cropsify_agro`) |
| `ASSISTANT_DB_PASSWORD` | postgres, assistant service | password of the `assistant_kb` role (database `cropsify_assistant`) |
| `JWT_ACCESS_SECRET`, `JWT_REFRESH_SECRET` | API | token signing keys |
| `JWT_ACCESS_EXPIRES_IN`, `JWT_REFRESH_EXPIRES_IN` | API | token lifetimes (default `15m` / `7d`) |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `EMAIL_FROM` | API | outgoing email for OTP and password reset |
| `OTP_EXPIRES_MINUTES`, `OTP_MAX_ATTEMPTS`, `MAX_FAILED_LOGIN_ATTEMPTS`, `ACCOUNT_LOCK_DURATION_MINUTES` | API | authentication limits |
| `AGRO_RECOMMEND_TOKEN`, `AGRO_ADMIN_TOKEN` | API, agro service | service-to-service tokens; must be different from each other |
| `ASSISTANT_SERVICE_TOKEN` | API, assistant service | service-to-service token |
| `LLM_PROVIDER`, `OPENROUTER_API_KEY`, `ASSISTANT_MODEL`, `OLLAMA_MODEL` | assistant service | the language model: `openrouter` (default), `ollama` or `fake` |
| `ADMIN_EMAIL`, `ADMIN_PASSWORD` | API | seeded admin account |
| `FRONTEND_URL` | API | base URL used in password-reset emails |
| `BACKEND_HOST` | mobile app (`--dart-define`) | API host for physical devices |


## Project status

Cropsify is under active development.

**Working end to end**
- Registration, OTP verification, login, password reset
- Parcels: create, edit, map boundaries, soil data
- Crop recommendations for landowners, and the admin tools behind them
- Admin panel: users, knowledge base, training data, market prices, crop pipeline

**In progress**
- Several mobile screens (managers, workers, tasks, expenses, messages) still show sample data and are not yet connected to the API.
- The disease detection model and its Flutter integration are in [ml/](ml/) but not yet wired into the app's scan screen.
- Yield observations and market prices are placeholder figures, to be replaced with verified data through the admin panel.
- Planned next: live market prices from AMIS Punjab and other sources, harvest-time price estimates and risk-aware ranking.

















I've made the GPU changes. The reranker now runs on your friend's GPU, with the settings we chose (0.8 cut-off, 10 candidates). On your laptop it stays on CPU and off, exactly as before.

I couldn't test on a real GPU, since this PC doesn't have one. On CPU, all 561 assistant-service tests pass (1 skipped), including new tests for the device and fp16 choices. Because neither Docker image has bge-reranker-v2-m3 in it yet, I ran the timing script end to end with a small stand-in model instead. The "1–3 s per search" figure is still an estimate until the timing script runs on her card.

**What changed:**
- **[kb_rerank.py](ml/assistant-service/app/services/kb_rerank.py):** a new setting, `KB_RERANK_DEVICE` (`cpu` by default, or `cuda` / `auto`).
  - If `cuda` is set but no GPU is visible, it falls back to CPU and logs a warning saying why it's slow.
  - On a GPU it uses half precision (fp16), about 1.2 GB of GPU memory, but only on GTX 16xx / RTX and newer cards. A GTX 10xx is slower in fp16, so those cards use full precision (about 2.3 GB, which still fits in 4 GB). `KB_RERANK_FP16` can force either.
  - A warm-up call runs at startup, so the first farmer's question isn't slow.
  - `/health` now shows which device the reranker is on.
- **[Dockerfile](ml/assistant-service/Dockerfile):** a `TORCH_INDEX` build option, so the image can get the GPU build of torch instead of the CPU-only one.
- **[docker-compose.gpu.yml](docker-compose.gpu.yml)** (new): used on top of the normal compose file on her PC. It:
  - builds the CUDA 12.6 torch (I checked that PyTorch's index has torch 2.14.1 for it)
  - puts the reranker model into the image
  - gives the container the GPU
  - switches the reranker on with 0.8 and 10

  These values are written into the file, so copying your `.env` across can't turn the reranker off. GPU access isn't in the main compose file, because Docker would refuse to start the service on your laptop.
- **[time_rerank.py](ml/assistant-service/scripts/time_rerank.py)** (new): one command shows the real seconds per search and for a full guide, plus GPU memory used. It needs no database and no API keys.
- **[docs/GPU-SETUP.md](docs/GPU-SETUP.md)** (new): step-by-step setup for her PC, the venv route without Docker, and fixes for common errors. `.env.example`, the README and the main compose defaults now say 0.8 / 10.

**On your friend's PC (Windows, Docker Desktop with WSL2):**
1. Run `nvidia-smi`. It must show "CUDA Version: 12.6" or higher; if not, update the NVIDIA driver.
2. Run `docker run --rm --gpus all nvidia/cuda:12.6.3-base-ubuntu24.04 nvidia-smi` to check that Docker can see the GPU.
3. Start everything. The first build downloads about 5 GB (torch plus the model):
   `docker compose -f docker-compose.yml -f docker-compose.gpu.yml up -d --build`
   Always use both `-f` files there; with only the first, the assistant runs without the reranker, on CPU.
4. Measure the real speed:
   `docker compose -f docker-compose.yml -f docker-compose.gpu.yml exec assistant-service python scripts/time_rerank.py`

Your assistant container stopped two hours ago with exit code 137, which usually means it ran out of memory. On her PC, if the same happens while the model loads, give WSL2 more memory (`memory=8GB` in `.wslconfig`); the guide covers this.

I haven't committed anything. `.env` is unchanged, and the uncommitted Roman Urdu reranker fix in `kb_search.py` is still there.