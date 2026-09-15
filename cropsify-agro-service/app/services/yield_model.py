"""Stage 2 of the crop planner: expected yield, learned from admin-curated training data.

The training data (table yield_observations) is what an admin maintains: reported
yields in kg/acre per crop and year, for the whole country, a province or a
district. Pakistani yield statistics are published at exactly those three levels,
and they are sparse - a crop may have a national figure and a handful of district
figures. The model is built for that shape rather than for a wide feature matrix:

  partial pooling (empirical-Bayes shrinkage) over   national -> province -> district
  plus a per-crop linear yield trend over the years

  prediction = crop level at the reference year
             + trend slope x (target year - reference year)
             + w_p x mean province residual          w_p = n_p / (n_p + k)
             + w_d x mean district residual          w_d = n_d / (n_d + k)

A district with many observations is trusted close to its own average; a district
with a single observation is pulled most of the way back to its province, and a
province back to the nation. The pooling strength k is the one hyper-parameter:
training picks it from K_GRID by cross-validation (leave-one-out on small data,
10-fold on large) and stores the fitted parameters and the validation metrics.

Everything is plain Python and JSON-serialisable, so a trained model is a row in
PostgreSQL (yield_models.params) - no model files, nothing to sync between replicas.
"""
from __future__ import annotations

import math
from collections import Counter, defaultdict
from collections.abc import Iterable, Sequence
from dataclasses import dataclass

ALGORITHM = "hierarchical-shrinkage-trend-v1"

K_GRID = (0.5, 1.0, 2.0, 4.0, 8.0, 16.0)
DEFAULT_K = 2.0            # used when there is too little data to cross-validate
MIN_TREND_YEARS = 3        # fewer distinct years than this: no trend is fitted
MAX_TREND_FRACTION = 0.05  # |slope| is capped at 5% of the crop's mean yield per year
MAX_EXTRAPOLATION_YEARS = 5
LOO_MAX_ROWS = 300         # above this, 10-fold instead of leave-one-out
KFOLDS = 10


@dataclass(frozen=True)
class Observation:
    crop_id: str
    province: str | None
    district: str | None
    year: int
    kg_per_acre: float


def _mean(values: Sequence[float]) -> float:
    return sum(values) / len(values)


def _trend(rows: Sequence[Observation]) -> tuple[float, int]:
    """(slope in kg/acre per year, reference year). No trend below MIN_TREND_YEARS years."""
    years = [r.year for r in rows]
    reference = max(years)
    if len(set(years)) < MIN_TREND_YEARS:
        return 0.0, reference
    year_mean = _mean(years)
    value_mean = _mean([r.kg_per_acre for r in rows])
    sxx = sum((y - year_mean) ** 2 for y in years)
    sxy = sum((r.year - year_mean) * (r.kg_per_acre - value_mean) for r in rows)
    cap = MAX_TREND_FRACTION * value_mean
    return max(-cap, min(cap, sxy / sxx)), reference


def _shrunk(residuals: list[float], k: float) -> float:
    n = len(residuals)
    return n / (n + k) * _mean(residuals)


def _fit_crop(rows: Sequence[Observation], k: float) -> dict:
    slope, reference = _trend(rows)
    # Every row brought to the reference year, so different years are comparable.
    detrended = [(r, r.kg_per_acre - slope * (r.year - reference)) for r in rows]
    level = _mean([value for _, value in detrended])

    by_province: dict[str, list[float]] = defaultdict(list)
    for r, value in detrended:
        if r.province is not None:
            by_province[r.province].append(value - level)
    provinces = {name: {"offset": _shrunk(res, k), "n": len(res)}
                 for name, res in sorted(by_province.items())}

    by_district: dict[str, list[float]] = defaultdict(list)
    district_province: dict[str, str] = {}
    for r, value in detrended:
        if r.district is not None:   # a district row always carries its province
            by_district[r.district].append(value - level - provinces[r.province]["offset"])
            district_province[r.district] = r.province
    districts = {name: {"province": district_province[name], "offset": _shrunk(res, k),
                        "n": len(res)}
                 for name, res in sorted(by_district.items())}

    return {"n": len(rows), "level": level, "slope": slope, "reference_year": reference,
            "raw_mean": _mean([r.kg_per_acre for r in rows]),
            "provinces": provinces, "districts": districts}


def fit(observations: Iterable[Observation], k: float = DEFAULT_K) -> dict:
    by_crop: dict[str, list[Observation]] = defaultdict(list)
    for o in observations:
        by_crop[o.crop_id].append(o)
    return {"algorithm": ALGORITHM, "k": k,
            "crops": {crop_id: _fit_crop(rows, k) for crop_id, rows in sorted(by_crop.items())}}


