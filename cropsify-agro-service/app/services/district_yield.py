"""Stage 2 of the crop planner: expected yield per acre, from official district yields.

  wheat, district with 5+ harvests  the wheat model (app/services/wheat_model.py):
                                    trend x ratio, with a P10..P90 range
  any other case                    the average of the latest 4 harvests, at the finest
                                    level that has them: district (2+ harvests), then
                                    province, then national

The yields are the yield_observations rows - official MNFSR / Punjab CRS district
figures loaded by scripts/import_district_yields.py, with province and national
rows computed as total production over total area - plus anything an admin adds.
Only harvests before the target year count: the estimate is what the coming
harvest should bring, from the ones already in.

Read per request, like the prices: an admin's correction is live at once.
"""
from __future__ import annotations

from collections import defaultdict
from collections.abc import Mapping, Sequence

from sqlalchemy import and_, or_, select
from sqlalchemy.engine import Connection

from app import tables as t
from app.services import wheat_model

WHEAT = "wheat"
AVERAGE_YEARS = 4          # the 4-year average the dataset publishes
MIN_DISTRICT_YEARS = 2     # fewer than this and the district falls back to its province
LEVELS = ("district", "province", "national")

# What each method is, in the words the response uses. Only a figure the wheat
# model actually computed is called model output: in trend_only mode its weather
# ratio is not applied, so the label says "district trend".
METHODS = {
    "wheat_model": "wheat model: district trend x weather ratio",
    "district_avg_4yr": "average of the district's latest harvests",
    "province_avg_4yr": "average of the province's latest harvests",
    "national_avg_4yr": "average of Pakistan's latest harvests",
    "default_estimate": "default estimate (no official district data)",
}
TREND_ONLY_LABEL = ("district trend (wheat model's weather ratio not applied - "
                    "no Pakistani weather yet)")
CALIBRATED_LABEL = ("district trend, bias-corrected (weather model tested: trend more "
                    "accurate for Pakistan)")


def method_label(method: str, wheat_run: Mapping | None = None) -> str:
    run = wheat_run or {}
    if method == "wheat_model" and run.get("mode") == "trend_only":
        return CALIBRATED_LABEL if run.get("calibration") else TREND_ONLY_LABEL
    return METHODS.get(method, METHODS["default_estimate"])


def load_history(conn: Connection, crop_ids: Sequence[str], *, district: str | None,
                 province: str | None) -> dict[str, dict]:
    """crop_id -> {level: {"years": {year: kg/acre}, "sources": set}} for this place.

    One query for the whole shortlist. Two rows for the same year and level (two
    sources) are averaged into one harvest.
    """
    if not crop_ids:
        return {}
    yo = t.yield_observations
    places = [and_(yo.c.province.is_(None), yo.c.district_name.is_(None))]
    if province:
        places.append(and_(yo.c.province == province, yo.c.district_name.is_(None)))
    if district:
        places.append(yo.c.district_name == district)
    rows = conn.execute(
        select(yo.c.crop_id, yo.c.province, yo.c.district_name, yo.c.year,
               yo.c.yield_kg_per_acre, yo.c.source)
        .where(yo.c.crop_id.in_(list(crop_ids)), yo.c.active, or_(*places))).mappings().all()

    values: dict = defaultdict(lambda: defaultdict(lambda: defaultdict(list)))
    sources: dict = defaultdict(lambda: defaultdict(set))
    for r in rows:
        level = ("district" if r["district_name"] else
                 "province" if r["province"] else "national")
        values[r["crop_id"]][level][r["year"]].append(r["yield_kg_per_acre"])
        sources[r["crop_id"]][level].add(r["source"])
    return {
        crop_id: {level: {"years": {y: sum(v) / len(v) for y, v in years.items()},
                          "sources": sources[crop_id][level]}
                  for level, years in levels.items()}
        for crop_id, levels in values.items()
    }


def _past(level: Mapping | None, before: int) -> dict[int, float]:
    if not level:
        return {}
    return {y: v for y, v in level["years"].items() if y < before}


