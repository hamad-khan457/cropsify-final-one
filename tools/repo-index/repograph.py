#!/usr/bin/env python3
"""repograph -- a small local code-navigation index for this repo.

Purpose: let an agent find the *right* files fast, then read real source.
It is a navigation layer, never a source of truth.

Storage: SQLite at .repograph/index.db (gitignored). Stdlib only, no network.

Per-language extractors emit a common facts JSON, so adding the planned
web-admin (React), backend (Node.js) and ml components later is a config +
extractor change only -- the schema, CLI and queries stay the same.
Components are declared in tools/repo-index/components.json.

Build is incremental: a file is re-extracted only when its size/mtime/hash
changed. Run `python tools/repo-index/repograph.py build` after edits.

The index stores symbol names, kinds, line numbers and import URIs. It never
stores file contents or string literals, and paths matching SECRET_PATTERNS are
skipped entirely, so secrets cannot enter the index.
"""

from __future__ import annotations

import argparse
import fnmatch
import hashlib
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
DB_DIR = os.path.join(REPO_ROOT, ".repograph")
DB_PATH = os.path.join(DB_DIR, "index.db")
CONFIG_PATH = os.path.join(HERE, "components.json")

# Files that may hold credentials. Never indexed, never read, never reported.
SECRET_PATTERNS = [
    ".env", ".env.*", "*.env", "*secret*", "*secrets*", "*credential*",
    "*.pem", "*.key", "*.p12", "*.pfx", "*.jks", "*.keystore",
    "google-services.json", "GoogleService-Info.plist", "firebase_options.dart",
    "*serviceAccount*", "*.credentials.json", "id_rsa*", "*.env.local",
]

# Directories never worth walking.
SKIP_DIRS = {
    ".git", ".dart_tool", "build", "node_modules", ".idea", ".vscode",
    "__pycache__", ".venv", "venv", "dist", ".next", "coverage", ".repograph",
    "ios", "android", "web", "windows", "macos", "linux", ".pub-cache",
}

SCHEMA = """
CREATE TABLE IF NOT EXISTS components (
  id INTEGER PRIMARY KEY, name TEXT UNIQUE, root TEXT, language TEXT);
CREATE TABLE IF NOT EXISTS files (
  id INTEGER PRIMARY KEY, component_id INTEGER, path TEXT UNIQUE,
  size INTEGER, mtime REAL, hash TEXT, parse_errors INTEGER DEFAULT 0);
CREATE TABLE IF NOT EXISTS symbols (
  id INTEGER PRIMARY KEY, file_id INTEGER, name TEXT, kind TEXT,
  line INTEGER, end_line INTEGER, super TEXT, parent TEXT, exported INTEGER);
CREATE TABLE IF NOT EXISTS imports (
  id INTEGER PRIMARY KEY, file_id INTEGER, uri TEXT, kind TEXT, line INTEGER,
  target_file_id INTEGER, external INTEGER);
CREATE TABLE IF NOT EXISTS refs (
  id INTEGER PRIMARY KEY, file_id INTEGER, name TEXT, kind TEXT, line INTEGER);
CREATE TABLE IF NOT EXISTS edges (
  id INTEGER PRIMARY KEY, file_id INTEGER, kind TEXT, target TEXT,
  line INTEGER, detail TEXT);
CREATE INDEX IF NOT EXISTS ix_sym_name ON symbols(name);
CREATE INDEX IF NOT EXISTS ix_sym_file ON symbols(file_id);
CREATE INDEX IF NOT EXISTS ix_ref_name ON refs(name);
CREATE INDEX IF NOT EXISTS ix_ref_file ON refs(file_id);
CREATE INDEX IF NOT EXISTS ix_imp_file ON imports(file_id);
CREATE INDEX IF NOT EXISTS ix_imp_target ON imports(target_file_id);
CREATE INDEX IF NOT EXISTS ix_edge_kind ON edges(kind);
CREATE INDEX IF NOT EXISTS ix_edge_target ON edges(target);
"""


# ---------------------------------------------------------------- helpers

def is_secret_path(rel: str) -> bool:
    base = os.path.basename(rel)
    return any(fnmatch.fnmatch(base, p) or fnmatch.fnmatch(rel, p)
               for p in SECRET_PATTERNS)


