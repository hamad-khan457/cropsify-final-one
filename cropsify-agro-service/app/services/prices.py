"""Market prices: the AMIS import that keeps them current, and the reads the app shows.

Import, in one transaction:
  1. every quote on the fetched AMIS pages -> mandi_prices. A re-import of a day
     replaces that day's figures, since AMIS corrects quotes as the day goes on.
  2. per crop, the median FQP of its commodities' quotes on the latest quoted day,
     converted to Rs/40 kg -> a Punjab market_prices row effective that day. The
     input cost is carried over from the latest price an admin entered (Punjab
     first, then national) - AMIS quotes prices, not costs of production.
  3. one kb_audit 'import' row listing every market_prices row created or changed.

A market_prices row an admin entered for the same crop, province and day is never
overwritten: a person's figure beats the scraper's. The median, not the mean, so one
mandi quoting a premium lot does not move the figure a whole province is costed on.
"""
from __future__ import annotations

from collections.abc import Iterable
from datetime import date, timedelta
from statistics import median

from sqlalchemy import func, insert, or_, select, update
from sqlalchemy.dialects.postgresql import insert as pg_insert
from sqlalchemy.engine import Connection

from app import tables as t
from app.services import amis, economics

MP = t.market_prices
MD = t.mandi_prices
KG_PER_MAUND = 40
DERIVED_SOURCE = "AMIS.pk - median fair-quality price across Punjab mandis"
LIVE_DAYS = 7            # an AMIS-derived price older than this is reported as stale
PLACEHOLDER_MARK = "placeholder"


def per_40kg(pkr_per_100kg: float | None) -> float | None:
    if pkr_per_100kg is None:
        return None
    return round(pkr_per_100kg * KG_PER_MAUND / amis.KG_PER_UNIT, 2)


def _iso(row: dict) -> dict:
    return {k: v.isoformat() if isinstance(v, date) else v for k, v in row.items()}


# --------------------------------------------------------------------------- #
# Import
# --------------------------------------------------------------------------- #

def store_quotes(conn: Connection, pages: Iterable[amis.CommodityPage]) -> int:
    rows = [{"source": amis.SOURCE, "commodity_id": page.commodity_id,
             "commodity_name": page.commodity_name,
             "crop_id": amis.crop_for_commodity(page.commodity_id),
             "market_id": q.market_id, "market_name": q.market_name,
             "province": amis.PROVINCE, "price_date": page.price_date,
             "min_pkr_per_100kg": q.min_pkr, "max_pkr_per_100kg": q.max_pkr,
             "fqp_pkr_per_100kg": q.fqp_pkr}
            for page in pages for q in page.quotes]
    if not rows:
        return 0
    stmt = pg_insert(MD).values(rows)
    stmt = stmt.on_conflict_do_update(
        index_elements=[MD.c.source, MD.c.commodity_id, MD.c.market_id, MD.c.price_date],
        set_={col: stmt.excluded[col] for col in ("commodity_name", "crop_id", "market_name",
                                                  "min_pkr_per_100kg", "max_pkr_per_100kg",
                                                  "fqp_pkr_per_100kg")}
        | {"fetched_at": func.now()})
    conn.execute(stmt)
    return len(rows)


def _latest_quotes(conn: Connection, crop_id: str) -> tuple[date | None, list]:
    latest = conn.scalar(select(func.max(MD.c.price_date)).where(MD.c.crop_id == crop_id))
    if latest is None:
        return None, []
    rows = conn.execute(select(MD).where(MD.c.crop_id == crop_id, MD.c.price_date == latest)
                        .order_by(MD.c.market_name, MD.c.commodity_id)).mappings().all()
    return latest, list(rows)


