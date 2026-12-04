"""The wheat yield model: predicted yield = trend x ratio.

  trend  what this district normally gets in the coming harvest year - a straight line
         through its own last (up to) 10 harvests, extended one step and clipped to
         [0.8 x lowest, 1.2 x highest] of those years. Needs at least 5 harvests.
  ratio  how much better or worse than normal the season will be (1.00 a normal year,
         0.85 a bad one). A LightGBM regressor predicts it from the 60 days of weather
         before sowing, soil and latitude (known at sowing) and the season's weather
         (unknown at sowing, so it is run once per past season - "what if this season
         is like 2015, 2016, ..." - and every answer kept).
  range  the model's own out-of-fold error, the 1st..99th percentiles of
         (actual - predicted) ratio from grouped cross-validation, applied around the
         prediction.

Trained on CY-Bench (27 countries, 2001-2024; Pakistan not among them) by the 80-10-10
notebook (base model on 80% of regions, fine-tuned on 10%, tested on the other 10%);
artifacts/wheat/ holds the booster and its metadata exactly as that notebook wrote them.

pk_weather_decision.json, beside them, is the Pakistani backtest's verdict (AgERA5
weather for every district, scored on Punjab district-years). `enable_model` says
whether the weather ratio may be used at all; it is false while the model does not
beat the trend. `trend_calibration` corrects the trend's bias: P10/P50/P90 = trend x
its three factors, in place of the global residual range. The file is regenerated
every year, so nothing in it is copied into this code. Without it (or with a broken
one) the model behaves as before the backtest: `trend_only` with ratio 1.0 and
P10/P90 = trend x (1 + the 10th/90th residual percentile), weather used if supplied.

Units: the maths is unit-free (a ratio times a trend), so history may be in t/ha or
kg/acre and the answer comes back in the same unit.
"""
from __future__ import annotations

import copy
import hashlib
import json
import logging
from collections.abc import Mapping, Sequence
from functools import lru_cache
from pathlib import Path

ARTIFACT_DIR = Path(__file__).resolve().parents[2] / "artifacts" / "wheat"
MODEL_FILE = "wheat_ratio_lgbm.txt"
META_FILE = "wheat_meta.json"
DECISION_PATH = ARTIFACT_DIR / "pk_weather_decision.json"
NAME = "wheat-trend-ratio-lgbm"

MIN_RATIO = 0.05          # a ratio scenario never goes below 5% of trend (the notebook's floor)
TREND_CLIP = (0.8, 1.2)   # trend kept within 0.8 x min .. 1.2 x max of the years it was fitted on
FACTORS = ("p10", "p50", "p90")

log = logging.getLogger(__name__)


class WheatModelError(RuntimeError):
    """The artifacts are missing or do not describe the model they claim to."""


@lru_cache(maxsize=1)
def load() -> dict:
    """Booster, metadata and version, read once per process.

    Checked on load: the booster must take exactly the features the metadata lists,
    in the same order, or every prediction would silently read the wrong columns.
    """
    meta_path, model_path = ARTIFACT_DIR / META_FILE, ARTIFACT_DIR / MODEL_FILE
    if not meta_path.is_file() or not model_path.is_file():
        raise WheatModelError(f"wheat model artifacts not found in {ARTIFACT_DIR}")
    meta = json.loads(meta_path.read_text(encoding="utf-8"))
    quantiles = meta.get("residual_quantiles") or []
    if len(quantiles) != 99:
        raise WheatModelError(f"{META_FILE} must hold 99 residual quantiles, has {len(quantiles)}")

    try:
        import lightgbm as lgb   # imported here: the averages path must not need it
        booster = lgb.Booster(model_file=str(model_path))
    except Exception as exc:   # ImportError, a missing libgomp, a corrupt file
        raise WheatModelError(f"could not load {MODEL_FILE}: {exc}") from exc
    features = meta["features"]
    if booster.feature_name() != features:
        raise WheatModelError(f"{MODEL_FILE} features do not match {META_FILE}")
    expected = set(meta["pre_features"]) | set(meta["inseason_features"])
    if set(features) != expected or len(features) != len(meta["pre_features"]) + len(
            meta["inseason_features"]):
        raise WheatModelError(f"{META_FILE}: pre + in-season features do not make up the model's")

    digest = hashlib.sha256(model_path.read_bytes()).hexdigest()[:12]
    return {"booster": booster, "meta": meta, "quantiles": quantiles,
            "version": f"{NAME}@{digest}",
            "trend": {"window": meta["trend"]["window"], "min_years": meta["trend"]["min_years"]}}


