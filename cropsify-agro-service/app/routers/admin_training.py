"""Admin API for the recommendation pipeline: training data, market prices, yield models.

Same contract as app/routers/admin.py - only the Node gateway calls it, with
X-Service-Token, after checking the user is an admin; every write is one
transaction that appends a kb_audit row with the before and after records.

  yield_observations   the yield model's training data
  market_prices        price per 40 kg and input cost per acre, from a date; also
                       derived daily from AMIS.pk mandi quotes by prices/import-amis
  yield_models         trained model versions; /recommend uses the active one

Nothing here is cached: /recommend reads the active model and the current prices
on every request, so a retrain, a model switch or a price edit is live at once.
Editing training data does not change recommendations until a model is trained
on it - GET /summary says when the data has moved on since the active model.
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import delete, func, insert, select, text, update
from sqlalchemy.engine import Connection, Row

from app import tables as t
from app.db import get_engine
from app.models_pipeline import (MarketPriceWrite, TrainRequest, YieldObservationImport,
                                 YieldObservationWrite)
from app.models_prices import AmisImportResult
from app.models_write import AdminRequest, AdminWriteResult
from app.routers.admin import _audit, _record, _result, _transaction, require_service_token
from app.services import amis, prices, yield_model

router = APIRouter(prefix="/admin/training", tags=["admin: recommendation pipeline"],
                   dependencies=[Depends(require_service_token)])

YO = t.yield_observations
MP = t.market_prices
YM = t.yield_models
NATIONAL = "national"   # ?province=national selects the rows with no province
MAX_LISTED_PROBLEMS = 20


def _page(conn: Connection, table, conditions: list, order_by: list, limit: int,
          offset: int) -> dict:
    total = conn.scalar(select(func.count()).select_from(table).where(*conditions))
    rows = conn.execute(select(table).where(*conditions).order_by(*order_by)
                        .limit(limit).offset(offset)).all()
    return {"total": total, "limit": limit, "offset": offset, "rows": [_record(r) for r in rows]}


def _province_filter(column, province: str | None) -> list:
    if not province:
        return []
    if province.casefold() == NATIONAL:
        return [column.is_(None)]
    return [func.lower(column) == province.casefold()]


def _locked(conn: Connection, table, row_id: int, what: str) -> Row:
    row = conn.execute(select(table).where(table.c.id == row_id).with_for_update()).one_or_none()
    if row is None:
        raise HTTPException(404, f"unknown {what} {row_id}")
    return row


def _require_crops(conn: Connection, crop_ids: set[str]) -> None:
    known = set(conn.scalars(select(t.crops.c.id).where(t.crops.c.id.in_(crop_ids))))
    if unknown := sorted(crop_ids - known):
        raise HTTPException(422, f"unknown crop(s): {', '.join(unknown)}")


def _check_observations(conn: Connection, rows: list[dict]) -> None:
    """Crops exist; a district exists and lies in the province the row names."""
    _require_crops(conn, {r["crop_id"] for r in rows})
    names = {r["district_name"] for r in rows if r["district_name"]}
    province_of = dict(conn.execute(select(t.districts.c.name, t.districts.c.province)
                                    .where(t.districts.c.name.in_(names))).all()) if names else {}
    problems: set[str] = set()
    for r in rows:
        name = r["district_name"]
        if name is None:
            continue
        if name not in province_of:
            problems.add(f"unknown district '{name}'")
        elif province_of[name] != r["province"]:
            problems.add(f"district '{name}' is in {province_of[name]}, not {r['province']}")
    if problems:
        listed = sorted(problems)
        more = len(listed) - MAX_LISTED_PROBLEMS
        raise HTTPException(422, "; ".join(listed[:MAX_LISTED_PROBLEMS])
                            + (f" (and {more} more)" if more > 0 else ""))


def _model_summary(row: Row) -> dict:
    record = _record(row)
    record.pop("params")
    return record


# --------------------------------------------------------------------------- #
# Overview
# --------------------------------------------------------------------------- #

@router.get("/summary", summary="Training-data coverage and the active model, per crop")
def training_summary():
    with get_engine().connect() as conn:
        crops = conn.execute(select(t.crops.c.id, t.crops.c.name_en).where(t.crops.c.active)
                             .order_by(t.crops.c.name_en)).all()
        observations = dict(conn.execute(select(YO.c.crop_id, func.count()).where(YO.c.active)
                                         .group_by(YO.c.crop_id)).all())
        priced = set(conn.scalars(select(MP.c.crop_id)
                                  .where(MP.c.effective_from <= func.current_date()).distinct()))
        total_rows = conn.scalar(select(func.count()).select_from(YO))
        model = conn.execute(select(YM).where(YM.c.is_active)).one_or_none()
        # Deletes leave no updated_at behind, so "changed since" is read off the audit log.
        last_change = conn.scalar(select(func.max(t.kb_audit.c.at))
                                  .where(t.kb_audit.c.table_name == "yield_observations"))
    return {
        "observations": {"total": total_rows, "active": sum(observations.values())},
        "crops": [{"crop_id": c.id, "name_en": c.name_en,
                   "active_observations": observations.get(c.id, 0),
                   "has_current_price": c.id in priced} for c in crops],
        "active_model": _model_summary(model) if model else None,
        "training_data_changed_since_active_model": bool(
            model and last_change and last_change > model.trained_at),
    }


# --------------------------------------------------------------------------- #
# Yield observations - the training data
# --------------------------------------------------------------------------- #

@router.get("/yields", summary="List yield observations")
def list_yield_observations(
    crop_id: str | None = None,
    province: str | None = Query(None, description="A province, or 'national' for national rows."),
    district: str | None = None,
    year: int | None = None,
    active: bool | None = Query(None, description="Omit for both."),
    limit: int = Query(100, ge=1, le=1000),
    offset: int = Query(0, ge=0),
):
    conditions = _province_filter(YO.c.province, province)
    if crop_id:
        conditions.append(YO.c.crop_id == crop_id)
    if district:
        conditions.append(func.lower(YO.c.district_name) == district.casefold())
    if year is not None:
        conditions.append(YO.c.year == year)
    if active is not None:
        conditions.append(YO.c.active.is_(active))
    order = [YO.c.crop_id, YO.c.province.nulls_first(), YO.c.district_name.nulls_first(),
             YO.c.year.desc(), YO.c.id]
    with get_engine().connect() as conn:
        return _page(conn, YO, conditions, order, limit, offset)


@router.post("/yields", status_code=201, response_model=AdminWriteResult,
             summary="Add a yield observation")
def create_yield_observation(body: YieldObservationWrite):
    values = body.observation.model_dump(mode="json")
    with _transaction() as conn:
        _check_observations(conn, [values])
        after = _record(conn.execute(insert(YO).values(**values).returning(*YO.c)).one())
        audit_id = _audit(conn, body, "create", "yield_observations", after["id"], None, after)
    return _result("create", "yield_observations", after["id"], audit_id, after)


@router.post("/yields/import", status_code=201,
             summary="Add many yield observations at once (all or nothing)")
def import_yield_observations(body: YieldObservationImport):
    rows = [o.model_dump(mode="json") for o in body.observations]
    keys = [(r["crop_id"], r["province"] or "", r["district_name"] or "", r["year"], r["source"])
            for r in rows]
    if len(set(keys)) != len(keys):
        seen, repeated = set(), []
        for key in keys:
            if key in seen and key not in repeated:
                repeated.append(key)
            seen.add(key)
        raise HTTPException(422, "the file lists the same crop, place, year and source more than "
                                 f"once: {repeated[:MAX_LISTED_PROBLEMS]}")
    with _transaction() as conn:
        _check_observations(conn, rows)
        inserted = [_record(r) for r in conn.execute(
            insert(YO).returning(*YO.c, sort_by_parameter_order=True), rows)]
        ids = [r["id"] for r in inserted]
        record_id = f"{ids[0]}-{ids[-1]}"
        audit_id = _audit(conn, body, "import", "yield_observations", record_id, None,
                          {"count": len(inserted), "rows": inserted})
    return {"action": "import", "table": "yield_observations", "record_id": record_id,
            "audit_id": audit_id, "count": len(inserted), "ids": ids}


@router.put("/yields/{observation_id}", response_model=AdminWriteResult,
            summary="Edit a yield observation (active=false leaves it out of training)")
def update_yield_observation(observation_id: int, body: YieldObservationWrite):
    values = body.observation.model_dump(mode="json")
    with _transaction() as conn:
        before = _record(_locked(conn, YO, observation_id, "yield observation"))
        _check_observations(conn, [values])
        after = _record(conn.execute(update(YO).where(YO.c.id == observation_id)
                                     .values(**values, updated_at=func.now())
                                     .returning(*YO.c)).one())
        audit_id = _audit(conn, body, "update", "yield_observations", observation_id, before, after)
    return _result("update", "yield_observations", observation_id, audit_id, after)


@router.delete("/yields/{observation_id}", response_model=AdminWriteResult,
               summary="Delete a yield observation (the audit log keeps it)")
def delete_yield_observation(observation_id: int, body: AdminRequest):
    with _transaction() as conn:
        before = _record(_locked(conn, YO, observation_id, "yield observation"))
        conn.execute(delete(YO).where(YO.c.id == observation_id))
        audit_id = _audit(conn, body, "delete", "yield_observations", observation_id, before, None)
    return _result("delete", "yield_observations", observation_id, audit_id, None)


# --------------------------------------------------------------------------- #
# Market prices
# --------------------------------------------------------------------------- #

@router.get("/prices", summary="List market prices")
def list_market_prices(
    crop_id: str | None = None,
    province: str | None = Query(None, description="A province, or 'national'."),
    limit: int = Query(200, ge=1, le=1000),
    offset: int = Query(0, ge=0),
):
    conditions = _province_filter(MP.c.province, province)
    if crop_id:
        conditions.append(MP.c.crop_id == crop_id)
    order = [MP.c.crop_id, MP.c.province.nulls_first(), MP.c.effective_from.desc(), MP.c.id]
    with get_engine().connect() as conn:
        return _page(conn, MP, conditions, order, limit, offset)


@router.post("/prices", status_code=201, response_model=AdminWriteResult,
             summary="Add a market price")
def create_market_price(body: MarketPriceWrite):
    values = body.price.model_dump(mode="json")
    with _transaction() as conn:
        _require_crops(conn, {values["crop_id"]})
        after = _record(conn.execute(insert(MP).values(**values).returning(*MP.c)).one())
        audit_id = _audit(conn, body, "create", "market_prices", after["id"], None, after)
    return _result("create", "market_prices", after["id"], audit_id, after)


@router.post("/prices/import-amis", response_model=AmisImportResult,
             summary="Fetch today's Punjab mandi prices from AMIS.pk and derive market prices")
def import_amis_prices(body: AdminRequest):
    # Fetched before the transaction opens: AMIS can take a minute, and no lock is held meanwhile.
    pages, failures = amis.fetch_commodities(amis.all_commodity_ids())
    if not pages:
        raise HTTPException(502, "AMIS.pk could not be read: "
                                 + "; ".join(list(failures.values())[:3]))
    with _transaction() as conn:
        return prices.import_pages(conn, pages, failures, body.admin_user_id)


@router.put("/prices/{price_id}", response_model=AdminWriteResult, summary="Edit a market price")
def update_market_price(price_id: int, body: MarketPriceWrite):
    values = body.price.model_dump(mode="json")
    with _transaction() as conn:
        before = _record(_locked(conn, MP, price_id, "market price"))
        _require_crops(conn, {values["crop_id"]})
        after = _record(conn.execute(update(MP).where(MP.c.id == price_id)
                                     .values(**values, updated_at=func.now())
                                     .returning(*MP.c)).one())
        audit_id = _audit(conn, body, "update", "market_prices", price_id, before, after)
    return _result("update", "market_prices", price_id, audit_id, after)


@router.delete("/prices/{price_id}", response_model=AdminWriteResult,
               summary="Delete a market price")
def delete_market_price(price_id: int, body: AdminRequest):
    with _transaction() as conn:
        before = _record(_locked(conn, MP, price_id, "market price"))
        conn.execute(delete(MP).where(MP.c.id == price_id))
        audit_id = _audit(conn, body, "delete", "market_prices", price_id, before, None)
    return _result("delete", "market_prices", price_id, audit_id, None)


# --------------------------------------------------------------------------- #
# Yield models
# --------------------------------------------------------------------------- #

def _lock_models(conn: Connection) -> None:
    # One train / activate at a time, so two concurrent runs cannot both go active.
    conn.execute(text("LOCK TABLE yield_models IN SHARE ROW EXCLUSIVE MODE"))


@router.get("/models", summary="Trained yield models, newest first (without parameters)")
def list_models():
    with get_engine().connect() as conn:
        return [_model_summary(r) for r in conn.execute(select(YM).order_by(YM.c.id.desc()))]


@router.get("/models/{model_id}", summary="One trained model, with its fitted parameters")
def get_model(model_id: int):
    with get_engine().connect() as conn:
        row = conn.execute(select(YM).where(YM.c.id == model_id)).one_or_none()
    if row is None:
        raise HTTPException(404, f"unknown yield model {model_id}")
    return _record(row)


@router.post("/models", status_code=201, response_model=AdminWriteResult,
             summary="Train a yield model on the active observations")
def train_model(body: TrainRequest):
    with _transaction() as conn:
        _lock_models(conn)
        observations = [
            yield_model.Observation(r.crop_id, r.province, r.district_name, r.year,
                                    r.yield_kg_per_acre)
            for r in conn.execute(select(YO).where(YO.c.active))]
        if not observations:
            raise HTTPException(422, "there are no active yield observations to train on")
        params, metrics = yield_model.train(observations)

        previous = conn.scalar(select(YM.c.id).where(YM.c.is_active))
        values = {"algorithm": yield_model.ALGORITHM, "params": params, "metrics": metrics,
                  "training_rows": len(observations), "trained_by": body.admin_user_id,
                  "notes": body.notes}
        if body.activate:
            conn.execute(update(YM).where(YM.c.is_active).values(is_active=False))
            values.update(is_active=True, activated_at=func.now())
        row = conn.execute(insert(YM).values(**values).returning(*YM.c)).one()
        audit_id = _audit(conn, body, "train", "yield_models", row.id,
                          {"active_model_id": previous}, _record(row))
    return _result("train", "yield_models", row.id, audit_id, _model_summary(row))


@router.post("/models/{model_id}/activate", response_model=AdminWriteResult,
             summary="Make a trained model the one /recommend uses (e.g. roll back)")
def activate_model(model_id: int, body: AdminRequest):
    with _transaction() as conn:
        _lock_models(conn)
        if conn.scalar(select(YM.c.id).where(YM.c.id == model_id)) is None:
            raise HTTPException(404, f"unknown yield model {model_id}")
        previous = conn.scalar(select(YM.c.id).where(YM.c.is_active))
        if previous != model_id:
            conn.execute(update(YM).where(YM.c.is_active).values(is_active=False))
            conn.execute(update(YM).where(YM.c.id == model_id)
                         .values(is_active=True, activated_at=func.now()))
        row = conn.execute(select(YM).where(YM.c.id == model_id)).one()
        audit_id = _audit(conn, body, "activate", "yield_models", model_id,
                          {"active_model_id": previous}, {"active_model_id": model_id})
    return _result("activate", "yield_models", model_id, audit_id, _model_summary(row))
