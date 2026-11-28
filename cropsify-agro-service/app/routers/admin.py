"""Admin write API for the knowledge base (SRS Module 10 FE-4, NFR-S5).

Only the Node gateway calls these endpoints. It authenticates the admin user and
enforces the role, then forwards the request with the shared X-Service-Token;
this service checks that token and records the admin_user_id from the body.

Every write is one transaction that applies the change, closes off the previous
version (crop_calendar.valid_to directly; crops via the crops_history trigger)
and appends a kb_audit row holding the before and after records.

Reads are served from a cached Store: a write shows up once the cache is
re-read, after CACHE_TTL_SECONDS or at once via POST /admin/reload. The cache is
per process - with several workers or replicas, call reload on each, or wait
out the TTL.
"""
from __future__ import annotations

import hmac
import logging
from collections import defaultdict
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import date, datetime
from typing import Any

from fastapi import APIRouter, Depends, Header, HTTPException, Query
from sqlalchemy import Table, delete, func, insert, select, update
from sqlalchemy.engine import Connection, Row
from sqlalchemy.exc import IntegrityError

from app import config
from app import tables as t
from app.data_loader import reload_store
from app.db import get_engine
from app.models_write import (AdminRequest, AdminWriteResult, CalendarWrite, CropWrite,
                              DistrictWrite, RotationRuleWrite, ZoneCropsWrite)

log = logging.getLogger(__name__)

CHECK_VIOLATION = "23514"


def require_service_token(x_service_token: str | None = Header(default=None)) -> None:
    expected = config.ADMIN_SERVICE_TOKEN
    supplied = x_service_token or ""
    # No configured token disables the admin API; it never means "accept anything".
    if not expected or not hmac.compare_digest(supplied.encode(), expected.encode()):
        raise HTTPException(401, "missing or invalid X-Service-Token")


router = APIRouter(prefix="/admin", tags=["admin"],
                   dependencies=[Depends(require_service_token)])


@contextmanager
def _transaction() -> Iterator[Connection]:
    """One transaction per write. A constraint PostgreSQL rejects becomes a 4xx."""
    try:
        with get_engine().begin() as conn:
            yield conn
    except IntegrityError as exc:
        diag = getattr(exc.orig, "diag", None)
        message = getattr(diag, "message_primary", None) or str(exc.orig)
        constraint = getattr(diag, "constraint_name", None)
        code = 422 if getattr(exc.orig, "sqlstate", None) == CHECK_VIOLATION else 409
        raise HTTPException(code, f"{message} ({constraint})" if constraint else message) from exc


def _changed_at(conn: Connection) -> datetime:
    # Read after the row lock is held: clock_timestamp() rather than now(), which is
    # the transaction start and could predate a version a concurrent edit just opened.
    return conn.scalar(select(func.clock_timestamp()))


def _record(row: Row | None) -> dict[str, Any] | None:
    if row is None:
        return None
    return {k: v.isoformat() if isinstance(v, date) else v for k, v in row._mapping.items()}


def _audit(conn: Connection, req: AdminRequest, action: str, table: str, record_id: Any,
           before: dict | None, after: dict | None) -> int:
    return conn.scalar(insert(t.kb_audit).values(
        admin_user_id=req.admin_user_id, action=action, table_name=table,
        record_id=str(record_id), before=before, after=after,
    ).returning(t.kb_audit.c.id))


def _result(action: str, table: str, record_id: Any, audit_id: int,
            record: dict | None) -> dict:
    return {"action": action, "table": table, "record_id": str(record_id),
            "audit_id": audit_id, "record": record}


def _require_crop(conn: Connection, crop_id: str) -> None:
    if conn.scalar(select(t.crops.c.id).where(t.crops.c.id == crop_id)) is None:
        raise HTTPException(422, f"unknown crop '{crop_id}'")


# --------------------------------------------------------------------------- #
# Cache
# --------------------------------------------------------------------------- #