def load_config() -> dict:
    with open(CONFIG_PATH, "r", encoding="utf-8") as fh:
        return json.load(fh)


def connect() -> sqlite3.Connection:
    os.makedirs(DB_DIR, exist_ok=True)
    con = sqlite3.connect(DB_PATH)
    con.row_factory = sqlite3.Row
    con.executescript(SCHEMA)
    return con


def walk_component(root_abs: str, patterns: list[str]) -> list[str]:
    """Relative paths under root_abs matching patterns, minus skips/secrets."""
    found = []
    for dirpath, dirnames, filenames in os.walk(root_abs):
        dirnames[:] = [d for d in dirnames
                       if d not in SKIP_DIRS and not d.startswith(".")]
        for fn in filenames:
            rel = os.path.relpath(os.path.join(dirpath, fn), root_abs)
            rel = rel.replace(os.sep, "/")
            if is_secret_path(rel):
                continue
            if any(fnmatch.fnmatch(rel, p) for p in patterns):
                found.append(rel)
    return sorted(found)


def file_stamp(abs_path: str) -> tuple[int, float, str]:
    st = os.stat(abs_path)
    with open(abs_path, "rb") as fh:
        digest = hashlib.sha1(fh.read()).hexdigest()
    return st.st_size, st.st_mtime, digest


def sanitize(text: str | None) -> str | None:
    """Strip anything token-like from a captured API target, defensively."""
    if not text:
        return text
    text = text.split("?")[0]
    return re.sub(r"[A-Za-z0-9_\-]{24,}", "<redacted>", text)[:200]


# ---------------------------------------------------------------- build

def run_extractor(comp: dict, root_abs: str, rel_paths: list[str]) -> dict:
    """Invoke the language extractor and return its facts JSON."""
    lang = comp["language"]
    if lang != "dart":
        raise SystemExit(f"no extractor wired for language '{lang}' yet")
    ext_dir = os.path.join(HERE, "dart_extractor")
    tmp = tempfile.NamedTemporaryFile(suffix=".json", delete=False)
    tmp.close()
    # Batch to stay under the OS command-line length limit.
    merged = {"files": [], "errors": []}
    dart = shutil.which("dart") or "dart"
    for i in range(0, len(rel_paths), 60):
        batch = rel_paths[i:i + 60]
        cmd = [dart, "run", "bin/extract.dart", "--root", root_abs,
               "--out", tmp.name] + batch
        proc = subprocess.run(cmd, cwd=ext_dir, capture_output=True, text=True)
        if proc.returncode != 0:
            raise SystemExit(f"extractor failed:\n{proc.stderr[-2000:]}")
        with open(tmp.name, "r", encoding="utf-8") as fh:
            part = json.load(fh)
        merged["files"].extend(part["files"])
        merged["errors"].extend(part["errors"])
    os.unlink(tmp.name)
    return merged


def resolve_import(uri: str, from_rel: str, comp: dict) -> str | None:
    """Map an import URI to a component-relative path, or None if external."""
    pkg = comp.get("package_prefix")
    src = comp.get("source_dir", "lib")
    if pkg and uri.startswith(pkg):
        return f"{src}/{uri[len(pkg):]}"
    if uri.startswith(("package:", "dart:")):
        return None
    # Relative to the importing file's directory.
    base = os.path.dirname(from_rel)
    return os.path.normpath(os.path.join(base, uri)).replace(os.sep, "/")


