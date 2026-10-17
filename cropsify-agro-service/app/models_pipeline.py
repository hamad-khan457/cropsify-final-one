"""Schemas for the crop recommendation pipeline and its training-data admin API."""
from __future__ import annotations

from datetime import date, datetime
from typing import Any

from pydantic import BaseModel, Field, model_validator

from app.models import (CalendarEntry, ExcludedCrop, FilterRequest, Province, Range, Rating,
                        Season, ZoneLayer, ZoneResolution, ZoneSelection)
from app.models_write import AdminRequest, _Strict

# --------------------------------------------------------------------------- #
# POST /recommend
# --------------------------------------------------------------------------- #


class RecommendRequest(FilterRequest):
    """A parcel in, the best crops to plant out. The FilterRequest fields drive stage 1."""
    limit: int = Field(3, ge=1, le=15, description="How many recommendations to return.")
    shortlist_size: int = Field(15, ge=1, le=50,
                                description="How many feasible crops stage 1 hands to yield and economics.")
    area_acres: float | None = Field(None, gt=0, le=100_000,
                                     description="Parcel area; adds whole-parcel totals.")
    suitability_weight: float = Field(0.5, ge=0.0, le=1.0,
                                      description="Ranking blend: this share suitability, the rest profit.")
    target_year: int | None = Field(None, ge=2000, le=2100,
                                    description="Harvest year the yield is projected to; default each crop's next harvest after today.")


class ObservationCounts(BaseModel):
    crop: int
    province: int
    district: int


class WheatCalibration(BaseModel):
    """The trend's bias correction, from the Pakistani backtest (pk_weather_decision.json)."""
    method: str
    years_used: list[int] = Field(description="Harvest years the correction was tested on.")
    forward_only_error: dict[str, str | float] = Field(
        description="Error predicting each year from the ones before it: 'trend' uncorrected, "
                    "'corrected' with the factors.")
    forward_only_coverage: str | float = Field(description="How often P10..P90 held the real yield.")
    factors: dict[str, float] = Field(description="p10, p50, p90 multipliers on the trend.")
    horizon_years: int = Field(description="How far ahead of the last harvest it was tested.")


class WheatModelRun(BaseModel):
    version: str
    mode: str = Field(description="trend_only (ratio 1.0, weather model off) or weather_scenarios.")
    trend_kg_per_acre: float
    ratio: float
    scenarios: int
    calibration: WheatCalibration | None = Field(
        None, description="Set when the trend was bias-corrected; None for the uncorrected fallback.")


class YieldEstimate(BaseModel):
    kg_per_acre: float = Field(description="Expected (P50) yield after the water-stress factor.")
    maunds_per_acre: float = Field(description="kg_per_acre in 40 kg units, the unit mandi rates use.")
    base_kg_per_acre: float = Field(description="The estimate before water stress.")
    water_stress_factor: float
    p10_kg_per_acre: float | None = Field(None, description="A bad year (after water stress).")
    p90_kg_per_acre: float | None = Field(None, description="A good year (after water stress).")
    range_basis: str | None = Field(None, description="What the P10..P90 range is made of.")
    method: str = Field("default_estimate", description="wheat_model, district_avg_4yr, province_avg_4yr, "
                                                        "national_avg_4yr or default_estimate (no official "
                                                        "district data).")
    method_label: str | None = None
    basis: str = Field(description="Finest level the estimate drew on: national, province or district.")
    harvest_year: int | None = None
    years_used: list[int] = []
    sources: list[str] = []
    observations: ObservationCounts
    trend_kg_per_acre_per_year: float | None = None
    reference_year: int | None = None
    wheat_model: WheatModelRun | None = None
    notes: list[str] = []


class LowHigh(BaseModel):
    p10: float
    p90: float


class ParcelEconomics(BaseModel):
    area_acres: float
    production_40kg: float | None = Field(None, description="Expected harvest, in 40 kg units.")
    production_40kg_range: LowHigh | None = None
    input_cost_pkr: int
    gross_revenue_pkr: int
    gross_revenue_range_pkr: LowHigh | None = None
    profit_pkr: int