def _parse_decision(raw: Mapping) -> dict:
    """The parts of pk_weather_decision.json the predictions use, checked."""
    enable = raw.get("enable_model")
    if not isinstance(enable, bool):
        raise ValueError("enable_model must be true or false")
    cal = raw.get("trend_calibration")
    if cal is None:
        return {"enable_model": enable, "calibration": None}

    factors = {}
    for name in FACTORS:
        value = cal.get(f"{name}_factor")
        if isinstance(value, bool) or not isinstance(value, (int, float)) or value <= 0:
            raise ValueError(f"trend_calibration.{name}_factor must be a positive number")
        factors[name] = float(value)
    if not factors["p10"] <= factors["p50"] <= factors["p90"]:
        raise ValueError("trend_calibration factors must rise from p10 to p90")
    years = cal.get("years_used")
    if not years or not all(isinstance(y, int) for y in years):
        raise ValueError("trend_calibration.years_used must list the harvest years")
    error = cal.get("forward_only_error")
    if not isinstance(error, Mapping) or not {"trend", "corrected"} <= set(error):
        raise ValueError("trend_calibration.forward_only_error needs 'trend' and 'corrected'")
    if cal.get("forward_only_coverage") is None:
        raise ValueError("trend_calibration.forward_only_coverage is missing")
    return {"enable_model": enable, "calibration": {
        "method": cal.get("method") or "bias-corrected district trend",
        "years_used": sorted(years),
        "forward_only_error": dict(error),
        "forward_only_coverage": cal["forward_only_coverage"],
        "factors": factors,
        # Forward-only: each test year was predicted from the harvests before it.
        "horizon_years": int(cal.get("horizon_years", 1)),
    }}


@lru_cache(maxsize=1)
def load_decision() -> dict | None:
    """pk_weather_decision.json, read once per process; None when it is missing or unusable.

    None is not an error: the predictions fall back to how they worked before the
    Pakistani backtest, and a warning says so.
    """
    try:
        return _parse_decision(json.loads(DECISION_PATH.read_text(encoding="utf-8")))
    except FileNotFoundError:
        log.warning("%s not found - wheat yield falls back to the uncorrected trend with the "
                    "model's global error range", DECISION_PATH)
    except (ValueError, TypeError, AttributeError) as exc:   # bad JSON is a ValueError
        log.warning("%s is unusable (%s) - wheat yield falls back to the uncorrected trend with "
                    "the model's global error range", DECISION_PATH, exc)
    return None


def status() -> dict:
    """For /health: is the model usable, which one is it, and what the backtest allows."""
    try:
        model = load()
    except Exception as exc:   # noqa: BLE001 - health reports any failure, it never raises
        return {"loaded": False, "error": str(exc)}
    meta = model["meta"]
    decision = load_decision()
    enabled = decision["enable_model"] if decision else None
    return {"loaded": True, "version": model["version"], "features": len(meta["features"]),
            "trees": model["booster"].num_trees(), "train_years": meta.get("train_years"),
            "countries": len(meta.get("countries", [])),
            "mode": "weather_scenarios" if enabled else "trend_only",
            "decision_file": decision is not None, "enable_model": enabled,
            "trend_calibrated": bool(decision and decision["calibration"])}


# --------------------------------------------------------------------------- #
# Trend
# --------------------------------------------------------------------------- #