def build(args) -> None:
    cfg = load_config()
    con = connect()
    names = [args.component] if args.component else list(cfg["components"])
    total_changed = 0

    for name in names:
        comp = cfg["components"].get(name)
        if comp is None:
            raise SystemExit(f"unknown component '{name}'")
        root_abs = os.path.join(REPO_ROOT, comp["root"])
        if not os.path.isdir(root_abs):
            print(f"{name}: root '{comp['root']}' not present yet -- skipped")
            continue

        con.execute(
            "INSERT OR IGNORE INTO components(name, root, language) VALUES (?,?,?)",
            (name, comp["root"], comp["language"]))
        comp_id = con.execute(
            "SELECT id FROM components WHERE name=?", (name,)).fetchone()["id"]

        on_disk = walk_component(root_abs, comp["include"])
        known = {r["path"]: r for r in con.execute(
            "SELECT * FROM files WHERE component_id=?", (comp_id,))}

        # Drop files that disappeared.
        gone = set(known) - set(on_disk)
        for path in gone:
            purge_file(con, known[path]["id"])
            con.execute("DELETE FROM files WHERE id=?", (known[path]["id"],))

        changed, stamps = [], {}
        for rel in on_disk:
            size, mtime, digest = file_stamp(os.path.join(root_abs, rel))
            stamps[rel] = (size, mtime, digest)
            prev = known.get(rel)
            if args.full or prev is None or prev["hash"] != digest:
                changed.append(rel)

        if not changed:
            print(f"{name}: up to date ({len(on_disk)} files, 0 changed)")
            continue

        facts = run_extractor(comp, root_abs, changed)
        for rec in facts["files"]:
            rel = rec["path"]
            size, mtime, digest = stamps[rel]
            prev = known.get(rel)
            if prev:
                purge_file(con, prev["id"])
                con.execute(
                    "UPDATE files SET size=?, mtime=?, hash=?, parse_errors=? WHERE id=?",
                    (size, mtime, digest, rec["parse_errors"], prev["id"]))
                file_id = prev["id"]
            else:
                cur = con.execute(
                    "INSERT INTO files(component_id,path,size,mtime,hash,parse_errors)"
                    " VALUES (?,?,?,?,?,?)",
                    (comp_id, rel, size, mtime, digest, rec["parse_errors"]))
                file_id = cur.lastrowid
            insert_facts(con, file_id, rec)

        # Re-link imports for the whole component (cheap, keeps edges correct
        # when a target file is added or removed).
        relink_imports(con, comp_id, comp)
        for err in facts["errors"]:
            print(f"  ! {err['path']}: {err['error'][:120]}")
        print(f"{name}: {len(on_disk)} files, {len(changed)} re-indexed"
              + (f", {len(gone)} removed" if gone else ""))
        total_changed += len(changed)

    con.commit()
    con.execute("VACUUM")
    con.close()
    if total_changed:
        print(f"index: {DB_PATH}")


def purge_file(con, file_id: int) -> None:
    for tbl in ("symbols", "imports", "refs", "edges"):
        con.execute(f"DELETE FROM {tbl} WHERE file_id=?", (file_id,))


def insert_facts(con, file_id: int, rec: dict) -> None:
    con.executemany(
        "INSERT INTO symbols(file_id,name,kind,line,end_line,super,parent,exported)"
        " VALUES (?,?,?,?,?,?,?,?)",
        [(file_id, s["name"], s["kind"], s["line"], s["end_line"],
          s["super"], s["parent"], 1 if s["exported"] else 0)
         for s in rec["symbols"]])
    con.executemany(
        "INSERT INTO imports(file_id,uri,kind,line,external) VALUES (?,?,?,?,0)",
        [(file_id, i["uri"], i["kind"], i["line"]) for i in rec["imports"]])
    con.executemany(
        "INSERT INTO refs(file_id,name,kind,line) VALUES (?,?,?,?)",
        [(file_id, r["name"], r["kind"], r["line"]) for r in rec["refs"]])
    con.executemany(
        "INSERT INTO edges(file_id,kind,target,line,detail) VALUES (?,?,?,?,?)",
        [(file_id, e["kind"],
          sanitize(e["target"]) if e["kind"] == "calls_api" else e["target"],
          e["line"], e["detail"]) for e in rec["edges"]])


def relink_imports(con, comp_id: int, comp: dict) -> None:
    paths = {r["path"]: r["id"] for r in con.execute(
        "SELECT id, path FROM files WHERE component_id=?", (comp_id,))}
    rows = con.execute(
        "SELECT i.id, i.uri, f.path FROM imports i JOIN files f ON f.id=i.file_id"
        " WHERE f.component_id=?", (comp_id,)).fetchall()
    for row in rows:
        target = resolve_import(row["uri"], row["path"], comp)
        tid = paths.get(target) if target else None
        con.execute("UPDATE imports SET target_file_id=?, external=? WHERE id=?",
                    (tid, 0 if tid else 1, row["id"]))


# ---------------------------------------------------------------- queries

def q(con, sql: str, params=()) -> list[sqlite3.Row]:
    return con.execute(sql, params).fetchall()


