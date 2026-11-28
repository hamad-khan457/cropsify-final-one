"""Market prices as the recommendation pipeline sees them, and the mandi quotes behind them.

Read-only. Prices are written by an admin (/admin/training/prices) or by the AMIS
import (/admin/training/prices/import-amis); nothing here can change one.
"""
from __future__ import annotations

from datetime import date

from fastapi import APIRouter, Depends, HTTPException, Query

from app.data_loader import Store, get_store
from app.db import get_engine
from app.models import Province
from app.models_prices import MandiQuotes, PriceBoard, PriceHistory
from app.services import amis
from app.services import prices as svc

router = APIRouter(prefix="/prices", tags=["prices"])


def _known(store: Store, crop_id: str) -> None:
    if crop_id not in store.crops:
        raise HTTPException(404, f"unknown crop '{crop_id}'")


@router.get("", response_model=PriceBoard,
            summary="The price in force for every crop, with where it came from")
def price_board(
    province: Province | None = Query(None, description="Omit for national figures only."),
    store: Store = Depends(get_store),
):
    today = amis.today_pkt()
    name = province.value if province else None
    with get_engine().connect() as conn:
        rows = svc.board(conn, store.crops, name, today)
    return {"province": name, "as_of": today, "prices": rows}


@router.get("/{crop_id}/history", response_model=PriceHistory,
            summary="Daily mandi prices and price changes for one crop")
def price_history(
    crop_id: str,
    province: Province | None = Query(None),
    days: int = Query(90, ge=1, le=730),
    store: Store = Depends(get_store),
):
    _known(store, crop_id)
    with get_engine().connect() as conn:
        return svc.history(conn, crop_id, province.value if province else None, days,
                           amis.today_pkt())


@router.get("/{crop_id}/markets", response_model=MandiQuotes,
            summary="Each Punjab mandi's quote for one crop on one day (default: the latest)")
def mandi_quotes(crop_id: str, on: date | None = Query(None), store: Store = Depends(get_store)):
    _known(store, crop_id)
    with get_engine().connect() as conn:
        return svc.markets(conn, crop_id, on)