def fit_trend(history: Mapping[int, float], target_year: int, *, window: int = 10,
              min_years: int = 5) -> dict | None:
    """Least-squares line through the last `window` harvests before `target_year`.

    `history` maps harvest year -> yield. Years need not be consecutive (Punjab has
    no 2020-21 figure); the line is fitted on the years that exist. None when fewer
    than `min_years` harvests precede the target.
    """
    years = sorted(y for y in history if y < target_year)[-window:]
    if len(years) < min_years:
        return None
    values = [history[y] for y in years]
    n = len(years)
    mean_x, mean_y = sum(years) / n, sum(values) / n
    sxx = sum((x - mean_x) ** 2 for x in years)
    slope = sum((x - mean_x) * (y - mean_y) for x, y in zip(years, values)) / sxx
    raw = mean_y + slope * (target_year - mean_x)
    low, high = TREND_CLIP[0] * min(values), TREND_CLIP[1] * max(values)
    return {"trend": min(max(raw, low), high), "unclipped": raw, "slope_per_year": slope,
            "years_used": years, "clipped": not (low <= raw <= high)}


# --------------------------------------------------------------------------- #
# Ratio and range
# --------------------------------------------------------------------------- #

def _percentile(values: Sequence[float], p: float) -> float:
    """Linear interpolation between closest ranks - numpy.percentile's default."""
    ordered = sorted(values)
    k = (len(ordered) - 1) * p / 100
    lo = int(k)
    hi = min(lo + 1, len(ordered) - 1)
    return ordered[lo] + (ordered[hi] - ordered[lo]) * (k - lo)


def scenario_ratios(pre: Mapping[str, float], seasons: Sequence[Mapping[str, float]]) -> list[float]:
    """The model's ratio for this sowing, once per past season's weather.

    `pre` holds the features known at sowing (the model's pre_features), each
    `seasons` row the in-season features of one past year.
    """
    import numpy as np

    model = load()
    meta = model["meta"]
    missing_pre = [f for f in meta["pre_features"] if f not in pre]
    if missing_pre:
        raise ValueError(f"pre-season features missing: {', '.join(missing_pre)}")
    rows = []
    for i, season in enumerate(seasons):
        missing = [f for f in meta["inseason_features"] if f not in season]
        if missing:
            raise ValueError(f"season {i}: in-season features missing: {', '.join(missing)}")
        values = {**season, **pre}
        rows.append([float(values[f]) for f in meta["features"]])
    return [float(r) for r in model["booster"].predict(np.asarray(rows, dtype=float))]


def predict(history: Mapping[int, float], target_year: int, *,
            weather: Mapping | None = None) -> dict | None:
    """Expected yield for `target_year` with its P10..P90 range; None without enough history.

    weather  optional {"pre": {feature: value}, "seasons": [{feature: value}, ...]}.
             Used only when the decision file's enable_model allows it (or there is
             no decision file); otherwise the ratio is 1.0 (`trend_only`).
    """
    model = load()
    fitted = fit_trend(history, target_year, **model["trend"])
    if fitted is None:
        return None
    trend = fitted["trend"]
    q = model["quantiles"]
    decision = load_decision()
    calibration = None

    if weather and weather.get("seasons") and (decision is None or decision["enable_model"]):
        ratios = scenario_ratios(weather.get("pre") or {}, weather["seasons"])
        spread = [max(MIN_RATIO, r + e) for r in ratios for e in q]
        p10, p50, p90 = (trend * _percentile(spread, p) for p in (10, 50, 90))
        mode, ratio = "weather_scenarios", _percentile(ratios, 50)
    else:
        ratios = []
        ratio = 1.0
        mode = "trend_only"
        # A copy: the caller puts it in a response, the cached decision must not change.
        calibration = copy.deepcopy(decision["calibration"]) if decision else None
        if calibration:
            # The trend's measured bias on Pakistani district-years, corrected.
            f = calibration["factors"]
            p10, p50, p90 = trend * f["p10"], trend * f["p50"], trend * f["p90"]
        else:
            # The point estimate is the trend itself; the range is the 10th and 90th
            # percentile of the model's own error, read straight off the stored list.
            p10, p50, p90 = trend * max(MIN_RATIO, 1 + q[9]), trend, trend * (1 + q[89])

    return {"p10": p10, "p50": p50, "p90": p90, "trend": trend, "ratio": ratio, "mode": mode,
            "scenarios": len(ratios), "slope_per_year": fitted["slope_per_year"],
            "years_used": fitted["years_used"], "trend_clipped": fitted["clipped"],
            "calibration": calibration, "version": model["version"]}
