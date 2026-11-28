"""Load the assistant's knowledge base into kb_documents and kb_chunks.

Source: data/knowledge_base/documents.json and chunks.jsonl, built from the PDFs and
the pest-control table by ml/knowledge/build_kb_corpus.py (see COVERAGE.md beside them
for what could and could not be read).

The rows are derived data, rebuilt from files kept in git, so a document whose build
changed - its file, or any passage's text - has all its passages replaced in one
transaction, and a document no longer in the build is removed. Each such change
appends a kb_audit row (action 'import' or 'delete', table kb_chunks, record the
document slug) with the before and after passage counts and file hash.

Idempotent: an unchanged document is left alone and writes nothing, so this runs on
every container start.

    python scripts/load_knowledge_base.py [--dry-run]
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from sqlalchemy import delete, func, insert, select  # noqa: E402

from app import tables as t  # noqa: E402
from app.db import get_engine  # noqa: E402

DATA_DIR = ROOT / "data" / "knowledge_base"
IMPORTER = "system:load_knowledge_base"
DOC_COLUMNS = ("title", "title_ur", "publisher", "country", "region", "language", "edition",
               "doc_type", "crops", "metadata_from", "source_file", "sha256", "pages_total",
               "pages_indexed", "pages_missing", "skip_reason")
CHUNK_COLUMNS = ("id", "seq", "page_start", "page_end", "section", "lang", "crops", "content",
                 "content_hash", "meta")


class CorpusError(ValueError):
    """The build in data/knowledge_base is inconsistent; nothing was loaded."""


def read_corpus(data_dir: Path) -> tuple[list[dict], dict[str, list[dict]]]:
    documents = json.loads((data_dir / "documents.json").read_text(encoding="utf-8"))["documents"]
    chunks: dict[str, list[dict]] = {d["slug"]: [] for d in documents}
    if len(chunks) != len(documents):
        raise CorpusError("documents.json lists a slug twice")
    seen: set[str] = set()
    with (data_dir / "chunks.jsonl").open(encoding="utf-8") as fh:
        for n, line in enumerate(fh, start=1):
            if not line.strip():
                continue
            row = json.loads(line)
            if row["document"] not in chunks:
                raise CorpusError(f"chunks.jsonl line {n}: unknown document {row['document']!r}")
            if row["id"] in seen:
                raise CorpusError(f"chunks.jsonl line {n}: duplicate id {row['id']!r}")
            seen.add(row["id"])
            chunks[row["document"]].append(row)
    return documents, chunks


def _fingerprint(sha256: str, rows) -> tuple:
    return sha256, sorted((r["id"], r["content_hash"]) for r in rows)


def load(engine, data_dir: Path = DATA_DIR, dry_run: bool = False) -> dict[str, list[str]]:
    """Bring the tables in line with the build. Returns the slugs loaded, removed and kept."""
    documents, chunks = read_corpus(data_dir)
    result = {"loaded": [], "removed": [], "unchanged": []}

    with engine.begin() as conn:
        known_crops = set(conn.scalars(select(t.crops.c.id)))
        for doc in documents:
            for crop in set(doc["crops"]).union(*(r["crops"] for r in chunks[doc["slug"]])):
                if crop not in known_crops:
                    raise CorpusError(f"{doc['slug']}: unknown crop id {crop!r}")

        stored = {r.slug: r for r in conn.execute(select(t.kb_documents.c.slug, t.kb_documents.c.sha256))}
        stored_chunks: dict[str, list] = {}
        for r in conn.execute(select(t.kb_chunks.c.document_slug, t.kb_chunks.c.id,
                                     t.kb_chunks.c.content_hash)):
            stored_chunks.setdefault(r.document_slug, []).append(
                {"id": r.id, "content_hash": r.content_hash})

        for doc in documents:
            slug, rows = doc["slug"], chunks[doc["slug"]]
            before = stored.get(slug)
            if before is not None and (_fingerprint(before.sha256, stored_chunks.get(slug, []))
                                       == _fingerprint(doc["sha256"], rows)):
                result["unchanged"].append(slug)
                continue
            result["loaded"].append(slug)
            if dry_run:
                continue
            values = {c: doc.get(c) for c in DOC_COLUMNS}
            values["crops"] = values["crops"] or []
            values["pages_missing"] = values["pages_missing"] or {}
            if before is None:
                conn.execute(insert(t.kb_documents).values(slug=slug, **values))
            else:
                conn.execute(t.kb_documents.update().where(t.kb_documents.c.slug == slug)
                             .values(**values, loaded_at=func.now()))
                conn.execute(delete(t.kb_chunks).where(t.kb_chunks.c.document_slug == slug))
            if rows:
                conn.execute(insert(t.kb_chunks), [
                    {**{c: r.get(c) for c in CHUNK_COLUMNS}, "document_slug": slug,
                     "crops": r.get("crops") or [], "meta": r.get("meta") or {}} for r in rows])
            conn.execute(insert(t.kb_audit).values(
                admin_user_id=IMPORTER, action="import", table_name=t.kb_chunks.name, record_id=slug,
                before=None if before is None else {
                    "sha256": before.sha256, "chunks": len(stored_chunks.get(slug, []))},
                after={"sha256": doc["sha256"], "chunks": len(rows)}))

        for slug in sorted(set(stored) - set(chunks)):
            result["removed"].append(slug)
            if dry_run:
                continue
            conn.execute(delete(t.kb_documents).where(t.kb_documents.c.slug == slug))
            conn.execute(insert(t.kb_audit).values(
                admin_user_id=IMPORTER, action="delete", table_name=t.kb_chunks.name, record_id=slug,
                before={"sha256": stored[slug].sha256, "chunks": len(stored_chunks.get(slug, []))},
                after=None))
    return result


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Load data/knowledge_base into kb_documents/kb_chunks.")
    parser.add_argument("--dry-run", action="store_true", help="report what would change, write nothing")
    parser.add_argument("--data", type=Path, default=DATA_DIR, help="folder holding the build")
    args = parser.parse_args(argv)
    try:
        result = load(get_engine(), args.data, dry_run=args.dry_run)
    except CorpusError as exc:
        print(f"knowledge base not loaded: {exc}", file=sys.stderr)
        return 1
    verb = "would load" if args.dry_run else "loaded"
    print(f"knowledge base: {verb} {len(result['loaded'])}, removed {len(result['removed'])}, "
          f"unchanged {len(result['unchanged'])}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