@router.post("/reload", summary="Re-read the knowledge base from PostgreSQL now")
def reload_knowledge_base():
    try:
        store = reload_store()
    except Exception as exc:
        log.exception("admin reload failed")
        raise HTTPException(503, f"reload failed ({type(exc).__name__}); "
                                 "still serving the previous load") from exc
    return {"status": "reloaded", "datasets": store.counts(),
            "cache_ttl_seconds": config.CACHE_TTL_SECONDS}


# --------------------------------------------------------------------------- #
# Reads for the admin panel
# --------------------------------------------------------------------------- #

@router.get("/calendar", summary="Current calendar entry versions, flat and with their ids")
def list_calendar_versions(crop_id: str | None = None, province: str | None = None):
    # The public /calendar returns the nested shape without ids; an edit form needs both.
    cal = t.crop_calendar
    stmt = select(cal).where(cal.c.valid_to.is_(None))
    if crop_id:
        stmt = stmt.where(cal.c.crop_id == crop_id)
    if province:
        stmt = stmt.where(func.lower(cal.c.province) == province.casefold())
    with get_engine().connect() as conn:
        rows = conn.execute(stmt.order_by(cal.c.crop_id, cal.c.province, cal.c.lineage_id)).all()
    return [_record(r) for r in rows]


@router.get("/audit", summary="The admin audit log, newest first")
def list_audit(table_name: str | None = None, record_id: str | None = None,
               limit: int = Query(50, ge=1, le=500), offset: int = Query(0, ge=0)):
    audit = t.kb_audit
    conditions = []
    if table_name:
        conditions.append(audit.c.table_name == table_name)
    if record_id:
        conditions.append(audit.c.record_id == record_id)
    with get_engine().connect() as conn:
        total = conn.scalar(select(func.count()).select_from(audit).where(*conditions))
        rows = conn.execute(select(audit).where(*conditions).order_by(audit.c.id.desc())
                            .limit(limit).offset(offset)).all()
    return {"total": total, "limit": limit, "offset": offset, "rows": [_record(r) for r in rows]}


# --------------------------------------------------------------------------- #
# Restore (SRS M10 FE-4): bring back the version an audit entry replaced
# --------------------------------------------------------------------------- #

# The tables whose earlier versions can be put back, and the columns that are the
# record's identity or bookkeeping rather than its content.
RESTORABLE = {
    "crops": {"id"},
    "crop_calendar": {"id", "valid_from", "valid_to", "lineage_id"},
    "rotation_rules": {"id", "created_at", "updated_at"},
}


def _content(table: Table, record: dict, skip: set[str]) -> dict:
    return {k: v for k, v in record.items() if k in table.c and k not in skip}


@router.post("/audit/{audit_id}/restore", response_model=AdminWriteResult,
             summary="Restore the version an audit entry replaced (a new version, audited)")
