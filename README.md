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
    api["Node.js API<br/>Express · port 5000"]
    agro["Agro service<br/>FastAPI · port 8000 (internal)"]
    db[("PostgreSQL<br/>cropsify_db")]
    tflite["TFLite disease model<br/>(runs on the phone)"]

    phone -- "REST + JWT" --> api
    web -- "REST + JWT" --> api
    api -- "service token" --> agro
    api -- "schema: public" --> db
    agro -- "schema: agro_kb" --> db
    phone -.-> tflite
```

- **Node.js API** ([backend/](backend/)) is the only entry point for clients. It is a modular monolith: each feature (`auth`, `users`, `admin`, `parcels`, `scan`, `recommendations`, `agro-admin`) has its own `routes → validators → controller → service → repository` layers, with plain SQL through `pg`.
- **Agro service** ([cropsify-agro-service/](cropsify-agro-service/)) is a separate FastAPI microservice that holds the crop knowledge base and runs the recommendation pipeline. It is not exposed publicly: the Node API checks the user's role and forwards the call with a shared service token. See its own [README](cropsify-agro-service/README.md) for the pipeline in detail.
- **PostgreSQL** is a single database. The Node API uses the `public` schema; the agro service owns the `agro_kb` schema through its own `agro_kb` database role, created by [postgres/init/10-agro-kb.sql](postgres/init/10-agro-kb.sql) the first time the database volume is created.
- **Disease detection** runs on the phone, so images never leave the device; the API only stores the result.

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
├── cropsify-agro-service/    FastAPI microservice: crop recommendation, the assistant's knowledge base
│   │                         (hybrid search) and its intent/language classifier
│   ├── alembic/              database migrations for the agro_kb schema
│   ├── app/                  routers, services, table definitions
│   ├── artifacts/            trained models (wheat yield, intent classifier) and evaluation results
│   ├── data/                 seed data, the built knowledge base, labelled NLP and evaluation sets
│   └── tests/
├── web/                      React admin panel (Vite + Tailwind)
├── ml/
│   ├── model/                disease detection model (TFLite) and its labels
│   ├── flutter/              Flutter integration code for the model
│   ├── satellite-service/    FastAPI satellite microservice (Sentinel-2, NDVI/NDMI, DBSCAN zones)
│   ├── knowledge/            builds the knowledge base and the treatment table from source documents
│   ├── wheat-model/          wheat yield model files (LightGBM) and weather history
│   ├── datasets/             official district crop yields (CSV)
│   └── notebooks/            training notebooks (disease model, wheat and soybean yield)
├── postgres/init/            database role and schema setup, run on first start
├── docs/                     architecture, API, data model, SRS coverage, setup guides
│   └── design/               Figma UI design file
├── tools/repo-index/         repository navigation index tooling
└── docker-compose.yml        PostgreSQL, API, agro and satellite services, and admin panel
```

Not in the repository, kept on the developer's machine: `.env` (secrets; copy `.env.example`),
`backups/` (database dumps), `documents/` (reports and drafts) and `ml/agentic Ai/` (the source PDFs the
knowledge base was built from - the built passages are in `cropsify-agro-service/data/knowledge_base/`).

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
| Agro service | internal only, reached through the API |

On start the API applies its migrations and creates the admin account; the agro service runs its migrations and seeds the knowledge base.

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
| `AGRO_DB_PASSWORD` | postgres, agro service | password of the `agro_kb` database role |
| `JWT_ACCESS_SECRET`, `JWT_REFRESH_SECRET` | API | token signing keys |
| `JWT_ACCESS_EXPIRES_IN`, `JWT_REFRESH_EXPIRES_IN` | API | token lifetimes (default `15m` / `7d`) |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `EMAIL_FROM` | API | outgoing email for OTP and password reset |
| `OTP_EXPIRES_MINUTES`, `OTP_MAX_ATTEMPTS`, `MAX_FAILED_LOGIN_ATTEMPTS`, `ACCOUNT_LOCK_DURATION_MINUTES` | API | authentication limits |
| `AGRO_RECOMMEND_TOKEN`, `AGRO_ADMIN_TOKEN` | API, agro service | service-to-service tokens; must be different from each other |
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
