"""The recommendation endpoint: the whole crop planner pipeline in one call.

Called only by the Node gateway, which authenticates the user and allows the
landowner role alone; it forwards the parcel with X-Service-Token matching
RECOMMEND_SERVICE_TOKEN. That token is separate from the admin token, so the
credential that asks for recommendations can never write the knowledge base.
"""
from __future__ import annotations

import hmac

from fastapi import APIRouter, Depends, Header, HTTPException

from app import config
from app.data_loader import Store, get_store
from app.db import get_engine
from app.models_pipeline import RecommendRequest, RecommendResponse
from app.routers.filter import has_location
from app.services import recommend as pipeline


def require_recommend_token(x_service_token: str | None = Header(default=None)) -> None:
    expected = config.RECOMMEND_SERVICE_TOKEN
    supplied = x_service_token or ""
    # No configured token disables the endpoint; it never means "accept anything".
    if not expected or not hmac.compare_digest(supplied.encode(), expected.encode()):
        raise HTTPException(401, "missing or invalid X-Service-Token")


router = APIRouter(tags=["recommend"], dependencies=[Depends(require_recommend_token)])


@router.post("/recommend", response_model=RecommendResponse,
             summary="Recommend crops for a parcel: feasibility, yield, economics, ranking")
def recommend(req: RecommendRequest, store: Store = Depends(get_store)):
    if not has_location(req):
        raise HTTPException(422, "supply one of: district, zone_id, boundary, or lat+lon")
    try:
        with get_engine().connect() as conn:
            return pipeline.run(store, conn, req)
    except LookupError as exc:
        raise HTTPException(404, str(exc)) from exc