def restore_from_audit(audit_id: int, body: AdminRequest):
    """Re-apply the record an update or delete replaced, as the current version.

    Nothing is rolled back or deleted: a crop is edited back (the crops_history
    trigger keeps the version it replaces), a calendar entry gets a new version in
    its lineage, a rotation rule is edited or re-added for its pair of crops. The
    restore is itself an audit entry (action 'restore'), so it can be undone the
    same way.
    """
    audit = t.kb_audit
    with _transaction() as conn:
        entry = conn.execute(select(audit).where(audit.c.id == audit_id)).one_or_none()
        if entry is None:
            raise HTTPException(404, f"unknown audit entry {audit_id}")
        table_name = entry.table_name
        if table_name not in RESTORABLE:
            raise HTTPException(422, f"{table_name} versions cannot be restored here; edit the record instead")
        if not entry.before:
            raise HTTPException(422, "this entry created the record, so there is no earlier version to restore")
        old = dict(entry.before)
        skip = RESTORABLE[table_name]

        if table_name == "crops":
            crops = t.crops
            current = conn.execute(select(crops).where(crops.c.id == old["id"]).with_for_update()).one_or_none()
            values = _content(crops, old, skip)
            if current is not None:
                after = _record(conn.execute(update(crops).where(crops.c.id == old["id"])
                                             .values(**values).returning(*crops.c)).one())
            else:
                after = _record(conn.execute(insert(crops).values(id=old["id"], **values)
                                             .returning(*crops.c)).one())
            record_id = old["id"]

        elif table_name == "crop_calendar":
            cal = t.crop_calendar
            lineage = old["lineage_id"]
            _require_crop(conn, old["crop_id"])
            current = conn.execute(select(cal).where(cal.c.lineage_id == lineage, cal.c.valid_to.is_(None))
                                   .with_for_update()).one_or_none()
            changed_at = _changed_at(conn)   # one instant closes the current and opens the restored
            if current is not None:
                conn.execute(update(cal).where(cal.c.id == current.id).values(valid_to=changed_at))
            after = _record(conn.execute(insert(cal).values(**_content(cal, old, skip), lineage_id=lineage,
                                                            valid_from=changed_at)
                                         .returning(*cal.c)).one())
            record_id = lineage

        else:   # rotation_rules: ids are generated, so the rule is found by its pair of crops
            rr = t.rotation_rules
            _require_crop(conn, old["previous_crop_id"])
            _require_crop(conn, old["next_crop_id"])
            current = conn.execute(select(rr).where(rr.c.previous_crop_id == old["previous_crop_id"],
                                                    rr.c.next_crop_id == old["next_crop_id"])
                                   .with_for_update()).one_or_none()
            values = _content(rr, old, skip)
            if current is not None:
                after = _record(conn.execute(update(rr).where(rr.c.id == current.id)
                                             .values(**values, updated_at=func.now()).returning(*rr.c)).one())
            else:
                after = _record(conn.execute(insert(rr).values(**values).returning(*rr.c)).one())
            record_id = after["id"]

        new_audit = _audit(conn, body, "restore", table_name, record_id, _record(current), after)
    return _result("restore", table_name, record_id, new_audit, after)


# --------------------------------------------------------------------------- #
# Crops
# --------------------------------------------------------------------------- #

def _locked_crop(conn: Connection, crop_id: str) -> Row:
    row = conn.execute(select(t.crops).where(t.crops.c.id == crop_id).with_for_update()).one_or_none()
    if row is None:
        raise HTTPException(404, f"unknown crop '{crop_id}'")
    return row


@router.post("/crops", status_code=201, response_model=AdminWriteResult,
             summary="Create a crop")
def create_crop(body: CropWrite):
    crop = body.crop.model_dump(mode="json")
    if crop["active"] is None:
        del crop["active"]   # new crops are active by default
    with _transaction() as conn:
        if conn.scalar(select(t.crops.c.id).where(t.crops.c.id == crop["id"])) is not None:
            raise HTTPException(409, f"crop '{crop['id']}' already exists; use PUT to edit it")
        after = _record(conn.execute(insert(t.crops).values(**crop).returning(*t.crops.c)).one())
        audit_id = _audit(conn, body, "create", "crops", crop["id"], None, after)
    return _result("create", "crops", crop["id"], audit_id, after)


@router.put("/crops/{crop_id}", response_model=AdminWriteResult,
            summary="Edit a crop, or retire / reactivate it with `active`")
def update_crop(crop_id: str, body: CropWrite):
    if body.crop.id != crop_id:
        raise HTTPException(422, f"crop ids are permanent: body id '{body.crop.id}' "
                                 f"does not match '{crop_id}'")
    changes = body.crop.model_dump(mode="json", exclude={"id"})
    if changes["active"] is None:
        del changes["active"]   # omitted: keep the crop's current state
    with _transaction() as conn:
        before = _record(_locked_crop(conn, crop_id))
        # The crops_history trigger keeps the outgoing version.
        after = _record(conn.execute(update(t.crops).where(t.crops.c.id == crop_id)
                                     .values(**changes).returning(*t.crops.c)).one())
        audit_id = _audit(conn, body, "update", "crops", crop_id, before, after)
    return _result("update", "crops", crop_id, audit_id, after)


