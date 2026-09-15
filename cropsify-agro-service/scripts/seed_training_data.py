"""One-time load of the recommendation pipeline's starter data, then a first yield model.

data/yield_observations.json and data/market_prices.json hold PLACEHOLDER figures -
one national yield and one national price and input cost per crop - so the pipeline
answers end to end on a fresh install. They are not verified statistics. An admin
replaces them in the admin panel (Training data, Market prices) with district and
province figures from the Crop Reporting Service, the Pakistan Bureau of Statistics
or AMIS, then trains a new model.

Like seed_from_json.py this refuses - exit 1 - when the tables already hold rows,
so a redeploy never overwrites an admin's data; --if-empty makes that exit 0.

Run after:  alembic upgrade head && python scripts/seed_from_json.py
"""
from __future__ import annotations

import argparse
import json
import sys
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from sqlalchemy import func, insert, inspect, select, text  # noqa: E402

from app import tables as t  # noqa: E402
from app.db import get_engine  # noqa: E402
from app.services import yield_model  # noqa: E402
from scripts.seed_from_json import AlreadySeeded, SeedRefused  # noqa: E402

SEED_ADMIN = "seed"
GUARDED_TABLES = (t.yield_observations, t.market_prices, t.yield_models)


def _load(data_dir: Path) -> tuple[list[dict], list[dict]]:
    observations = json.loads((data_dir / "yield_observations.json").read_text(encoding="utf-8"))
    prices = json.loads((data_dir / "market_prices.json").read_text(encoding="utf-8"))
    return observations["observations"], [
        {**p, "effective_from": date.fromisoformat(p["effective_from"])} for p in prices["prices"]]


def seed_training(data_dir: Path, *, train: bool = True) -> dict[str, int]:
    observations, prices = _load(data_dir)
    engine = get_engine()
    missing = [tbl.name for tbl in GUARDED_TABLES if not inspect(engine).has_table(tbl.name)]
    if missing:
        raise SeedRefused(f"tables missing ({', '.join(missing)}) - run `alembic upgrade head` first")

    with engine.begin() as conn:
        conn.execute(text("LOCK TABLE " + ", ".join(tbl.name for tbl in GUARDED_TABLES)
                          + " IN EXCLUSIVE MODE"))
        populated = {tbl.name: n for tbl in GUARDED_TABLES
                     if (n := conn.scalar(select(func.count()).select_from(tbl)))}
        if populated:
            raise AlreadySeeded(
                "the pipeline tables already hold rows ("
                + ", ".join(f"{name}={n}" for name, n in populated.items())
                + "); re-seeding would overwrite admin edits.")
        known = set(conn.scalars(select(t.crops.c.id)))
        unknown = sorted({r["crop_id"] for r in observations + prices} - known)
        if unknown:
            raise SeedRefused(f"seed rows name crops the knowledge base lacks: {', '.join(unknown)} "
                              "- run scripts/seed_from_json.py first")

        conn.execute(insert(t.yield_observations), observations)
        conn.execute(insert(t.market_prices), prices)
        counts = {"yield_observations": len(observations), "market_prices": len(prices)}

        if train:
            params, metrics = yield_model.train(
                yield_model.Observation(r["crop_id"], r.get("province"), r.get("district_name"),
                                        r["year"], r["yield_kg_per_acre"])
                for r in observations)
            conn.execute(insert(t.yield_models).values(
                algorithm=yield_model.ALGORITHM, params=params, metrics=metrics,
                training_rows=len(observations), trained_by=SEED_ADMIN, is_active=True,
                activated_at=func.now(), notes="initial model, trained on the placeholder seed data"))
            counts["yield_models"] = 1
    return counts


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Seed the pipeline's starter training data.")
    parser.add_argument("--data-dir", type=Path, default=ROOT / "data")
    parser.add_argument("--no-train", action="store_true", help="load the data, train nothing")
    parser.add_argument("--if-empty", action="store_true",
                        help="exit 0 instead of 1 when the tables are already seeded")
    args = parser.parse_args(argv)
    try:
        counts = seed_training(args.data_dir, train=not args.no_train)
    except AlreadySeeded as exc:
        if args.if_empty:
            print("pipeline training data already seeded - nothing to do")
            return 0
        print(f"seed refused: {exc}", file=sys.stderr)
        return 1
    except SeedRefused as exc:
        print(f"seed refused: {exc}", file=sys.stderr)
        return 1
    print("seeded " + ", ".join(f"{name}={n}" for name, n in counts.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