class Economics(BaseModel):
    labels: dict[str, str] = Field({}, description="What each money field means: gross revenue is "
                                                   "revenue before costs; profit is revenue minus input cost.")
    input_cost_is_placeholder: bool = Field(False, description="The input cost is the starter data's "
                                                               "indicative figure, so profit is too.")
    price_pkr_per_40kg: float
    input_cost_pkr_per_acre: float
    gross_revenue_pkr_per_acre: int
    profit_pkr_per_acre: int
    price_effective_from: date
    price_province: str | None = None
    price_source: str
    price_status: str = Field("manual", description="live / stale (from AMIS), manual (an admin's "
                                                    "figure) or placeholder - how far to trust the price.")
    revenue_range_pkr_per_acre: LowHigh | None = None
    parcel: ParcelEconomics | None = None


class Suitability(BaseModel):
    score: float
    rating: Rating
    zone_id: str
    zone_name: str
    zone_layer: ZoneLayer
    reasons: list[str]
    penalties: list[str] = []


class Recommendation(BaseModel):
    rank: int
    crop_id: str
    crop_name: str
    name_ur: str | None = None
    season: Season
    match_percent: int
    rank_score: float
    profit_index: float = Field(description="Profit per acre relative to the best on the shortlist.")
    suitability: Suitability
    total_growing_period_days: int
    water_requirement_mm: Range
    calendar: CalendarEntry | None = None
    yield_estimate: YieldEstimate | None = None
    economics: Economics | None = None
    missing: list[str] = Field([], description="What the pipeline lacked to cost this crop.")


class ModelInfo(BaseModel):
    id: int
    algorithm: str
    trained_at: datetime
    training_rows: int
    selected_k: float | None = None
    cv_mae_kg_per_acre: float | None = None


class PipelineInfo(BaseModel):
    stages: list[str]
    yield_model: ModelInfo | None = Field(description="The trained fallback model, used only for a "
                                                      "crop with no official yields.")
    wheat_model: dict[str, Any] | None = None
    prices_as_of: date
    target_year: int
    suitability_weight: float
    generated_at: datetime


class RecommendResponse(BaseModel):
    resolution: ZoneResolution | None
    applied_filters: dict[str, Any]
    shortlist_count: int
    count: int
    recommendations: list[Recommendation]
    excluded: list[ExcludedCrop] = Field([], description="Crops stage 1 considered and removed, with why.")
    zone_selection: ZoneSelection | None = None
    water_basis: str | None = None
    warnings: list[str]
    pipeline: PipelineInfo


# --------------------------------------------------------------------------- #
# Admin: training data, prices, models
# --------------------------------------------------------------------------- #

class YieldObservationUpsert(_Strict):
    crop_id: str
    province: Province | None = Field(None, description="Omit for a national figure.")
    district_name: str | None = Field(None, description="Requires province, and must lie in it.")
    year: int = Field(ge=1950, le=2100)
    yield_kg_per_acre: float = Field(gt=0, le=200_000)
    source: str = Field(min_length=1, max_length=500)
    notes: str | None = None
    active: bool = Field(True, description="false keeps the row but leaves it out of training.")

    @model_validator(mode="after")
    def _district_needs_province(self) -> YieldObservationUpsert:
        if self.district_name is not None and self.province is None:
            raise ValueError("district_name requires province")
        return self


class YieldObservationWrite(AdminRequest):
    observation: YieldObservationUpsert


class YieldObservationImport(AdminRequest):
    observations: list[YieldObservationUpsert] = Field(min_length=1, max_length=5000)


class MarketPriceUpsert(_Strict):
    crop_id: str
    province: Province | None = Field(None, description="Omit for the national price.")
    price_pkr_per_40kg: float = Field(gt=0, le=1_000_000)
    input_cost_pkr_per_acre: float = Field(ge=0, le=10_000_000)
    effective_from: date
    source: str = Field(min_length=1, max_length=500)
    notes: str | None = None


class MarketPriceWrite(AdminRequest):
    price: MarketPriceUpsert


class TrainRequest(AdminRequest):
    activate: bool = Field(True, description="Make the new model the one /recommend uses.")
    notes: str | None = Field(None, max_length=1000)