@router.delete("/crops/{crop_id}", response_model=AdminWriteResult, summary="Delete a crop")
def delete_crop(crop_id: str, body: AdminRequest):
    with _transaction() as conn:
        before = _record(_locked_crop(conn, crop_id))
        references = {
            "zone crop list(s)": conn.scalar(select(func.count()).select_from(t.zone_crops)
                                             .where(t.zone_crops.c.crop_id == crop_id)),
            "calendar entry version(s)": conn.scalar(select(func.count()).select_from(t.crop_calendar)
                                                     .where(t.crop_calendar.c.crop_id == crop_id)),
        }
        if blocking := {what: n for what, n in references.items() if n}:
            raise HTTPException(409, f"crop '{crop_id}' is still referenced by "
                                     + ", ".join(f"{n} {what}" for what, n in blocking.items())
                                     + "; calendar history keeps a crop id referenced permanently "
                                       "- retire it instead (PUT with active=false)")
        conn.execute(delete(t.crops).where(t.crops.c.id == crop_id))
        audit_id = _audit(conn, body, "delete", "crops", crop_id, before, None)
    return _result("delete", "crops", crop_id, audit_id, None)


# --------------------------------------------------------------------------- #
# Calendar - every edit closes the current version and opens a new one
# --------------------------------------------------------------------------- #

def _locked_current_calendar_version(conn: Connection, entry_id: int) -> Row:
    cal = t.crop_calendar
    row = conn.execute(select(cal).where(cal.c.id == entry_id).with_for_update()).one_or_none()
    if row is None:
        raise HTTPException(404, f"unknown calendar entry {entry_id}")
    if row.valid_to is not None:
        current = conn.scalar(select(cal.c.id).where(cal.c.lineage_id == row.lineage_id,
                                                     cal.c.valid_to.is_(None)))
        hint = f"the current version is {current}" if current else "the entry has been deleted"
        raise HTTPException(409, f"calendar entry {entry_id} is not the current version; {hint}")
    return row


@router.post("/calendar", status_code=201, response_model=AdminWriteResult,
             summary="Create a calendar entry")
def create_calendar_entry(body: CalendarWrite):
    entry = body.entry.model_dump(mode="json")
    with _transaction() as conn:
        _require_crop(conn, entry["crop_id"])
        after = _record(conn.execute(insert(t.crop_calendar)
                                     .values(**entry, valid_from=_changed_at(conn))
                                     .returning(*t.crop_calendar.c)).one())
        audit_id = _audit(conn, body, "create", "crop_calendar", after["lineage_id"], None, after)
    return _result("create", "crop_calendar", after["lineage_id"], audit_id, after)


@router.put("/calendar/{entry_id}", response_model=AdminWriteResult,
            summary="Edit a calendar entry (creates a new version)")
def update_calendar_entry(entry_id: int, body: CalendarWrite):
    entry = body.entry.model_dump(mode="json")
    cal = t.crop_calendar
    with _transaction() as conn:
        current = _locked_current_calendar_version(conn, entry_id)
        if entry["crop_id"] != current.crop_id:
            raise HTTPException(422, "a calendar entry cannot move to another crop; "
                                     "create a new entry instead")
        changed_at = _changed_at(conn)   # one instant closes the old version and opens the new
        conn.execute(update(cal).where(cal.c.id == entry_id).values(valid_to=changed_at))
        after = _record(conn.execute(insert(cal)
                                     .values(**entry, lineage_id=current.lineage_id,
                                             valid_from=changed_at)
                                     .returning(*cal.c)).one())
        audit_id = _audit(conn, body, "update", "crop_calendar", current.lineage_id,
                          _record(current), after)
    return _result("update", "crop_calendar", current.lineage_id, audit_id, after)


@router.delete("/calendar/{entry_id}", response_model=AdminWriteResult,
               summary="Retire a calendar entry (its history is kept)")