def _wheat(history: Mapping, harvest_year: int, weather: Mapping | None) -> dict | None:
    district = _past(history.get("district"), harvest_year)
    try:
        result = wheat_model.predict(district, harvest_year, weather=weather)
    except wheat_model.WheatModelError:
        return None
    if result is None:
        return None
    years = result["years_used"]
    notes = [f"trend through {len(years)} district harvests ({years[0]}-{years[-1]}), "
             f"{result['slope_per_year']:+.1f} kg/acre a year, projected to {harvest_year}"]
    if result["trend_clipped"]:
        notes.append("the straight-line trend left the district's historical range and was "
                     "held to 0.8x its lowest to 1.2x its highest harvest")
    cal = result["calibration"]
    if cal:
        tested = cal["years_used"]
        error = cal["forward_only_error"]
        notes.append(
            "the weather model was tested on Pakistani districts and the trend was more "
            "accurate, so the weather ratio is not used; the trend is bias-corrected instead "
            f"(x{cal['factors']['p50']:.3f}): predicting each of the {tested[0]}-{tested[-1]} "
            f"harvests from the ones before it, the error was {error['corrected']} against "
            f"{error['trend']} uncorrected, and P10-P90 held the real yield "
            f"{cal['forward_only_coverage']} of the time")
        ahead, tested_ahead = harvest_year - years[-1], cal["horizon_years"]
        if ahead > tested_ahead:
            notes.append(
                f"that correction was tested {tested_ahead} year{'s' * (tested_ahead > 1)} "
                f"ahead, but {harvest_year} "
                f"is {ahead} years past the last official harvest ({years[-1]}), so its tested "
                "accuracy may not hold as well here")
        range_basis = "P10-P90 from the trend's bias-corrected Pakistani backtest"
    elif result["mode"] == "trend_only":
        notes.append("no Pakistani weather for this district, so the weather ratio is 1.0 (a normal "
                     "season); the P10-P90 range is the model's tested error")
        range_basis = "P10-P90 from the model's tested error"
    else:
        weather = weather or {}
        seasons = weather.get("season_years") or []
        span = f" ({seasons[0]}-{seasons[-1]})" if seasons else ""
        notes.append(f"weather ratio {result['ratio']:.2f}, the median over "
                     f"{result['scenarios']} past seasons' weather{span} (AgERA5)")
        if weather.get("pre_source") == "climatology":
            notes.append("this season's pre-sowing weather is not in the weather file yet, so the "
                         "district's typical pre-sowing weather stands in")
        range_basis = "P10-P90 from the model's tested error"
    return {
        "method": "wheat_model", "basis": "district",
        "kg_per_acre": result["p50"], "p10": result["p10"], "p90": result["p90"],
        "range_basis": range_basis,
        "years_used": years, "slope": result["slope_per_year"],
        "sources": history["district"]["sources"],
        "wheat_model": {"version": result["version"], "mode": result["mode"],
                        "trend_kg_per_acre": round(result["trend"], 1),
                        "ratio": round(result["ratio"], 3), "scenarios": result["scenarios"],
                        "calibration": cal},
        "notes": notes,
    }


def _average(history: Mapping, harvest_year: int) -> dict | None:
    for level in LEVELS:
        years = _past(history.get(level), harvest_year)
        if len(years) < (MIN_DISTRICT_YEARS if level == "district" else 1):
            continue
        used = sorted(years)[-AVERAGE_YEARS:]
        values = [years[y] for y in used]
        notes = [f"average of {len(used)} {level} harvest(s), {used[0]}-{used[-1]}"
                 if len(used) > 1 else f"a single {level} harvest, {used[0]}"]
        if level != "district":
            notes.append(f"no district figures for this crop here - the {level} average stands in")
        return {
            "method": f"{level}_avg_4yr", "basis": level,
            "kg_per_acre": sum(values) / len(values), "p10": min(values), "p90": max(values),
            "range_basis": "lowest and highest of those harvests",
            "years_used": used, "slope": None, "sources": history[level]["sources"],
            "wheat_model": None, "notes": notes,
        }
    return None


def estimate(history: Mapping | None, crop_id: str, harvest_year: int, *,
             weather: Mapping | None = None) -> dict | None:
    """Expected kg/acre for the `harvest_year` crop; None when there is no yield at all.

    `history` is this crop's entry from load_history().
    """
    if not history:
        return None
    result = None
    if crop_id == WHEAT:
        result = _wheat(history, harvest_year, weather)
    if result is None:
        result = _average(history, harvest_year)
        if result and crop_id == WHEAT:
            n = len(_past(history.get("district"), harvest_year))
            result["notes"].append(
                f"the wheat model needs {wheat_model.load()['trend']['min_years']} district "
                f"harvests for its trend and has {n} here, so the average is used"
                if _model_ok() else "the wheat model could not be loaded; the average is used")
    if result is None:
        return None
    counts = {level: len(_past(history.get(level), harvest_year)) for level in LEVELS}
    return {**result, "harvest_year": harvest_year,
            "observations": {"crop": sum(counts.values()), "province": counts["province"],
                             "district": counts["district"]},
            "sources": sorted(result["sources"])}


def _model_ok() -> bool:
    try:
        wheat_model.load()
    except wheat_model.WheatModelError:
        return False
    return True
