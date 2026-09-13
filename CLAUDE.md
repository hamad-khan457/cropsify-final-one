# Cropsify

Flutter app (`cropsify/`) with three roles: **landowner**, **manager**, **worker**.

Also in the repo (ported from the previous prototype, **not yet wired to the Flutter app**):
`backend/` Express 4 + PostgreSQL 16 API · `web/` Vite/React/Tailwind admin panel ·
`ml/` TFLite disease model + the on-device Dart inference service · `docker-compose.yml`.

- Dart 3.5.3 / Flutter 3.24.3 · state: `provider` (single `AppState` ChangeNotifier)
- Navigation is imperative `MaterialPageRoute` — there are **no named routes**
- Data is local sample data (`lib/data/sample_data.dart`); there is **no API layer yet**
- Entry: `lib/main.dart` → `SplashScreen` → `AppShell` → `landowner_shell` / `manager_shell` / `worker_shell`

## Repo graph — query before exploring

```
R="python tools/repo-index/repograph.py"
$R build                  # incremental refresh (run after edits)
$R where <Symbol>         # declaration site
$R uses <Symbol>          # files referencing it
$R shared <Symbol>        # declaration + all dependents (before editing shared code)
$R importers <file|Sym>   # who imports it
$R deps <file>            # what it imports
$R file <file>            # outline: symbols, imports, importers, edges
$R routes [Screen]        # navigation edges (file -> screen)
$R state [member]         # AppState consumers / users of one member
$R feature <term>         # files a feature change likely touches
$R api [pattern]          # outbound API calls (empty until the backend exists)
```

## Rules

- **Query the graph before broad exploration.** Search symbols/dependencies before opening many files.
- **The graph is navigation, not truth.** Always read the real source before editing.
- Read only what the task needs. Don't rescan unchanged files or the whole repo.
- Before touching shared code (`lib/widgets/common.dart`, `lib/widgets/marks.dart`, `lib/theme.dart`, `lib/state/app_state.dart`, `lib/models.dart`), run `$R shared <Symbol>` and read the real dependents.
- If graph output looks incomplete, ambiguous or stale: run `$R build`, then read more source.
- Prefer targeted edits and targeted verification: `cd cropsify && flutter analyze` (plus `flutter test test/<file>` when tests cover the change). Full build only when scope warrants.
- Keep responses concise unless asked for detail.
- Never index or print secrets. `.env*`, keystores and credential files are excluded from the index — keep it that way.

## Static analysis blind spots — inspect manually

- Callbacks that navigate indirectly (a screen passed through a `VoidCallback` field, e.g. `_MorningBriefing(onReview: ...)`) — the edge is recorded at the call site, not the widget that fires it.
- Conditional/role-dependent widget trees (`switch (role)` in `AppState`, the three role shells).
- `showDialog` / `showModalBottomSheet` bodies and any builder-constructed widget.
- Constructions are inferred from Dart's UpperCamelCase convention (unresolved AST), so a capitalised *function* call can appear as a construction.

## Backend / web / ml

- `backend/` — Express 4, PostgreSQL 16, JWT access+refresh, bcrypt, nodemailer OTP.
  Layered modules under `src/modules/<name>/`: routes → controller → service → repository → validators.
  Every response uses the envelope `{ success, message, data }` (`src/utils/response.utils.js`).
  Mounted: `/api/v1/{auth,users,admin,parcels,scan}` — **no** tasks, expenses, workers,
  attendance, messages, notifications feed, weather, crop plans or NDVI endpoints yet.
- `ml/model/` — `cropsify_disease_b3_fp16.tflite` (300px input, EfficientNet-B3 fp16) + `label.json`.
  Inference runs **on the phone**; the backend's `scan` module only records the result. There is no ML service or container.
- `ml/flutter/` — the reference `disease_detection_service.dart` / `scan_result_model.dart` to port into `cropsify/lib/`.
- Run the stack: copy `.env.example` → `.env`, fill `SMTP_USER`/`SMTP_PASS`, then `docker compose up`.
  Services: postgres (5432), backend (5000), web (3000).

Secrets live only in `.env` (gitignored). Never commit them or print their values.

Indexing: `tools/repo-index/components.json` carries `backend`/`web`/`ml` under `_planned`.
`run_extractor` only handles Dart — moving an entry into `components` before its extractor is
wired makes `$R build` fail. For cross-component work check **both** sides rather than assuming;
`$R api` traces endpoint callers once the Flutter app has an API layer.
