# repo-index

A small local code-navigation index. Finds the *right* files fast; you still read
real source before editing.

## Layout

| Path | What it is |
| --- | --- |
| `repograph.py` | SQLite store, incremental build, query CLI. Python stdlib only. |
| `components.json` | Which components exist, their roots, globs, import resolution. |
| `dart_extractor/` | Dart facts extractor built on `package:analyzer` (official Dart static analysis). |
| `../../.repograph/index.db` | Generated index. Gitignored. |

## Use

```bash
python tools/repo-index/repograph.py build          # incremental
python tools/repo-index/repograph.py build --full   # rebuild everything
python tools/repo-index/repograph.py stats
python tools/repo-index/repograph.py --help
```

Incremental builds re-extract a file only when its SHA-1 changes; a no-op build
takes well under a second. Deleted files are purged and imports are re-linked.

## How it works

`repograph.py` walks a component's `include` globs, then hands changed files to
the language extractor, which returns language-neutral facts:

- `symbols` — declarations (`name`, `kind`, `line`, `end_line`, `super`, `parent`)
- `imports` — import/export/part URIs, resolved to files where internal
- `refs` — identifier references (type, construct, call)
- `edges` — `navigates_to`, `consumes_state`, `provides_state`, `uses_state_member`, `calls_api`

Those land in SQLite tables of the same names. Queries are plain SQL over them.

## Adding a component

1. Add an entry under `components` in `components.json` (there are `_planned`
   stubs for `web-admin`, `backend` and `ml`).
2. Add an extractor for the language that emits the facts JSON above, and wire it
   into `run_extractor()` in `repograph.py`.

The schema, CLI and queries do not change — only the extractor is per-language.

## Dart extractor notes

Uses the **parsed (unresolved) AST**: fast and incremental, at the cost of exact
symbol resolution. Because an unresolved `Foo()` is indistinguishable from a
function call, constructions are detected via Dart's UpperCamelCase convention
(see `constructedTypeOf`). This is why the index is a navigation layer only.

## Secrets

`SECRET_PATTERNS` in `repograph.py` excludes `.env*`, keystores, `*secret*`,
`*credential*`, service-account and key files from the walk. The index stores
symbol names, kinds, line numbers and import URIs — never file contents or string
literals. The one captured literal (an API call's first argument, for future
backend work) is stripped of query strings and long tokens by `sanitize()`.
