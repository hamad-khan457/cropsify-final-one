"""Load the assistant's knowledge base into kb_documents and kb_chunks.

Source: data/knowledge_base/documents.json and chunks.jsonl, built from the PDFs and
the pest-control table by ml/knowledge/build_kb_corpus.py (see COVERAGE.md beside them
for what could and could not be read).

A Urdu passage may be followed by its English twin (id "<original id>~en",
is_translation true, twin_group_id = the original's id); the build is refused if a twin
names no original of its own document, or an original's twin_group_id is not its own id.

The rows are derived data, rebuilt from files kept in git, so a document whose build
changed - its file, any passage's text, crop tags, topics or twin fields - has all
its passages replaced in one transaction, and a document no longer in the build is
removed. Each such change appends a kb_loads row (action 'import' or 'delete', the document slug) with the
before and after passage counts and file hash.

Idempotent: an unchanged document is left alone and writes nothing, so this runs on
every container start.

Then every passage without a vector from the configured embedding model (a new or
reloaded document's, all of them after migration 0009 or a model change) gets one
(app/services/kb_embed.py) in the same transaction. Vectors are derived from text that
is already audited, so they get no audit row. Without the model the text still loads,
search stays full-text, and the next run fills the vectors in.

Embedding all ~4,500 passages takes a CPU a quarter of an hour, so the vectors ship with
the build: data/knowledge_base/embeddings.npz (ids, index hashes, model, float16
vectors). What is embedded, and indexed for full text, is a passage's index text
(kb_embed.index_text: the document title, crop names and heading, then the content), and
the hash in the file is of that text (index_hash), so a vector made from any other text -
an older header, a renamed document, plain content as before headers existed - is never
used. A passage whose id and index hash match is taken from it; only the rest are
embedded. After rebuilding the corpus, refresh the file with --export-embeddings.

    python scripts/load_knowledge_base.py [--dry-run] [--no-embed] [--export-embeddings]
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import numpy as np  # noqa: E402
from sqlalchemy import bindparam, delete, func, insert, or_, select, update  # noqa: E402

from app import tables as t  # noqa: E402
from app import config  # noqa: E402
from app.crops import crop_ids  # noqa: E402
from app.db import get_engine  # noqa: E402
from app.services import kb_embed  # noqa: E402

DATA_DIR = ROOT / "data" / "knowledge_base"
DOC_COLUMNS = ("title", "title_ur", "publisher", "country", "region", "language", "edition",
               "doc_type", "crops", "metadata_from", "source_file", "sha256", "pages_total",
               "pages_indexed", "pages_missing", "skip_reason")
CHUNK_COLUMNS = ("id", "seq", "page_start", "page_end", "section", "lang", "crops", "content",
                 "content_hash", "meta", "twin_group_id", "is_translation", "translation_model",
                 "verified", "topics", "index_heading", "index_text", "index_hash")
EMBED_BATCH = 256
EMBEDDINGS_FILE = "embeddings.npz"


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
            chunks[row["document"]].append(_with_twin_defaults(row))
    for doc in documents:
        rows = chunks[doc["slug"]]
        check_twins(doc["slug"], rows)
        chunks[doc["slug"]] = [_indexed(doc, row) for row in rows]
    return documents, chunks


def _indexed(doc: dict, row: dict) -> dict:
    """The passage with the text it is searched and embedded by, and that text's hash."""
    text = kb_embed.index_text(doc, row)
    return {**row, "index_heading": kb_embed.index_heading(row["lang"], row.get("section")),
            "index_text": text, "index_hash": kb_embed.index_hash(text)}


def _with_twin_defaults(row: dict) -> dict:
    """A build from before English twins has no twin fields: every passage is its own original."""
    return {**row, "twin_group_id": row.get("twin_group_id") or row["id"],
            "is_translation": bool(row.get("is_translation")),
            "translation_model": row.get("translation_model"),
            "verified": bool(row.get("verified")), "topics": list(row.get("topics") or [])}


