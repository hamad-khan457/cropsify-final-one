"""The crop recommendation pipeline: parcel in, the best crops to plant out.

  stage 1  feasibility screen  app/services/filters.py - zone + parcel -> scored shortlist
  stage 2  expected yield      app/services/yield_model.py, the active trained model,
                               cut by the FAO-33 water-stress response when the parcel
                               cannot get the crop's minimum water:
                                   Ya / Ym = 1 - Ky (1 - ETa / ETm)
  stage 3  economics           market_prices: yield x price per 40 kg - input cost per acre
  stage 4  ranking             w x suitability + (1 - w) x profit / best profit on the shortlist

A crop the pipeline cannot cost - no trained yield for it, no current price - is
still returned, after every fully costed crop, with `missing` saying what to add.
"""
from __future__ import annotations

from datetime import date, datetime, timezone

from sqlalchemy.engine import Connection

from app.data_loader import Store
from app.models import FilterRequest
from app.services import economics, filters, yield_model
from app.services import prices as price_status

MAUND_KG = 40.0
LOW_EVIDENCE_ROWS = 3

STAGES = [
    "feasibility screen (agro-ecological zone, soil, water, calendar)",
    "yield model (trained on the admin-managed yield observations)",
    "economics (current market price and input cost)",
    "ranking (suitability blended with projected profit)",
]


def _filter_request(req, **overrides) -> FilterRequest:
    fields = req.model_dump(include=set(FilterRequest.model_fields))
    fields.update(limit=req.shortlist_size, **overrides)
    return FilterRequest(**fields)


def _shortlist(store: Store, req) -> tuple[dict, list[str]]:
    """Stage 1. A district name the knowledge base does not know falls back to the
    boundary or lat/lon."""
    try:
        return filters.run(store, _filter_request(req)), []
    except LookupError:
        has_point = req.boundary or (req.lat is not None and req.lon is not None)
        if not (req.district and has_point):
            raise
    shortlist = filters.run(store, _filter_request(req, district=None))
    return shortlist, [f"district '{req.district}' is not in the knowledge base; "
                       "the parcel was placed by its coordinates instead"]


def water_stress(crop: dict, available_water_mm: float | None) -> tuple[float, str | None]:
    """FAO-33 relative yield when the water supply is below the crop's minimum need."""
    if available_water_mm is None:
        return 1.0, None
    need = crop["water_requirement_mm"]["min"]
    if available_water_mm >= need:
        return 1.0, None
    ky = crop.get("yield_response_factor_ky") or 1.0
    ratio = available_water_mm / need
    factor = round(max(0.0, 1.0 - ky * (1.0 - ratio)), 3)
    return factor, (f"water supply covers {ratio:.0%} of the crop's minimum need; the FAO-33 "
                    f"yield response (Ky {ky}) puts yield at {factor:.0%} of normal")


def _yield_estimate(model: dict, crop: dict, hit: dict, *, province: str | None,
                    district: str | None, year: int, available_water_mm: float | None) -> dict | None:
    predicted = yield_model.predict(model["params"], hit["crop_id"], province=province,
                                    district=district, year=year)
    if predicted is None:
        return None
    factor, note = water_stress(crop, available_water_mm)
    kg = round(predicted["kg_per_acre"] * factor, 1)
    notes = [note] if note else []
    if predicted["observations"]["crop"] < LOW_EVIDENCE_ROWS:
        notes.append(f"the estimate rests on {predicted['observations']['crop']} yield "
                     "observation(s) of this crop - treat it as indicative")
    return {**predicted, "base_kg_per_acre": predicted["kg_per_acre"], "kg_per_acre": kg,
            "maunds_per_acre": round(kg / MAUND_KG, 2), "water_stress_factor": factor,
            "notes": notes}


def _economics(estimate: dict, price: dict, area_acres: float | None) -> dict:
    revenue = estimate["kg_per_acre"] / MAUND_KG * price["price_pkr_per_40kg"]
    cost = price["input_cost_pkr_per_acre"]
    out = {
        "price_pkr_per_40kg": price["price_pkr_per_40kg"],
        "input_cost_pkr_per_acre": cost,
        "gross_revenue_pkr_per_acre": round(revenue),
        "profit_pkr_per_acre": round(revenue - cost),
        "price_effective_from": price["effective_from"],
        "price_province": price["province"],
        "price_source": price["source"],
        "parcel": None,
    }
    if area_acres:
        out["parcel"] = {"area_acres": area_acres,
                         "input_cost_pkr": round(cost * area_acres),
                         "gross_revenue_pkr": round(revenue * area_acres),
                         "profit_pkr": round((revenue - cost) * area_acres)}
    return out