def derive_prices(conn: Connection, crop_ids: Iterable[str]) -> dict:
    """Write the Punjab market price each crop's latest quotes imply."""
    created, updated, unchanged, skipped = [], [], [], {}
    for crop_id in sorted(set(crop_ids)):
        price_date, quotes = _latest_quotes(conn, crop_id)
        if not quotes:
            skipped[crop_id] = "no AMIS quotes on record"
            continue
        basis = economics.current_prices(conn, [crop_id], amis.PROVINCE, price_date,
                                         exclude_source=DERIVED_SOURCE).get(crop_id)
        if basis is None:
            skipped[crop_id] = ("no admin-entered price to take the input cost per acre from; "
                                "add one for this crop first")
            continue
        markets = sorted({q["market_name"] for q in quotes})
        commodities = sorted({q["commodity_name"] for q in quotes})
        values = {
            "crop_id": crop_id, "province": amis.PROVINCE,
            "price_pkr_per_40kg": per_40kg(median(q["fqp_pkr_per_100kg"] for q in quotes)),
            "input_cost_pkr_per_acre": basis["input_cost_pkr_per_acre"],
            "effective_from": price_date, "source": DERIVED_SOURCE,
            "notes": (f"Median of {len(quotes)} quote(s) from {len(markets)} mandi(s) on "
                      f"{price_date.isoformat()} ({', '.join(commodities)}). Input cost from "
                      f"'{basis['source']}', {basis['effective_from'].isoformat()}."),
        }
        existing = conn.execute(select(MP).where(MP.c.crop_id == crop_id,
                                                 MP.c.province == amis.PROVINCE,
                                                 MP.c.effective_from == price_date)
                                .with_for_update()).mappings().one_or_none()
        if existing is None:
            row = conn.execute(insert(MP).values(**values).returning(*MP.c)).mappings().one()
            created.append(_iso(dict(row)))
        elif existing["source"] != DERIVED_SOURCE:
            skipped[crop_id] = (f"an admin-entered Punjab price for {price_date.isoformat()} "
                                "is kept")
        elif all(existing[k] == v for k, v in values.items()):
            unchanged.append(crop_id)
        else:
            row = conn.execute(update(MP).where(MP.c.id == existing["id"])
                               .values(**values, updated_at=func.now())
                               .returning(*MP.c)).mappings().one()
            updated.append({"before": _iso(dict(existing)), "after": _iso(dict(row))})
    return {"created": created, "updated": updated, "unchanged": unchanged, "skipped": skipped}


def import_pages(conn: Connection, pages: dict[int, amis.CommodityPage],
                 failures: dict[int, str], admin_user_id: str) -> dict:
    """Store the fetched pages and derive prices from them. The caller owns the transaction."""
    stored = store_quotes(conn, pages.values())
    quoted_crops = {amis.crop_for_commodity(cid) for cid, page in pages.items() if page.quotes}
    derived = derive_prices(conn, quoted_crops - {None})
    for crop_id in amis.CROP_COMMODITIES:
        if crop_id not in quoted_crops and crop_id not in derived["skipped"]:
            derived["skipped"][crop_id] = "AMIS had no quote for it today; the last price stands"

    audit_id = None
    if derived["created"] or derived["updated"]:
        audit_id = conn.scalar(insert(t.kb_audit).values(
            admin_user_id=admin_user_id, action="import", table_name="market_prices",
            record_id=f"{amis.SOURCE} {amis.today_pkt().isoformat()}",
            before={"updated": [u["before"] for u in derived["updated"]]},
            after={"created": derived["created"],
                   "updated": [u["after"] for u in derived["updated"]]},
        ).returning(t.kb_audit.c.id))

    return {
        "source": amis.SOURCE,
        "price_dates": sorted({p.price_date.isoformat() for p in pages.values()}),
        "commodities_fetched": len(pages),
        "commodities_failed": {str(cid): reason for cid, reason in sorted(failures.items())},
        "quotes_stored": stored,
        "prices_created": [r["crop_id"] for r in derived["created"]],
        "prices_updated": [u["after"]["crop_id"] for u in derived["updated"]],
        "prices_unchanged": derived["unchanged"],
        "skipped": dict(sorted(derived["skipped"].items())),
        "not_quoted_by_amis": amis.NOT_QUOTED,
        "audit_id": audit_id,
    }


# --------------------------------------------------------------------------- #
# Reads
# --------------------------------------------------------------------------- #

def price_status(row: dict | None, today: date) -> str:
    """live / stale (from AMIS), manual (an admin's figure), placeholder, or missing."""
    if row is None:
        return "missing"
    if row["source"] == DERIVED_SOURCE:
        return "live" if (today - row["effective_from"]).days <= LIVE_DAYS else "stale"
    if PLACEHOLDER_MARK in row["source"].casefold():
        return "placeholder"
    return "manual"


