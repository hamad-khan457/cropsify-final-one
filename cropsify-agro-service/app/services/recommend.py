"""The crop recommendation pipeline: parcel in, the best crops to plant out.

  stage 1  feasibility screen  app/services/filters.py - zone (the Punjab sub-zone where
                               there is one, else the national zone), season and sowing
                               window, soil, water, rotation -> scored shortlist
  stage 2  expected yield      app/services/district_yield.py, for the crop's next harvest
                               year: the wheat model (trend x ratio) for wheat in a district
                               with 5+ harvests, else the 4-year district -> province ->
                               national average of the official yields; the trained
                               hierarchical model (yield_model.py) only when a crop has
                               no yields at all. Cut by the FAO-33 water-stress response
                               when the parcel cannot get the crop's minimum water:
                                   Ya / Ym = 1 - Ky (1 - ETa / ETm)
  stage 3  economics           market_prices: yield x price per 40 kg - input cost per acre,
                               x the parcel's area; P10..P90 give the revenue range
  stage 4  ranking             w x suitability + (1 - w) x profit / best profit on the shortlist

A crop the pipeline cannot cost - no trained yield for it, no current price - is
still returned, after every fully costed crop, with `missing` saying what to add.
"""
from __future__ import annotations

from datetime import date, datetime, timezone

from sqlalchemy.engine import Connection

from app.data_loader import Store
from app.models import FilterRequest
from app.services import calendar as cal
from app.services import district_yield, economics, filters, wheat_model, wheat_weather, yield_model
from app.services import prices as price_status

MAUND_KG = 40.0
LOW_EVIDENCE_ROWS = 3
PLACEHOLDER_SOURCE = "Placeholder seed value"
ECONOMICS_LABELS = {
    "gross_revenue": "revenue before costs",
    "input_cost": "input cost (excluding land rent)",
    "profit": "profit = revenue before costs - input cost",
}