def emit(lines: list[str], limit: int) -> None:
    if not lines:
        print("(no matches)")
        return
    for line in lines[:limit]:
        print(line)
    if len(lines) > limit:
        print(f"... {len(lines) - limit} more (use --limit)")


def cmd_where(con, args):
    """Declaration sites of a symbol."""
    rows = q(con, """
        SELECT f.path, s.line, s.kind, s.name, s.parent, s.super
        FROM symbols s JOIN files f ON f.id=s.file_id
        WHERE s.name LIKE ? ORDER BY s.parent IS NOT NULL, f.path, s.line
    """, (args.name,))
    emit([f"{r['path']}:{r['line']}  {r['kind']:<17} {r['name']}"
          + (f"  (in {r['parent']})" if r["parent"] else "")
          + (f"  extends {r['super']}" if r["super"] else "")
          for r in rows], args.limit)


def cmd_uses(con, args):
    """Files referencing a symbol, excluding its own declaration file."""
    rows = q(con, """
        SELECT f.path, r.line, r.kind FROM refs r JOIN files f ON f.id=r.file_id
        WHERE r.name = ? ORDER BY f.path, r.line
    """, (args.name,))
    decl = {r["path"] for r in q(con, """
        SELECT f.path FROM symbols s JOIN files f ON f.id=s.file_id
        WHERE s.name=? AND s.parent IS NULL""", (args.name,))}
    out, seen = [], {}
    for r in rows:
        if r["path"] in decl and not args.all:
            continue
        seen.setdefault(r["path"], []).append(f"{r['line']}")
    for path, lines in seen.items():
        out.append(f"{path}  ({len(lines)}x) lines {','.join(lines[:8])}")
    emit(out, args.limit)


def cmd_importers(con, args):
    """Files that import the file declaring a symbol (or a given path)."""
    target = args.target
    paths = [r["path"] for r in q(
        con, "SELECT path FROM files WHERE path LIKE ?", (f"%{target}%",))]
    if not paths:
        paths = [r["path"] for r in q(con, """
            SELECT DISTINCT f.path FROM symbols s JOIN files f ON f.id=s.file_id
            WHERE s.name=? AND s.parent IS NULL""", (target,))]
    if not paths:
        print("(no such file or symbol)")
        return
    out = []
    for path in paths:
        rows = q(con, """
            SELECT src.path AS src, i.line, i.kind FROM imports i
            JOIN files src ON src.id=i.file_id
            JOIN files dst ON dst.id=i.target_file_id
            WHERE dst.path = ? ORDER BY src.path""", (path,))
        out.append(f"# importers of {path}  ({len(rows)})")
        out += [f"  {r['src']}:{r['line']}" for r in rows]
    emit(out, args.limit)


def cmd_deps(con, args):
    """Internal + external imports of a file."""
    rows = q(con, """
        SELECT i.uri, i.line, i.external, dst.path AS dst FROM imports i
        JOIN files f ON f.id=i.file_id
        LEFT JOIN files dst ON dst.id=i.target_file_id
        WHERE f.path LIKE ? ORDER BY i.external, i.line""", (f"%{args.path}%",))
    emit([f"{'ext ' if r['external'] else 'int '}{r['dst'] or r['uri']}"
          for r in rows], args.limit)


def cmd_routes(con, args):
    """Navigation edges: which file opens which screen."""
    if args.name:
        rows = q(con, """
            SELECT f.path, e.line, e.target, e.detail FROM edges e
            JOIN files f ON f.id=e.file_id
            WHERE e.kind='navigates_to' AND e.target LIKE ?
            ORDER BY f.path, e.line""", (f"%{args.name}%",))
    else:
        rows = q(con, """
            SELECT f.path, e.line, e.target, e.detail FROM edges e
            JOIN files f ON f.id=e.file_id
            WHERE e.kind='navigates_to' ORDER BY f.path, e.line""")
    emit([f"{r['path']}:{r['line']}  -> {r['target']}  [{r['detail']}]"
          for r in rows], args.limit)


