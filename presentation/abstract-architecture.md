# Cropsify — Abstract Architecture

This diagram shows only the top level: which parts reach a database, which do not, and how the containers
work together.

```mermaid
flowchart LR
    subgraph FRONT["Front end"]
        APP["📱 Flutter mobile app<br/>landowner · manager · worker"]
        WEB["🖥️ Web admin panel<br/>React (nginx)"]
    end

    subgraph DOCKER["Docker containers"]
        API["⚙️ Backend API<br/>Node.js / Express"]
        AGRO["🌾 Agro service<br/>crop recommendation"]
        SAT["🛰️ Satellite service<br/>stress detection"]
        AI["🤖 Assistant service<br/>AI chat"]
        DB[("🗄️ PostgreSQL + PostGIS")]
    end

    subgraph EXT["Outside services"]
        CLOUD["Weather · Payments · Push · Email<br/>Prices · Satellite imagery · Language model"]
    end

    APP -- "REST + JWT" --> API
    WEB -- "REST + JWT" --> API

    API -- "service token" --> AGRO
    API -- "service token" --> SAT
    API -- "service token" --> AI

    API ==> DB
    AGRO ==> DB
    AI ==> DB

    API -.-> CLOUD
    SAT -.-> CLOUD
    AI -.-> CLOUD
    CLOUD -. "push" .-> APP

    classDef db fill:#2e7d32,color:#fff,stroke:#1b5e20
    classDef nodb fill:#eceff1,stroke:#90a4ae
    class DB db
    class APP,WEB,SAT nodb
```

**Arrows:** solid = calls · thick = reads and writes the database · dotted = outside internet

## Who reaches the database

| Part | Database? | Its database |
|---|---|---|
| Backend API | ✅ Yes | `cropsify_db` (users, parcels, tasks, money, …) |
| Agro service | ✅ Yes | `cropsify_agro` (crop knowledge) |
| Assistant service | ✅ Yes | `cropsify_assistant` (farming guides) |
| Satellite service | ❌ No | stores nothing, only computes |
| Flutter app | ❌ No | talks only to the backend |
| Web admin panel | ❌ No | talks only to the backend |

## How they work together

1. **The front ends talk to the backend only.** Neither the app nor the web panel can reach a service or the
   database.
2. **The backend is the gateway.** It checks the login and the role, applies the business rules, and calls
   the right service.
3. **The services are private.** Only the backend can call them, using a service token.
4. **One database server, separate databases.** Each part that keeps data opens only its own database.
5. **Start order:** the database starts first, then the three services, then the backend once all of them
   report healthy, and the web panel last.