def delete_calendar_entry(entry_id: int, body: AdminRequest):
    cal = t.crop_calendar
    with _transaction() as conn:
        current = _locked_current_calendar_version(conn, entry_id)
        conn.execute(update(cal).where(cal.c.id == entry_id).values(valid_to=_changed_at(conn)))
        audit_id = _audit(conn, body, "delete", "crop_calendar", current.lineage_id,
                          _record(current), None)
    return _result("delete", "crop_calendar", current.lineage_id, audit_id, None)


# --------------------------------------------------------------------------- #
# Zone crop lists
# --------------------------------------------------------------------------- #

def _locked_zone_layer(conn: Connection, zone_id: str) -> str:
    # zone_crops.zone_id has no foreign key (it points into one of two tables),
    # so the zone is checked - and locked - here.
    for layer, table in (("national", t.national_zones), ("punjab", t.punjab_zones)):
        if conn.scalar(select(table.c.id).where(table.c.id == zone_id).with_for_update()) is not None:
            return layer
    raise HTTPException(404, f"unknown zone '{zone_id}'")


def _zone_crop_lists(conn: Connection, layer: str, zone_id: str) -> dict:
    zc = t.zone_crops
    rows = conn.execute(select(zc).where(zc.c.zone_layer == layer, zc.c.zone_id == zone_id)
                        .order_by(zc.c.position, zc.c.crop_id)).all()
    dominant = sorted((r for r in rows if r.is_dominant), key=lambda r: r.dominant_position)
    return {"zone_id": zone_id, "zone_layer": layer,
            "suitable_crops": [r.crop_id for r in rows],
            "dominant_crops": [r.crop_id for r in dominant]}


@router.put("/zones/{zone_id}/crops", response_model=AdminWriteResult,
            summary="Replace a zone's crop list")
def replace_zone_crops(zone_id: str, body: ZoneCropsWrite):
    wanted = body.crops
    zc = t.zone_crops
    with _transaction() as conn:
        layer = _locked_zone_layer(conn, zone_id)
        known = set(conn.scalars(select(t.crops.c.id).where(t.crops.c.id.in_(wanted.suitable_crops))))
        if unknown := [c for c in wanted.suitable_crops if c not in known]:
            raise HTTPException(422, f"unknown crop(s): {', '.join(unknown)}")
        before = _zone_crop_lists(conn, layer, zone_id)
        conn.execute(delete(zc).where(zc.c.zone_layer == layer, zc.c.zone_id == zone_id))
        if wanted.suitable_crops:
            conn.execute(insert(zc), [
                {"zone_id": zone_id, "zone_layer": layer, "crop_id": crop_id,
                 "is_dominant": crop_id in wanted.dominant_crops, "position": position,
                 "dominant_position": (wanted.dominant_crops.index(crop_id)
                                       if crop_id in wanted.dominant_crops else None)}
                for position, crop_id in enumerate(wanted.suitable_crops)])
        after = _zone_crop_lists(conn, layer, zone_id)
        audit_id = _audit(conn, body, "update", "zone_crops", zone_id, before, after)
    return _result("update", "zone_crops", zone_id, audit_id, after)


# --------------------------------------------------------------------------- #
# Districts
# --------------------------------------------------------------------------- #

def _require_zones(conn: Connection, layer: str, table: Table, zone_ids: list[str]) -> None:
    known = set(conn.scalars(select(table.c.id).where(table.c.id.in_(zone_ids))))
    if unknown := [z for z in zone_ids if z not in known]:
        raise HTTPException(422, f"not {layer} zones: {', '.join(unknown)}")