def cmd_state(con, args):
    """Provider/state consumers, or consumers of one state member."""
    if args.member:
        rows = q(con, """
            SELECT f.path, e.line, e.target, e.detail FROM edges e
            JOIN files f ON f.id=e.file_id
            WHERE e.kind='uses_state_member' AND e.target LIKE ?
            ORDER BY f.path, e.line""", (f"%{args.member}%",))
        emit([f"{r['path']}:{r['line']}  {r['target']}  ({r['detail']})"
              for r in rows], args.limit)
        return
    rows = q(con, """
        SELECT f.path, e.target, COUNT(*) AS n FROM edges e
        JOIN files f ON f.id=e.file_id
        WHERE e.kind IN ('consumes_state','provides_state')
        GROUP BY f.path, e.target ORDER BY f.path""")
    emit([f"{r['path']}  {r['target']}  ({r['n']}x)" for r in rows], args.limit)


def cmd_api(con, args):
    """Outbound API calls (populated once a backend exists)."""
    rows = q(con, """
        SELECT f.path, e.line, e.target, e.detail FROM edges e
        JOIN files f ON f.id=e.file_id
        WHERE e.kind='calls_api' AND e.target LIKE ?
        ORDER BY f.path, e.line""", (f"%{args.pattern or ''}%",))
    emit([f"{r['path']}:{r['line']}  {r['target']}  [{r['detail']}]"
          for r in rows], args.limit)


def cmd_shared(con, args):
    """Everything that would be affected by changing a shared symbol."""
    decl = q(con, """
        SELECT f.path, s.line, s.kind FROM symbols s JOIN files f ON f.id=s.file_id
        WHERE s.name=? AND s.parent IS NULL""", (args.name,))
    if not decl:
        print(f"(no declaration for {args.name})")
        return
    print(f"# {args.name} declared at "
          + ", ".join(f"{r['path']}:{r['line']} ({r['kind']})" for r in decl))
    declared_in = {r["path"] for r in decl}
    rows = q(con, """
        SELECT f.path, COUNT(*) AS n, MIN(r.line) AS first_line
        FROM refs r JOIN files f ON f.id=r.file_id
        WHERE r.name=? GROUP BY f.path ORDER BY n DESC""", (args.name,))
    out = [f"  {r['path']}:{r['first_line']}  ({r['n']}x)"
           for r in rows if r["path"] not in declared_in]
    print(f"# dependents ({len(out)}) -- read each before editing")
    emit(out, args.limit)


def cmd_feature(con, args):
    """Files likely touched by a feature, ranked by symbol/path/ref evidence."""
    term = args.term.lower()
    score: dict[str, int] = {}
    why: dict[str, set] = {}

    def bump(path, points, reason):
        score[path] = score.get(path, 0) + points
        why.setdefault(path, set()).add(reason)

    for r in q(con, "SELECT path FROM files WHERE lower(path) LIKE ?",
               (f"%{term}%",)):
        bump(r["path"], 5, "path")
    for r in q(con, """
        SELECT f.path, s.name FROM symbols s JOIN files f ON f.id=s.file_id
        WHERE lower(s.name) LIKE ? AND s.parent IS NULL""", (f"%{term}%",)):
        bump(r["path"], 4, f"declares {r['name']}")
    for r in q(con, """
        SELECT f.path, s.name FROM symbols s JOIN files f ON f.id=s.file_id
        WHERE lower(s.name) LIKE ? AND s.parent IS NOT NULL""", (f"%{term}%",)):
        bump(r["path"], 2, f"member {r['name']}")
    for r in q(con, """
        SELECT f.path, COUNT(*) AS n FROM refs r JOIN files f ON f.id=r.file_id
        WHERE lower(r.name) LIKE ? GROUP BY f.path""", (f"%{term}%",)):
        bump(r["path"], 1, "references")
    for r in q(con, """
        SELECT f.path, e.target FROM edges e JOIN files f ON f.id=e.file_id
        WHERE lower(e.target) LIKE ?""", (f"%{term}%",)):
        bump(r["path"], 2, f"edge -> {r['target']}")

    ranked = sorted(score.items(), key=lambda kv: -kv[1])
    emit([f"{p:<52} {s:>3}  {', '.join(sorted(why[p])[:3])}"
          for p, s in ranked], args.limit)


