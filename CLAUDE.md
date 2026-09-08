# Cropsify

Flutter app (`cropsify/`) with three roles: **landowner**, **manager**, **worker**.
Planned but **not present yet**: React web-admin, Node.js backend, ML service, Docker.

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

## When the other components land

Add them to `tools/repo-index/components.json` (a `_planned` stub is already there) and wire an extractor for the language. For cross-component work — a React admin feature calling a new Node endpoint, or the backend calling the ML service — check **both** sides via the graph rather than assuming; use `$R api` to trace endpoint callers.