def _model_info(model: dict | None) -> dict | None:
    if model is None:
        return None
    cv = model["metrics"].get("cross_validation") or {}
    return {"id": model["id"], "algorithm": model["algorithm"], "trained_at": model["trained_at"],
            "training_rows": model["training_rows"],
            "selected_k": model["metrics"].get("selected_k"),
            "cv_mae_kg_per_acre": cv.get("mae_kg_per_acre")}


def run(store: Store, conn: Connection, req, *, today: date | None = None) -> dict:
    today = today or date.today()
    target_year = req.target_year or today.year
    shortlist, warnings = _shortlist(store, req)

    resolution = shortlist["resolution"]
    province = resolution["province"] if resolution else None
    district = resolution["district"] if resolution else None
    if resolution and resolution.get("warning"):
        warnings.append(resolution["warning"])
    warnings.extend(shortlist["warnings"])

    hits = shortlist["results"]
    model = economics.active_model(conn)
    prices = economics.current_prices(conn, [h["crop_id"] for h in hits], province, today)
    if model is None:
        warnings.append("no trained yield model is active - an admin needs to train one; "
                        "crops are ranked on suitability alone")

    candidates = []
    for hit in hits:
        crop = store.crops[hit["crop_id"]]
        missing: list[str] = []
        estimate = None
        if model is None:
            missing.append("an active yield model")
        else:
            estimate = _yield_estimate(model, crop, hit, province=province, district=district,
                                       year=target_year, available_water_mm=req.available_water_mm)
            if estimate is None:
                missing.append("yield observations for this crop")
        price = prices.get(hit["crop_id"])
        if price is None:
            missing.append("a current market price")
        candidates.append({
            "crop_id": hit["crop_id"],
            "crop_name": hit["crop_name"],
            "name_ur": hit["name_ur"],
            "season": hit["season"],
            "suitability": {key: hit[key] for key in ("score", "rating", "zone_id", "zone_name",
                                                      "zone_layer", "reasons", "penalties")},
            "total_growing_period_days": hit["total_growing_period_days"],
            "water_requirement_mm": hit["water_requirement_mm"],
            "calendar": hit["calendar"],
            "yield_estimate": estimate,
            "economics": _economics(estimate, price, req.area_acres) if estimate and price else None,
            "missing": missing,
        })

    # Stage 4. Profit is normalised against the best on this shortlist; a loss counts as 0.
    w = req.suitability_weight
    best_profit = max((c["economics"]["profit_pkr_per_acre"] for c in candidates if c["economics"]),
                      default=0)
    for c in candidates:
        if c["economics"]:
            profit_index = (max(0, c["economics"]["profit_pkr_per_acre"]) / best_profit
                            if best_profit > 0 else 0.0)
            rank_score = w * c["suitability"]["score"] + (1 - w) * profit_index
        else:
            profit_index, rank_score = 0.0, c["suitability"]["score"]
        c["profit_index"] = round(profit_index, 3)
        c["rank_score"] = round(rank_score, 3)
        c["match_percent"] = round(100 * rank_score)

    candidates.sort(key=lambda c: (c["economics"] is None, -c["rank_score"],
                                   -(c["economics"] or {}).get("profit_pkr_per_acre", 0),
                                   c["crop_name"]))
    top = [{"rank": i, **c} for i, c in enumerate(candidates[:req.limit], start=1)]
    if hits and not any(c["economics"] for c in top):
        warnings.append("none of the recommended crops could be costed - see `missing` on each")
    doubtful = [c["crop_name"] for c in top if c["economics"] and price_status.price_status(
        prices[c["crop_id"]], today) in ("placeholder", "stale")]
    if doubtful:
        warnings.append(f"profit for {', '.join(doubtful)} is costed at a placeholder or out-of-date "
                        "market price - treat it as indicative, not as a market figure")

    return {
        "resolution": resolution,
        "applied_filters": req.model_dump(exclude_none=True),
        "shortlist_count": len(hits),
        "count": len(top),
        "recommendations": top,
        "excluded": shortlist["excluded"],
        "zone_selection": shortlist["zone_selection"],
        "water_basis": shortlist["water_basis"],
        "warnings": warnings,
        "pipeline": {
            "stages": STAGES,
            "yield_model": _model_info(model),
            "prices_as_of": today,
            "target_year": target_year,
            "suitability_weight": w,
            "generated_at": datetime.now(timezone.utc),
        },
    }