def cmd_file(con, args):
    """One file's outline: symbols, imports, importers, edges."""
    row = q(con, "SELECT * FROM files WHERE path LIKE ?", (f"%{args.path}%",))
    if not row:
        print("(no such file)")
        return
    f = row[0]
    print(f"# {f['path']}  ({f['size']} bytes, parse_errors={f['parse_errors']})")
    print("## top-level symbols")
    for s in q(con, """SELECT name,kind,line,end_line,super FROM symbols
                       WHERE file_id=? AND parent IS NULL ORDER BY line""",
               (f["id"],)):
        sup = f" extends {s['super']}" if s["super"] else ""
        print(f"  {s['line']}-{s['end_line']}  {s['kind']:<17} {s['name']}{sup}")
    print("## imports (internal)")
    for i in q(con, """SELECT dst.path AS p, i.line FROM imports i
                       JOIN files dst ON dst.id=i.target_file_id
                       WHERE i.file_id=? ORDER BY i.line""", (f["id"],)):
        print(f"  {i['p']}")
    imp = q(con, """SELECT src.path AS p FROM imports i
                    JOIN files src ON src.id=i.file_id
                    WHERE i.target_file_id=? ORDER BY src.path""", (f["id"],))
    print(f"## imported by ({len(imp)})")
    for i in imp[:args.limit]:
        print(f"  {i['p']}")
    ed = q(con, """SELECT kind,target,line FROM edges WHERE file_id=?
                   ORDER BY kind, line""", (f["id"],))
    if ed:
        print("## edges")
        for e in ed[:args.limit]:
            print(f"  {e['line']}  {e['kind']} -> {e['target']}")


def cmd_stats(con, args):
    for c in q(con, "SELECT * FROM components"):
        n = q(con, "SELECT COUNT(*) AS n FROM files WHERE component_id=?",
              (c["id"],))[0]["n"]
        print(f"{c['name']:<10} {c['language']:<6} root={c['root']:<12} files={n}")
    for tbl in ("symbols", "imports", "refs", "edges"):
        print(f"{tbl:<10} {q(con, f'SELECT COUNT(*) AS n FROM {tbl}')[0]['n']}")
    for e in q(con, "SELECT kind, COUNT(*) AS n FROM edges GROUP BY kind"):
        print(f"  edge:{e['kind']:<20} {e['n']}")
    pe = q(con, "SELECT path FROM files WHERE parse_errors > 0")
    if pe:
        print(f"! {len(pe)} file(s) with parse errors -- read source directly")


# ---------------------------------------------------------------- cli

def main() -> None:
    # --limit is accepted both before and after the subcommand.
    common = argparse.ArgumentParser(add_help=False)
    common.add_argument("--limit", type=int, default=40)

    p = argparse.ArgumentParser(prog="repograph", parents=[common],
                                description=__doc__.split("\n")[0])
    sub = p.add_subparsers(dest="cmd", required=True)

    b = sub.add_parser("build", parents=[common],
                       help="build/refresh the index (incremental)")
    b.add_argument("--component")
    b.add_argument("--full", action="store_true", help="ignore hashes, reindex all")
    b.set_defaults(fn=build, needs_db=False)

    def add(name, fn, *pos_args, help=""):
        s = sub.add_parser(name, parents=[common], help=help)
        for a, kw in pos_args:
            s.add_argument(a, **kw)
        s.set_defaults(fn=fn, needs_db=True)
        return s

    add("where", cmd_where, ("name", {}), help="declaration site of a symbol")
    u = add("uses", cmd_uses, ("name", {}), help="files referencing a symbol")
    u.add_argument("--all", action="store_true", help="include declaring file")
    add("importers", cmd_importers, ("target", {}), help="who imports a file/symbol")
    add("deps", cmd_deps, ("path", {}), help="what a file imports")
    add("routes", cmd_routes, ("name", {"nargs": "?"}), help="navigation edges")
    add("state", cmd_state, ("member", {"nargs": "?"}), help="state consumers")
    add("api", cmd_api, ("pattern", {"nargs": "?"}), help="outbound API calls")
    add("shared", cmd_shared, ("name", {}), help="dependents of a shared symbol")
    add("feature", cmd_feature, ("term", {}), help="files likely touched")
    add("file", cmd_file, ("path", {}), help="outline of one file")
    add("stats", cmd_stats, help="index summary")

    args = p.parse_args()
    if getattr(args, "needs_db", False):
        if not os.path.exists(DB_PATH):
            raise SystemExit("no index yet -- run: python tools/repo-index/repograph.py build")
        con = connect()
        args.fn(con, args)
        con.close()
    else:
        args.fn(args)


if __name__ == "__main__":
    main()