def _district_record(conn: Connection, name: str) -> dict | None:
    row = conn.execute(select(t.districts).where(t.districts.c.name == name)).one_or_none()
    if row is None:
        return None
    zd = t.zone_districts
    national = conn.scalars(
        select(t.national_zones.c.id)
        .join(zd, (zd.c.zone_id == t.national_zones.c.id) & (zd.c.zone_layer == "national"))
        .where(zd.c.district_name == name).order_by(t.national_zones.c.number)).all()
    punjab = conn.execute(
        select(t.punjab_zones.c.id, t.punjab_zones.c.parent_national_zone)
        .join(zd, (zd.c.zone_id == t.punjab_zones.c.id) & (zd.c.zone_layer == "punjab"))
        .where(zd.c.district_name == name).order_by(t.punjab_zones.c.number)).all()
    # What the loader will resolve: a Punjab sub-zone also places the district in its parent.
    resolved = list(national)
    for zone in punjab:
        if zone.parent_national_zone not in resolved:
            resolved.append(zone.parent_national_zone)
    return {**_record(row), "national_zones": list(national),
            "punjab_zones": [zone.id for zone in punjab], "resolved_national_zones": resolved}


@router.put("/districts/{name}", response_model=AdminWriteResult,
            summary="Reassign a district's zones (creates the district if needed)")
def upsert_district(name: str, body: DistrictWrite):
    d = body.district
    zd = t.zone_districts
    with _transaction() as conn:
        # The loader looks districts up case-insensitively, so names must not collide that way.
        clash = conn.scalar(select(t.districts.c.name).where(
            func.lower(t.districts.c.name) == name.lower(), t.districts.c.name != name))
        if clash:
            raise HTTPException(409, f"district '{clash}' already exists; "
                                     "district names are matched case-insensitively")
        existing = conn.execute(select(t.districts).where(t.districts.c.name == name)
                                .with_for_update()).one_or_none()
        _require_zones(conn, "national", t.national_zones, d.national_zones)
        _require_zones(conn, "punjab", t.punjab_zones, d.punjab_zones)
        before = _district_record(conn, name)

        if existing is None:
            if missing := [f for f in ("province", "lat", "lon") if getattr(d, f) is None]:
                raise HTTPException(422, f"district '{name}' does not exist; "
                                         f"creating it requires {', '.join(missing)}")
            conn.execute(insert(t.districts).values(name=name, province=d.province,
                                                    lat=d.lat, lon=d.lon))
            action = "create"
        else:
            if details := {f: getattr(d, f) for f in ("province", "lat", "lon")
                           if getattr(d, f) is not None}:
                conn.execute(update(t.districts).where(t.districts.c.name == name).values(**details))
            action = "update"

        wanted = ([("national", z) for z in d.national_zones]
                  + [("punjab", z) for z in d.punjab_zones])
        current = {(r.zone_layer, r.zone_id) for r in conn.execute(
            select(zd.c.zone_layer, zd.c.zone_id).where(zd.c.district_name == name))}
        for layer, zone_id in current - set(wanted):
            conn.execute(delete(zd).where(zd.c.district_name == name, zd.c.zone_layer == layer,
                                          zd.c.zone_id == zone_id))
        for layer, zone_id in wanted:
            if (layer, zone_id) in current:
                continue   # keeps its place in that zone's district list
            position = conn.scalar(select(func.coalesce(func.max(zd.c.position) + 1, 0))
                                   .where(zd.c.zone_layer == layer, zd.c.zone_id == zone_id))
            conn.execute(insert(zd).values(zone_id=zone_id, zone_layer=layer,
                                           district_name=name, position=position))

        after = _district_record(conn, name)
        audit_id = _audit(conn, body, action, "districts", name, before, after)
    return _result(action, "districts", name, audit_id, after)


