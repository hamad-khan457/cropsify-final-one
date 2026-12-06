# Cropsify — Abstract Architecture Diagram

Cropsify is a farm management system for absentee landowners in Pakistan, their managers and their field workers.
This page shows the whole system at a high level: the parts we built, the libraries each part uses, and
the outside services the system calls.

---

## 1. The whole system at a glance

```mermaid
flowchart TB
    %% ───────── USERS ─────────
    subgraph USERS["👥 Users"]
        LO["Landowner"]
        MG["Manager"]
        WK["Field worker"]
        AD["Admin"]
    end

    %% ───────── CLIENTS ─────────
    subgraph CLIENTS["📱 Client apps"]
        APP["<b>Flutter mobile app</b><br/>one app for all 3 field roles<br/>Provider · http · flutter_map<br/>TFLite disease model (on phone)<br/>offline outbox"]
        WEB["<b>React admin panel</b><br/>React 18 · Vite · Tailwind<br/>axios · recharts · react-router"]
    end

    %% ───────── GATEWAY ─────────
    subgraph GATEWAY["🚪 Backend API (the only public entry point)"]
        API["<b>Node.js + Express 4</b><br/>JWT auth · role checks · rate limiting<br/>routes → validators → controller → service → repository<br/>15 background jobs · WebSocket realtime"]
    end

    %% ───────── MICROSERVICES ─────────
    subgraph PRIVATE["🔒 Private Python microservices (FastAPI)"]
        AGRO["<b>Agro service</b> :8000<br/>crop recommendation<br/>LightGBM yield model"]
        SAT["<b>Satellite service</b> :8001<br/>Sentinel-2 · NDVI / NDMI<br/>DBSCAN stress zones"]
        ASSIST["<b>AI assistant service</b> :8002<br/>classifier · hybrid search · RAG<br/>safety rules"]
    end

    %% ───────── DATA ─────────
    subgraph DATA["🗄️ Data"]
        DB[("<b>PostgreSQL 16 + PostGIS</b><br/>cropsify_db → API<br/>cropsify_agro → agro<br/>cropsify_assistant → assistant")]
        FILES[("File storage<br/>local uploads or S3")]
    end

    %% ───────── EXTERNAL ─────────
    subgraph EXT["🌐 External services"]
        FCM["Firebase Cloud Messaging<br/>(push notifications)"]
        SMTP["SMTP<br/>(email, OTP)"]
        PAY["Safepay<br/>(payments)"]
        METEO["Open-Meteo<br/>(weather)"]
        AMIS["AMIS.pk<br/>(market prices)"]
        IMG["Earth Search / Earth Engine<br/>(Sentinel-2 imagery)"]
        LLM["OpenRouter or Ollama<br/>(language model)"]
        MAP["ArcGIS World Imagery<br/>(map tiles)"]
        GEO["Photon / Komoot<br/>(place search)"]
    end

    LO & MG & WK --> APP
    AD --> WEB

    APP -- "REST + JWT" --> API
    WEB -- "REST + JWT" --> API
    APP -- "map tiles" --> MAP

    API -- "service token" --> AGRO
    API -- "service token" --> SAT
    API -- "service token, streamed answer" --> ASSIST

    API --> DB
    AGRO --> DB
    ASSIST --> DB
    API --> FILES

    API --> FCM
    API --> SMTP
    API --> PAY
    API --> METEO
    API --> AMIS
    API --> GEO
    SAT --> IMG
    ASSIST --> LLM

    FCM -. "push" .-> APP
```

**Rules the diagram shows:**

- Apps talk only to the **Backend API**. They never call a microservice or the database directly.
- Each microservice owns **its own database**. No service reads another service's data.
- The backend reaches every microservice through a **circuit breaker**, using a service token and a shared
  request ID.

---

## 2. Inside each part: libraries and internal pieces

### 2.1 Flutter mobile app (`cropsify/`)