def check_twins(slug: str, rows: list[dict]) -> None:
    """An original is its own twin group; a twin (an English translation) names an original of
    the same document, at most one twin per original, and shares its seq."""
    originals = {r["id"]: r for r in rows if not r["is_translation"]}
    twinned: set[str] = set()
    for r in rows:
        group = r["twin_group_id"]
        if not r["is_translation"]:
            if group != r["id"]:
                raise CorpusError(f"{r['id']}: an original passage's twin_group_id must be its own id, "
                                  f"not {group!r}")
            continue
        original = originals.get(group)
        if original is None:
            raise CorpusError(f"{r['id']}: twin of {group!r}, which is not an original passage of {slug}")
        if group in twinned:
            raise CorpusError(f"{r['id']}: {group!r} already has a twin")
        if r["seq"] != original["seq"]:
            raise CorpusError(f"{r['id']}: seq {r['seq']} differs from its original's {original['seq']}")
        twinned.add(group)


def _fingerprint(sha256: str, rows) -> tuple:
    # Crop tags count: a rebuild that only retags passages must still reach the table,
    # or the crop filter and the crop boost search with the old tags. So do the twin fields
    # and topics: a translation reviewed or retagged must reach the table too. And the index
    # hash: a new header (a renamed document, a new title format) must replace the indexed
    # text and the vector made from it.
    return sha256, sorted((r["id"], r["content_hash"], tuple(sorted(r["crops"])),
                           r["twin_group_id"] or r["id"], bool(r["is_translation"]),
                           r["translation_model"], bool(r["verified"]), tuple(sorted(r["topics"] or [])),
                           r.get("index_hash") or "")
                          for r in rows)


def load(engine, data_dir: Path = DATA_DIR, dry_run: bool = False, embed: bool = True) -> dict:
    """Bring the tables in line with the build.

    Returns the slugs loaded, removed and kept, how many passages were embedded, and
    why none could be (None when the model was there or not asked for).
    """
    documents, chunks = read_corpus(data_dir)
    result = {"loaded": [], "removed": [], "unchanged": [], "embedded": 0, "embedding_unavailable": None}

    with engine.begin() as conn:
        known_crops = crop_ids()
        for doc in documents:
            for crop in set(doc["crops"]).union(*(r["crops"] for r in chunks[doc["slug"]])):
                if crop not in known_crops:
                    raise CorpusError(f"{doc['slug']}: unknown crop id {crop!r}")

        stored = {r.slug: r for r in conn.execute(select(t.kb_documents.c.slug, t.kb_documents.c.sha256))}
        stored_chunks: dict[str, list] = {}
        kc = t.kb_chunks.c
        for r in conn.execute(select(kc.document_slug, kc.id, kc.content_hash, kc.crops,
                                     kc.twin_group_id, kc.is_translation, kc.translation_model,
                                     kc.verified, kc.topics, kc.index_hash)):
            stored_chunks.setdefault(r.document_slug, []).append(
                {"id": r.id, "content_hash": r.content_hash, "crops": r.crops or [],
                 "twin_group_id": r.twin_group_id, "is_translation": r.is_translation,
                 "translation_model": r.translation_model, "verified": r.verified,
                 "topics": r.topics or [], "index_hash": r.index_hash})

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
                    {**{col: r.get(col) for col in CHUNK_COLUMNS}, "document_slug": slug,
                     "crops": r.get("crops") or [], "meta": r.get("meta") or {}} for r in rows])
            conn.execute(insert(t.kb_loads).values(
                action="import", document_slug=slug,
                before=None if before is None else {
                    "sha256": before.sha256, "chunks": len(stored_chunks.get(slug, []))},
                after={"sha256": doc["sha256"], "chunks": len(rows)}))

        for slug in sorted(set(stored) - set(chunks)):
            result["removed"].append(slug)
            if dry_run:
                continue
            conn.execute(delete(t.kb_documents).where(t.kb_documents.c.slug == slug))
            conn.execute(insert(t.kb_loads).values(
                action="delete", document_slug=slug,
                before={"sha256": stored[slug].sha256, "chunks": len(stored_chunks.get(slug, []))},
                after=None))

        if embed and not dry_run:
            try:
                enc = kb_embed.encoder()
                result["embedded"] = embed_missing(conn, enc, read_precomputed(data_dir, enc.name))
            except kb_embed.EmbeddingsUnavailable as exc:
                result["embedding_unavailable"] = str(exc)
    return result