@router.get("/zones/coverage", summary="Per zone, the active crops its crop list leaves out")
def zone_coverage():
    # A crop can only be recommended in a zone that lists it; this makes the gaps visible.
    with get_engine().connect() as conn:
        active = conn.execute(select(t.crops.c.id).where(t.crops.c.active)
                              .order_by(t.crops.c.id)).scalars().all()
        listed: dict[tuple[str, str], set[str]] = defaultdict(set)
        for r in conn.execute(select(t.zone_crops.c.zone_layer, t.zone_crops.c.zone_id,
                                     t.zone_crops.c.crop_id)):
            listed[(r.zone_layer, r.zone_id)].add(r.crop_id)
        zones = [("national", z) for z in conn.execute(
            select(t.national_zones.c.id, t.national_zones.c.name).order_by(t.national_zones.c.number))]
        zones += [("punjab", z) for z in conn.execute(
            select(t.punjab_zones.c.id, t.punjab_zones.c.name).order_by(t.punjab_zones.c.number))]
    return [{"zone_id": z.id, "zone_name": z.name, "zone_layer": layer,
             "active_crops": len(active),
             "listed_crops": sum(crop_id in listed[(layer, z.id)] for crop_id in active),
             "missing_crops": [crop_id for crop_id in active if crop_id not in listed[(layer, z.id)]]}
            for layer, z in zones]


# --------------------------------------------------------------------------- #
# Rotation rules - served after a reload, like the rest of the knowledge base
# --------------------------------------------------------------------------- #

def _locked_rotation_rule(conn: Connection, rule_id: int) -> Row:
    rr = t.rotation_rules
    row = conn.execute(select(rr).where(rr.c.id == rule_id).with_for_update()).one_or_none()
    if row is None:
        raise HTTPException(404, f"unknown rotation rule {rule_id}")
    return row


@router.get("/rotation-rules", summary="Crop rotation rules")
def list_rotation_rules(previous_crop_id: str | None = None, next_crop_id: str | None = None,
                        verdict: str | None = None):
    rr = t.rotation_rules
    stmt = select(rr)
    if previous_crop_id:
        stmt = stmt.where(rr.c.previous_crop_id == previous_crop_id)
    if next_crop_id:
        stmt = stmt.where(rr.c.next_crop_id == next_crop_id)
    if verdict:
        stmt = stmt.where(rr.c.verdict == verdict)
    with get_engine().connect() as conn:
        rows = conn.execute(stmt.order_by(rr.c.previous_crop_id, rr.c.next_crop_id)).all()
    return [_record(r) for r in rows]


@router.post("/rotation-rules", status_code=201, response_model=AdminWriteResult,
             summary="Add a rotation rule")
def create_rotation_rule(body: RotationRuleWrite):
    rule = body.rule.model_dump()
    rr = t.rotation_rules
    with _transaction() as conn:
        _require_crop(conn, rule["previous_crop_id"])
        _require_crop(conn, rule["next_crop_id"])
        after = _record(conn.execute(insert(rr).values(**rule).returning(*rr.c)).one())
        audit_id = _audit(conn, body, "create", "rotation_rules", after["id"], None, after)
    return _result("create", "rotation_rules", after["id"], audit_id, after)


@router.put("/rotation-rules/{rule_id}", response_model=AdminWriteResult,
            summary="Edit a rotation rule")
def update_rotation_rule(rule_id: int, body: RotationRuleWrite):
    rule = body.rule.model_dump()
    rr = t.rotation_rules
    with _transaction() as conn:
        before = _record(_locked_rotation_rule(conn, rule_id))
        _require_crop(conn, rule["previous_crop_id"])
        _require_crop(conn, rule["next_crop_id"])
        after = _record(conn.execute(update(rr).where(rr.c.id == rule_id)
                                     .values(**rule, updated_at=func.now()).returning(*rr.c)).one())
        audit_id = _audit(conn, body, "update", "rotation_rules", rule_id, before, after)
    return _result("update", "rotation_rules", rule_id, audit_id, after)


@router.delete("/rotation-rules/{rule_id}", response_model=AdminWriteResult,
               summary="Delete a rotation rule")
def delete_rotation_rule(rule_id: int, body: AdminRequest):
    rr = t.rotation_rules
    with _transaction() as conn:
        before = _record(_locked_rotation_rule(conn, rule_id))
        conn.execute(delete(rr).where(rr.c.id == rule_id))
        audit_id = _audit(conn, body, "delete", "rotation_rules", rule_id, before, None)
    return _result("delete", "rotation_rules", rule_id, audit_id, None)