STAGES = [
    "feasibility screen (agro-ecological zone, soil, water, calendar)",
    "yield (wheat model for wheat with 5+ district harvests, else the 4-year district, "
    "province or national average of official yields)",
    "economics (current market price and input cost, times the parcel area)",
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


def _default_estimate(model: dict | None, crop_id: str, *, province: str | None,
                      district: str | None, year: int) -> dict | None:
    """The fallback for a crop with no official yields at all.

    The figure is read from the admin-trained parameters, which for such a crop
    hold only the starter data's indicative value - not a prediction and not an
    official statistic - so it is labelled a default estimate, never model output.
    """
    if model is None:
        return None
    predicted = yield_model.predict(model["params"], crop_id, province=province,
                                    district=district, year=year)
    if predicted is None:
        return None
    return {**predicted, "method": "default_estimate", "basis": "default", "p10": None,
            "p90": None, "range_basis": None, "years_used": [], "slope": None,
            "sources": [], "wheat_model": None, "harvest_year": year,
            "notes": ["no official district data for this crop: this is a default estimate "
                      "(the starter data's indicative figure), not a model prediction or an "
                      "official statistic - treat it as a placeholder"]}


def _yield_estimate(found: dict, crop: dict, *, available_water_mm: float | None) -> dict:
    """The stage-2 figure with the water-stress cut applied, in the response shape."""
    factor, note = water_stress(crop, available_water_mm)
    base = found["kg_per_acre"]
    kg = round(base * factor, 1)
    notes = list(found["notes"]) + ([note] if note else [])
    if found["observations"]["crop"] < LOW_EVIDENCE_ROWS:
        notes.append(f"the estimate rests on {found['observations']['crop']} yield "
                     "observation(s) of this crop - treat it as indicative")
    scaled = {k: round(found[k] * factor, 1) if found.get(k) is not None else None
              for k in ("p10", "p90")}
    years = found["years_used"]
    return {
        "kg_per_acre": kg, "maunds_per_acre": round(kg / MAUND_KG, 2),
        "base_kg_per_acre": round(base, 1), "water_stress_factor": factor,
        "p10_kg_per_acre": scaled["p10"], "p90_kg_per_acre": scaled["p90"],
        "range_basis": found["range_basis"],
        "method": found["method"],
        "method_label": district_yield.method_label(found["method"], found["wheat_model"]),
        "basis": found["basis"], "harvest_year": found["harvest_year"],
        "years_used": years, "sources": found["sources"],
        "observations": found["observations"],
        "trend_kg_per_acre_per_year": (round(found["slope"], 2) if found.get("slope") is not None
                                       else None),
        "reference_year": years[-1] if years else found.get("reference_year"),
        "wheat_model": found["wheat_model"],
        "notes": notes,
    }


def _economics(estimate: dict, price: dict, area_acres: float | None, today: date) -> dict:
    rate = price["price_pkr_per_40kg"]
    revenue = estimate["kg_per_acre"] / MAUND_KG * rate
    cost = price["input_cost_pkr_per_acre"]
    low, high = estimate.get("p10_kg_per_acre"), estimate.get("p90_kg_per_acre")
    ranged = low is not None and high is not None
    # An AMIS-derived row carries the input cost of the admin row it names in its notes.
    placeholder_cost = (price["source"].startswith(PLACEHOLDER_SOURCE)
                        or f"Input cost from '{PLACEHOLDER_SOURCE}" in (price.get("notes") or ""))
    out = {
        "labels": ECONOMICS_LABELS,
        "input_cost_is_placeholder": placeholder_cost,
        "price_pkr_per_40kg": price["price_pkr_per_40kg"],
        "input_cost_pkr_per_acre": cost,
        "gross_revenue_pkr_per_acre": round(revenue),
        "profit_pkr_per_acre": round(revenue - cost),
        "price_effective_from": price["effective_from"],
        "price_province": price["province"],
        "price_source": price["source"],
        "price_status": price_status.price_status(price, today),
        "revenue_range_pkr_per_acre": ({"p10": round(low / MAUND_KG * rate),
                                        "p90": round(high / MAUND_KG * rate)} if ranged else None),
        "parcel": None,
    }
    if area_acres:
        out["parcel"] = {
            "area_acres": area_acres,
            "production_40kg": round(estimate["kg_per_acre"] / MAUND_KG * area_acres, 1),
            "production_40kg_range": ({"p10": round(low / MAUND_KG * area_acres, 1),
                                       "p90": round(high / MAUND_KG * area_acres, 1)}
                                      if ranged else None),
            "input_cost_pkr": round(cost * area_acres),
            "gross_revenue_pkr": round(revenue * area_acres),
            "gross_revenue_range_pkr": ({"p10": round(low / MAUND_KG * rate * area_acres),
                                         "p90": round(high / MAUND_KG * rate * area_acres)}
                                        if ranged else None),
            "profit_pkr": round((revenue - cost) * area_acres),
        }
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
    crop_ids = [h["crop_id"] for h in hits]
    model = economics.active_model(conn)
    history = district_yield.load_history(conn, crop_ids, district=district, province=province)
    prices = economics.current_prices(conn, crop_ids, province, today)

    candidates = []
    for hit in hits:
        crop = store.crops[hit["crop_id"]]
        missing: list[str] = []
        harvest_year = req.target_year or cal.harvest_year_for(hit["calendar"], today,
                                                               req.sowing_month)
        weather = (wheat_weather.for_season(province, district, harvest_year)
                   if hit["crop_id"] == district_yield.WHEAT else None)
        found = (district_yield.estimate(history.get(hit["crop_id"]), hit["crop_id"], harvest_year,
                                         weather=weather)
                 or _default_estimate(model, hit["crop_id"], province=province,
                                      district=district, year=harvest_year))
        estimate = (_yield_estimate(found, crop, available_water_mm=req.available_water_mm)
                    if found else None)
        if estimate is None:
            missing.append("yield figures for this crop")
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
            "economics": _economics(estimate, price, req.area_acres, today) if estimate and price else None,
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
    placeholder_costs = [c["crop_name"] for c in top
                         if c["economics"] and c["economics"]["input_cost_is_placeholder"]]
    if placeholder_costs:
        warnings.append(f"input cost per acre for {', '.join(placeholder_costs)} is the starter "
                        "data's indicative figure, so profit (revenue before costs - input cost) and "
                        "the ranking that uses it are indicative until an admin enters real costs")
    defaults = [c["crop_name"] for c in top
                if (c["yield_estimate"] or {}).get("method") == "default_estimate"]
    if defaults:
        warnings.append(f"no official district data for {', '.join(defaults)}: its yield is a "
                        "default estimate, not a model prediction")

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
            "wheat_model": wheat_model.status(),
            "prices_as_of": today,
            "target_year": target_year,
            "suitability_weight": w,
            "generated_at": datetime.now(timezone.utc),
        },
    }