def read_precomputed(data_dir: Path, model: str) -> dict[tuple[str, str], np.ndarray]:
    """(chunk id, index hash) -> unit vector, from the build's embeddings file for this model."""
    path = data_dir / EMBEDDINGS_FILE
    if not path.exists():
        return {}
    with np.load(path, allow_pickle=False) as f:
        if str(f["model"]) != model:
            return {}
        vectors = f["vectors"].astype(np.float32)
        vectors /= np.maximum(np.linalg.norm(vectors, axis=1, keepdims=True), 1e-12)
        return {(i, h): v for i, h, v in zip(f["ids"].tolist(), f["hashes"].tolist(), vectors)}


def embed_missing(conn, enc: "kb_embed.Encoder",
                  precomputed: dict[tuple[str, str], np.ndarray] | None = None) -> int:
    """Give every passage whose vector is missing or from another model one: from the
    precomputed file where id and index hash match, else from the model, embedding the
    passage's index text. Returns how many."""
    c = t.kb_chunks
    todo = conn.execute(select(c.c.id, c.c.index_text, c.c.index_hash, c.c.content)
                        .where(or_(c.c.embedding_model.is_(None), c.c.embedding_model != enc.name))
                        .order_by(c.c.id)).all()
    stmt = (update(c).where(c.c.id == bindparam("chunk_id"))
            .values(embedding=bindparam("vector"), embedding_model=enc.name))
    precomputed = precomputed or {}
    stored = [(r, precomputed[(r.id, r.index_hash)]) for r in todo
              if r.index_hash and (r.id, r.index_hash) in precomputed]
    for start in range(0, len(stored), EMBED_BATCH * 4):
        conn.execute(stmt, [{"chunk_id": r.id, "vector": v.tolist()}
                            for r, v in stored[start:start + EMBED_BATCH * 4]])
    fresh = [r for r in todo if not (r.index_hash and (r.id, r.index_hash) in precomputed)]
    for start in range(0, len(fresh), EMBED_BATCH):
        batch = fresh[start:start + EMBED_BATCH]
        vectors = enc.passages([r.index_text or r.content for r in batch])
        conn.execute(stmt, [{"chunk_id": r.id, "vector": v.tolist()} for r, v in zip(batch, vectors)])
        if len(fresh) > EMBED_BATCH:
            print(f"  embedded {min(start + EMBED_BATCH, len(fresh))}/{len(fresh)}", file=sys.stderr)
    return len(todo)


def export_embeddings(engine, data_dir: Path, model: str) -> int:
    """Write the stored vectors of this model to the build's embeddings file. Returns how many."""
    c = t.kb_chunks
    with engine.connect() as conn:
        rows = conn.execute(select(c.c.id, c.c.index_hash, c.c.embedding)
                            .where(c.c.embedding_model == model, c.c.index_hash.is_not(None))
                            .order_by(c.c.id)).all()
    if not rows:
        return 0
    np.savez_compressed(data_dir / EMBEDDINGS_FILE, model=np.array(model),
                        ids=np.array([r.id for r in rows]),
                        hashes=np.array([r.index_hash for r in rows]),
                        vectors=np.asarray([r.embedding for r in rows], dtype=np.float16))
    return len(rows)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Load data/knowledge_base into kb_documents/kb_chunks.")
    parser.add_argument("--dry-run", action="store_true", help="report what would change, write nothing")
    parser.add_argument("--data", type=Path, default=DATA_DIR, help="folder holding the build")
    parser.add_argument("--no-embed", action="store_true",
                        help="load the text only; search stays full-text until a run with vectors")
    parser.add_argument("--export-embeddings", action="store_true",
                        help=f"after loading, write the stored vectors to {EMBEDDINGS_FILE} in the build")
    args = parser.parse_args(argv)
    try:
        result = load(get_engine(), args.data, dry_run=args.dry_run, embed=not args.no_embed)
    except CorpusError as exc:
        print(f"knowledge base not loaded: {exc}", file=sys.stderr)
        return 1
    verb = "would load" if args.dry_run else "loaded"
    print(f"knowledge base: {verb} {len(result['loaded'])}, removed {len(result['removed'])}, "
          f"unchanged {len(result['unchanged'])}; embedded {result['embedded']} passages")
    if result["embedding_unavailable"]:
        print(f"embeddings not computed, search is full-text only: {result['embedding_unavailable']}",
              file=sys.stderr)
    if args.export_embeddings and not args.dry_run:
        n = export_embeddings(get_engine(), args.data, config.KB_EMBED_MODEL)
        print(f"wrote {n} {config.KB_EMBED_MODEL} vectors to {args.data / EMBEDDINGS_FILE}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