```mermaid
flowchart LR
    SCREEN["Screens<br/>(landowner / manager / worker UI)"] --> STATE["AppState<br/><i>provider</i>"]
    STATE --> REPO["Repositories"]
    REPO --> APIS["ApiService<br/><i>http · http_parser</i><br/>adds JWT, refreshes token"]
    APIS --> BACK(["Backend API"])

    REPO --> OUTBOX["Offline outbox<br/>replays writes when back online"]
    OUTBOX --> APIS

    subgraph DEVICE["On-device features"]
        ML["Disease detection<br/><i>tflite_flutter · image · image_picker</i>"]
        GPS["GPS check-in / geofence<br/><i>geolocator</i>"]
        MAPW["Field maps<br/><i>flutter_map · latlong2</i>"]
        VOICE["Voice messages<br/><i>record · just_audio</i>"]
        TTS["Read aloud for workers<br/><i>flutter_tts</i>"]
        PUSH["Push notifications<br/><i>firebase_messaging<br/>flutter_local_notifications</i>"]
        SEC["Token storage<br/><i>flutter_secure_storage</i>"]
        L10N["English / Urdu<br/><i>flutter_localizations · intl</i>"]
    end

    SCREEN --> DEVICE
    APIS --> SEC
```

| Library | What it does in the app |
|---|---|
| `provider` | App state shared across screens |
| `http`, `http_parser` | All calls to the backend, including file uploads |
| `flutter_secure_storage` | Keeps the login token safe on the phone |
| `tflite_flutter`, `image`, `image_picker` | Takes a leaf photo and runs the disease model on the phone |
| `flutter_map`, `latlong2` | Draws parcels on a satellite map (ArcGIS tiles) |
| `geolocator` | Worker GPS check-in and parcel boundary walking |
| `record`, `just_audio`, `path_provider` | Records and plays voice messages |
| `flutter_tts` | Reads text aloud for workers who cannot read |
| `firebase_core`, `firebase_messaging`, `flutter_local_notifications` | Push notifications only (login uses our own JWT, not Firebase) |
| `flutter_localizations`, `intl` | English and Urdu text |
| `google_fonts`, `url_launcher`, `device_info_plus` | Fonts, opening email and the dialer, device details |

---

### 2.2 Backend API (`backend/`)

```mermaid
flowchart TB
    REQ(["HTTP request"]) --> MW

    subgraph MW["Middleware chain"]
        direction LR
        H["helmet<br/>cors"] --> RID["request ID"] --> RL["rate limit<br/><i>express-rate-limit</i>"] --> AUTH["JWT auth<br/><i>jsonwebtoken</i>"] --> ROLE["role check"] --> IDEM["idempotency"]
    end

    MW --> MOD

    subgraph MOD["Feature module (same 5 layers in every module)"]
        direction LR
        R["routes"] --> V["validators<br/><i>express-validator</i>"] --> C["controller"] --> S["service<br/>(business rules)"] --> RP["repository<br/>(raw SQL only)<br/><i>pg</i>"]
    end

    RP --> DB[("PostgreSQL + PostGIS")]
    S --> CLIENTS["Service clients<br/>agro · satellite · assistant<br/>+ circuit breaker"]
    S --> UTILS["Utils<br/>bcrypt hashing · OTP · PII encryption<br/>email <i>nodemailer</i> · PDF <i>pdfkit</i><br/>uploads <i>multer</i> · S3 <i>@aws-sdk/client-s3</i>"]
    S --> NOTIFY["Push <i>firebase-admin</i>"]
    MOD --> ENV["Response envelope<br/>{ success, message, data }"]

    JOBS["15 background jobs<br/>weather · satellite passes · task escalation<br/>plan tasks · digests · prices · billing renewals"] --> S
    WS["Realtime <i>ws</i><br/>(live messages)"] --> S
```

**Feature modules:** auth, users, parcels, managers, workers, tasks, wages, payouts, finance, plans,
recommendations, satellite, scan, risks, weather, prices, messages, notifications, announcements, billing,
support, attachments, reports, dashboard, assistant, agents, places, moderation, settings, admin.

| Library | Purpose |
|---|---|
| `express` | Web server and routing |
| `pg` | PostgreSQL driver (raw SQL in repositories) |
| `jsonwebtoken`, `bcrypt` | Our own login: tokens and password hashing |
| `express-validator` | Checks request input |
| `helmet`, `cors`, `express-rate-limit` | Security headers, allowed origins, abuse limits |
| `multer`, `@aws-sdk/client-s3` | File uploads, stored locally or on S3 |
| `nodemailer` | Emails (OTP, password reset) |
| `pdfkit` | PDF reports |
| `firebase-admin` | Sends push notifications through FCM |
| `ws` | WebSocket realtime channel |
| `morgan`, `dotenv`, `uuid` | Request logs, `.env` config, IDs |

---

### 2.3 Agro service: crop recommendation (`cropsify-agro-service/`)