def predict(params: dict, crop_id: str, *, province: str | None = None,
            district: str | None = None, year: int) -> dict | None:
    """Expected kg/acre for a crop in a place and year; None if the crop has no training data."""
    crop = params["crops"].get(crop_id)
    if crop is None:
        return None

    horizon = max(-MAX_EXTRAPOLATION_YEARS,
                  min(MAX_EXTRAPOLATION_YEARS, year - crop["reference_year"]))
    value = crop["level"] + crop["slope"] * horizon
    basis = "national"

    dist = crop["districts"].get(district) if district else None
    region = dist["province"] if dist else province
    prov = crop["provinces"].get(region) if region else None
    if prov:
        value += prov["offset"]
        basis = "province"
    if dist:
        value += dist["offset"]
        basis = "district"

    return {
        "kg_per_acre": round(max(value, 0.0), 1),
        "basis": basis,
        "observations": {"crop": crop["n"], "province": prov["n"] if prov else 0,
                         "district": dist["n"] if dist else 0},
        "trend_kg_per_acre_per_year": round(crop["slope"], 2),
        "reference_year": crop["reference_year"],
    }


# --------------------------------------------------------------------------- #
# Training: pick k by cross-validation, then fit on everything
# --------------------------------------------------------------------------- #

def _folds(observations: Sequence[Observation]) -> list[list[int]]:
    """Held-out index sets. Only crops with 2+ rows can be evaluated at all."""
    counts = Counter(o.crop_id for o in observations)
    eligible = [i for i, o in enumerate(observations) if counts[o.crop_id] >= 2]
    if not eligible:
        return []
    n_folds = len(eligible) if len(eligible) <= LOO_MAX_ROWS else KFOLDS
    return [eligible[f::n_folds] for f in range(n_folds)]


def cross_validate(observations: Sequence[Observation], k: float) -> dict | None:
    folds = _folds(observations)
    if not folds:
        return None
    actuals: list[float] = []
    errors: list[float] = []
    baseline_errors: list[float] = []
    for held in folds:
        held_out = set(held)
        params = fit((o for i, o in enumerate(observations) if i not in held_out), k)
        for i in held:
            o = observations[i]
            p = predict(params, o.crop_id, province=o.province, district=o.district, year=o.year)
            if p is None:   # k-fold held out every row of this crop at once
                continue
            actuals.append(o.kg_per_acre)
            errors.append(p["kg_per_acre"] - o.kg_per_acre)
            baseline_errors.append(params["crops"][o.crop_id]["raw_mean"] - o.kg_per_acre)
    if not errors:
        return None

    mae = _mean([abs(e) for e in errors])
    baseline_mae = _mean([abs(e) for e in baseline_errors])
    actual_mean = _mean(actuals)
    ss_tot = sum((a - actual_mean) ** 2 for a in actuals)
    ss_res = sum(e * e for e in errors)
    return {
        "method": "leave-one-out" if len(folds) == len(errors) else f"{len(folds)}-fold",
        "evaluated_rows": len(errors),
        "mae_kg_per_acre": mae,
        "rmse_kg_per_acre": math.sqrt(ss_res / len(errors)),
        "mape_percent": 100 * _mean([abs(e) / a for e, a in zip(errors, actuals)]),
        "r2": 1 - ss_res / ss_tot if ss_tot > 0 else None,
        "baseline_mae_kg_per_acre": baseline_mae,
        "improvement_over_baseline_percent": (100 * (baseline_mae - mae) / baseline_mae
                                              if baseline_mae > 0 else None),
    }


def _rounded(metrics: dict | None) -> dict | None:
    if metrics is None:
        return None
    return {key: round(value, 3) if isinstance(value, float) else value
            for key, value in metrics.items()}


def train(observations: Iterable[Observation]) -> tuple[dict, dict]:
    """Fit on every observation with the k that cross-validates best: (params, metrics)."""
    rows = sorted(observations, key=lambda o: (o.crop_id, o.province or "", o.district or "",
                                               o.year, o.kg_per_acre))
    if not rows:
        raise ValueError("there are no observations to train on")

    search = [(k, cross_validate(rows, k)) for k in K_GRID]
    scored = [(cv["mae_kg_per_acre"], k, cv) for k, cv in search if cv is not None]
    if scored:
        _, best_k, best_cv = min(scored, key=lambda item: (item[0], item[1]))
    else:
        best_k, best_cv = DEFAULT_K, None

    params = fit(rows, best_k)
    metrics = {
        "training_rows": len(rows),
        "crops": len(params["crops"]),
        "rows_per_crop": {crop_id: crop["n"] for crop_id, crop in params["crops"].items()},
        "selected_k": best_k,
        "k_search": [{"k": k, "mae_kg_per_acre": round(cv["mae_kg_per_acre"], 3) if cv else None}
                     for k, cv in search],
        "cross_validation": _rounded(best_cv),
        "note": None if best_cv else (
            "not cross-validated: that needs at least two observations of a crop; "
            f"k defaulted to {DEFAULT_K}"),
    }
    return params, metrics