def _market_summary(quotes: list) -> dict:
    fqps = [q["fqp_pkr_per_100kg"] for q in quotes]
    return {"price_date": quotes[0]["price_date"], "quotes": len(quotes),
            "markets": len({q["market_id"] for q in quotes}),
            "median_pkr_per_40kg": per_40kg(median(fqps)),
            "low_pkr_per_40kg": per_40kg(min(fqps)), "high_pkr_per_40kg": per_40kg(max(fqps))}


def board(conn: Connection, crops: dict[str, dict], province: str | None, today: date) -> list[dict]:
    """One line per active crop: the price recommendations use today, and how far to trust it."""
    prices = economics.current_prices(conn, list(crops), province, today)
    out = []
    for crop_id, crop in crops.items():
        row = prices.get(crop_id)
        _, quotes = _latest_quotes(conn, crop_id)
        out.append({
            "crop_id": crop_id, "crop_name": crop["name_en"], "name_ur": crop.get("name_ur"),
            "status": price_status(row, today),
            "price_pkr_per_40kg": row["price_pkr_per_40kg"] if row else None,
            "input_cost_pkr_per_acre": row["input_cost_pkr_per_acre"] if row else None,
            "effective_from": row["effective_from"] if row else None,
            "age_days": (today - row["effective_from"]).days if row else None,
            "province": row["province"] if row else None,
            "source": row["source"] if row else None,
            "notes": row["notes"] if row else None,
            "latest_market": _market_summary(quotes) if quotes else None,
            "amis_coverage": amis.NOT_QUOTED.get(crop_id),
        })
    return sorted(out, key=lambda r: r["crop_name"])


def history(conn: Connection, crop_id: str, province: str | None, days: int, today: date) -> dict:
    since = today - timedelta(days=days)
    fqp = MD.c.fqp_pkr_per_100kg
    daily = conn.execute(
        select(MD.c.price_date, func.count().label("quotes"),
               func.percentile_cont(0.5).within_group(fqp).label("median"),
               func.min(fqp).label("low"), func.max(fqp).label("high"))
        .where(MD.c.crop_id == crop_id, MD.c.price_date >= since)
        .group_by(MD.c.price_date).order_by(MD.c.price_date)).all()
    scope = (or_(MP.c.province.is_(None), MP.c.province == province) if province
             else MP.c.province.is_(None))
    changes = conn.execute(select(MP).where(MP.c.crop_id == crop_id, MP.c.effective_from >= since,
                                            MP.c.effective_from <= today, scope)
                           .order_by(MP.c.effective_from, MP.c.id)).mappings().all()
    return {
        "crop_id": crop_id, "province": province, "since": since,
        "daily": [{"price_date": d.price_date, "quotes": d.quotes,
                   "median_pkr_per_40kg": per_40kg(d.median),
                   "low_pkr_per_40kg": per_40kg(d.low), "high_pkr_per_40kg": per_40kg(d.high)}
                  for d in daily],
        "prices": [{"price_pkr_per_40kg": r["price_pkr_per_40kg"],
                    "input_cost_pkr_per_acre": r["input_cost_pkr_per_acre"],
                    "effective_from": r["effective_from"], "province": r["province"],
                    "source": r["source"], "status": price_status(dict(r), today)}
                   for r in changes],
    }


def markets(conn: Connection, crop_id: str, on: date | None) -> dict:
    if on is None:
        on, quotes = _latest_quotes(conn, crop_id)
    else:
        quotes = conn.execute(select(MD).where(MD.c.crop_id == crop_id, MD.c.price_date == on)
                              .order_by(MD.c.market_name, MD.c.commodity_id)).mappings().all()
    return {
        "crop_id": crop_id, "price_date": on, "source": amis.SOURCE,
        "unit_note": "AMIS quotes rupees per 100 kg; the per-40 kg figures are derived from it.",
        "summary": _market_summary(list(quotes)) if quotes else None,
        "quotes": [{"market_id": q["market_id"], "market_name": q["market_name"],
                    "commodity_name": q["commodity_name"],
                    "min_pkr_per_40kg": per_40kg(q["min_pkr_per_100kg"]),
                    "max_pkr_per_40kg": per_40kg(q["max_pkr_per_100kg"]),
                    "fqp_pkr_per_40kg": per_40kg(q["fqp_pkr_per_100kg"]),
                    "fqp_pkr_per_100kg": q["fqp_pkr_per_100kg"]} for q in quotes],
    }