```mermaid
flowchart LR
    IN(["Parcel data from the API<br/>soil · pH · salinity · water<br/>location · crop history"]) --> F1
    F1["1. Feasibility filter<br/>zone · season · soil · rotation"] --> F2
    F2["2. Expected yield<br/>wheat: <i>LightGBM</i><br/>others: official averages × FAO-33 water stress"] --> F3
    F3["3. Profit<br/>from market prices"] --> F4
    F4["4. Ranking"] --> OUT(["Ranked crops + reasons"])
    KB[("cropsify_agro<br/>crop knowledge base")] --> F1 & F2 & F3
```

Libraries: `fastapi`, `uvicorn`, `pydantic`, `sqlalchemy`, `psycopg`, `alembic`, `lightgbm`, `numpy`.

---

### 2.4 Satellite service: crop stress detection (`ml/satellite-service/`)

```mermaid
flowchart LR
    IN(["Field boundary"]) --> FETCH["Fetch Sentinel-2 scene<br/>Earth Search / <i>earthengine-api</i>"]
    FETCH --> IDX["Compute NDVI (greenness)<br/>and NDMI (moisture) per pixel"]
    IDX --> CL["DBSCAN clustering<br/>of stressed pixels"]
    CL --> OUT(["Stress zones"])
    OUT -. "back in the API" .-> RISK["Log a risk +<br/>create investigation task for manager"]
```

Libraries: `fastapi`, `uvicorn`, `pydantic`, `earthengine-api`. The service stores no data.

---

### 2.5 AI assistant service (`ml/assistant-service/`)

```mermaid
flowchart LR
    Q(["Farmer question<br/>(English or Urdu)"]) --> CLS["Intent + language classifier<br/><i>scikit-learn</i>"]
    CLS --> SEARCH["Hybrid search<br/>keyword + meaning<br/><i>sentence-transformers</i> embeddings<br/>(+ reranker on GPU)"]
    KB[("cropsify_assistant<br/>42 farming guides")] --> SEARCH
    SEARCH --> RAG["Build prompt with<br/>found passages (RAG)"]
    RAG --> LLM["Language model<br/>OpenRouter or Ollama<br/><i>httpx</i>, streamed"]
    LLM --> SAFE["Safety rules<br/>check the answer"]
    SAFE --> A(["Answer with citations"])
```

Libraries: `fastapi`, `uvicorn`, `pydantic`, `sqlalchemy`, `psycopg`, `alembic`, `numpy`,
`sentence-transformers` (with `torch`), `scikit-learn`, `httpx`.

---

### 2.6 React admin panel (`web/`)

```mermaid
flowchart LR
    PAGES["Pages<br/>users · knowledge base · prices<br/>support · audit log · insights"] --> CTX["Context<br/>(login state)"]
    PAGES --> CHART["Charts<br/><i>recharts</i>"]
    CTX --> AX["API layer<br/><i>axios</i>"]
    AX --> BACK(["Backend API"])
    PAGES --- RT["<i>react-router-dom</i> · <i>react-hot-toast</i> · <i>date-fns</i>"]
```

---

## 3. How one request travels (example: the landowner asks for crop recommendations)

```mermaid
sequenceDiagram
    autonumber
    actor L as Landowner
    participant A as Flutter app
    participant B as Backend API
    participant D as PostgreSQL
    participant G as Agro service
    participant F as FCM

    L->>A: Tap "Recommend crops"
    A->>B: POST /api/v1/... (JWT)
    B->>B: auth → role → validate
    B->>D: Read parcel (area measured by PostGIS)
    B->>G: Request built from DB data, not from the app
    G-->>B: Ranked crops + reasons
    B->>D: Save recommendation snapshot
    B-->>A: { success, message, data }
    L->>A: Accept a crop
    A->>B: Accept
    B->>D: Create seasonal plan → tasks for manager
    B->>F: Notify manager
    F-->>A: Push to manager's phone
```

---

## 4. Deployment (Docker Compose)

```mermaid
flowchart LR
    subgraph DOCKER["docker compose"]
        PG["postgres<br/>(PostGIS 16)"]
        BE["backend :5000<br/>migrate → seed admin → server"]
        AG["agro-service<br/>(no host port)"]
        SA["satellite-service<br/>(localhost only)"]
        AS["assistant-service<br/>(no host port, GPU optional)"]
        WB["web (nginx) :3000"]
        OL["ollama<br/>(optional profile)"]
    end
    BE --> PG
    AG --> PG
    AS --> PG
    BE --> AG & SA & AS
    AS -.-> OL
    WB --> BE
```

All settings come from a single `.env` file at the repository root.
