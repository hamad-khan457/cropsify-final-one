"""Pakistani district weather for the wheat model, as the AgERA5 notebook exported it.

artifacts/wheat/pk_weather_features.csv is ml/notebooks/pk_wheat_weather_agera5.ipynb
section 9's pk_weather_features.parquet saved as CSV (the service does not depend on
pyarrow): one row per district and harvest year with every model feature, plus
`complete` (the whole season has weather) and `pre_complete` (the 60 days before
sowing have weather).

For a target harvest year T, as the notebook's backtest does:
  pre      the pre-sowing features of T's own row when `pre_complete`; otherwise the
           district's median over its complete years (`pre_source` = "climatology")
  seasons  the in-season features of every complete year before T, one scenario each

No file, an unknown district, or fewer than MIN_SEASONS past seasons -> None, and the
wheat model falls back to its trend. Re-export the file before each sowing season so
the current season's pre-sowing weather is in it.
"""
from __future__ import annotations

import csv
import logging
from collections import defaultdict
from functools import lru_cache
from statistics import median

from app.services import wheat_model

PATH = wheat_model.ARTIFACT_DIR / "pk_weather_features.csv"
MIN_SEASONS = 5   # the notebook's backtest asks for 5 earlier seasons too

log = logging.getLogger(__name__)


def _key(name: str | None) -> str:
    return " ".join((name or "").lower().replace("-", " ").split())


def _flag(value: str) -> bool:
    return value.strip().lower() in ("true", "1", "yes")


@lru_cache(maxsize=1)
def load() -> dict:
    """{(province key, district key): {harvest_year: row}} and a district-only index.

    Read once per process. Empty when the file is missing (a warning says so).
    """
    path = PATH
    features = wheat_model.load()["meta"]["features"]
    by_place: dict = defaultdict(dict)
    try:
        with path.open(encoding="utf-8", newline="") as fh:
            reader = csv.DictReader(fh)
            missing = [f for f in features if f not in (reader.fieldnames or [])]
            if missing:
                raise ValueError(f"columns missing: {', '.join(missing[:5])}")
            for r in reader:
                row = {"complete": _flag(r["complete"]), "pre_complete": _flag(r["pre_complete"])}
                try:
                    row["features"] = {f: float(r[f]) for f in features}
                except (TypeError, ValueError):   # a blank feature: the year is unusable
                    row = {"complete": False, "pre_complete": False, "features": None}
                by_place[(_key(r["province"]), _key(r["district"]))][int(r["harvest_year"])] = row
    except FileNotFoundError:
        log.warning("%s not found - the wheat model has no Pakistani weather and uses its trend",
                    path)
        return {"places": {}, "districts": {}}
    except (ValueError, KeyError) as exc:
        log.warning("%s is unusable (%s) - the wheat model uses its trend", path, exc)
        return {"places": {}, "districts": {}}

    districts: dict = defaultdict(list)
    for place in by_place:
        districts[place[1]].append(place)
    return {"places": dict(by_place), "districts": dict(districts)}


def _years(province: str | None, district: str | None) -> dict | None:
    data = load()
    years = data["places"].get((_key(province), _key(district)))
    if years is None:
        # The province may be missing or spelt differently; a district name that is
        # unique across Pakistan still identifies the place.
        candidates = data["districts"].get(_key(district), [])
        if len(candidates) == 1:
            years = data["places"][candidates[0]]
    return years


def for_season(province: str | None, district: str | None, harvest_year: int) -> dict | None:
    """{"pre", "seasons", "pre_source", "season_years"} for wheat_model.predict, or None."""
    if not district:
        return None
    years = _years(province, district)
    if not years:
        return None
    meta = wheat_model.load()["meta"]
    pre_names, season_names = meta["pre_features"], meta["inseason_features"]

    past = sorted(y for y, r in years.items() if y < harvest_year and r["complete"])
    if len(past) < MIN_SEASONS:
        return None
    seasons = [{f: years[y]["features"][f] for f in season_names} for y in past]

    own = years.get(harvest_year)
    if own and own["pre_complete"] and own["features"]:
        pre, source = {f: own["features"][f] for f in pre_names}, "this_season"
    else:
        complete = [r["features"] for r in years.values() if r["complete"]]
        pre = {f: median(row[f] for row in complete) for f in pre_names}
        source = "climatology"
    return {"pre": pre, "seasons": seasons, "pre_source": source, "season_years": past}
